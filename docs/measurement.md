# Measuring the cost on real hardware

This procedure measures what Earth Live costs on a Plasma 6 Wayland desktop: CPU and memory of
plasmashell (and of the lock screen's process while the session is locked), GPU load, GPU power and
GPU memory where the driver exposes them, and the frames each wallpaper instance actually draws. One
command, `tools/measure.sh`, measures one scenario and prints one Markdown table.

**What is verified and what is not.** Two machines with a real GPU have been through a part of this page. Both are virtual machines with NixOS,
Plasma 6.8.4 with KWin on Wayland, Qt 6.12.0 and one 3840×2160 screen at 100 %, rotated for portrait. Their results carry these labels:

- **GTX 1080, OpenGL ES**: a GeForce GTX 1080 with driver 580.196.07 under OpenGL ES 3.2;
- **RX Vega 64, OpenGL** and **RX Vega 64, Vulkan**: a Radeon RX Vega 64 with kernel 6.18.67 and Mesa 26.3.2, under desktop OpenGL 4.6 (radeonsi) and under
  Vulkan (RADV).

What they show:

- **Exercised on both:** the rows for plasmashell's CPU time and memory, the rows from the journal, the desktop script, the lock screen's configuration and
  locking the session. Scenarios 1, 6 and 15a to 15k have results.
- **On the GTX 1080 alone:** the Nvidia rows, `kscreen-doctor --dpms`, and scenarios 5 and 7, which have a result for the desktop's frame counter.
- **On the RX Vega 64 alone:** the AMD rows, that is `gpu_busy_percent`, `power1_input` (this card has no `power1_average`) and `drm-memory-vram` of DRM fdinfo; the row
  `GPU frame time ms`, under both graphics APIs; the length of a run on NixOS: 300 s take 300 s; the lock screen's CPU row, and in a [run as root](#the-table) its PSS and
  GPU memory rows; telling the lock screen's program from its helpers on NixOS; and the reason in the rows that the system refuses.
- **Open:** Intel, two screens, and every scenario without a result. Where a figure for two screens is given, it is
  computed.

The [checklist](hardware-checklist.md) holds what was seen beside the scenarios.

The settings page, the info line, the "maximum quality" setting and the translations have their own
list of items to confirm on real hardware, with steps: [hardware-checklist.md](hardware-checklist.md).
The night sky's by-eye checks are listed there too: the two night-sky switches on both settings pages
(sections 1 and 2), the sky names in each host's language (section 5), the Milky Way map loading on
AMD and Nvidia, under Vulkan only where Plasma's desktop draws with it, and its GPU memory once loaded
([section 9](hardware-checklist.md#9-the-milky-way-map)), the star image at 100 % and 200 % scale
([section 10](hardware-checklist.md#10-star-image)) and the constellation labels
([section 11](hardware-checklist.md#11-constellation-labels)). The scenarios that price the night sky
are [below](#night-sky-scenarios). The solar eclipse's look and notice are checked by eye in
[section 12](hardware-checklist.md#12-solar-eclipse); the scenarios that price it are
[below](#solar-eclipse-scenarios). The scenarios that price the auroras are [below](#aurora-scenarios);
their redraws, GPU memory, requests to NOAA, the lock screen and their look are checked in sections
[20](hardware-checklist.md#20-auroras-no-added-redraws) to
[25](hardware-checklist.md#25-auroras-the-look-on-the-4k-screens) of the checklist. The scenarios that price
the space station and its two views are [below](#iss-scenarios); the station's picture, the frame counters, power,
memory, the lock screen, the request to CelesTrak, a visible pass and the look are checked in sections
[26](hardware-checklist.md#26-iss-the-stations-mesh-on-amd-and-nvidia) to
[35](hardware-checklist.md#35-iss-the-look-on-the-4k-screens) of the checklist. The water that reflects the Sun is
checked in sections [36](hardware-checklist.md#36-8k-maps-the-look-on-the-4k-screens) (its look without the detail pack, and a command that finds the
reflection at any time), [39](hardware-checklist.md#39-8k-maps-bc1-and-srgb-bc1-on-amd-and-nvidia) (its textures on AMD, Intel and Nvidia) and
[40](hardware-checklist.md#40-detail-tiles-the-look-on-the-4k-screens) (its look with the pack). The scenarios that price the
[detail tiles](renderer.md#the-detail-window) of the optional detail pack, by day the time of a frame too, are [below](#detail-scenarios); their look, GPU
memory and loading, the lock screen, NixOS and the button on the settings page are checked in sections
[40](hardware-checklist.md#40-detail-tiles-the-look-on-the-4k-screens) to
[45](hardware-checklist.md#45-detail-tiles-the-releases-button) of the checklist. The scenarios that price the larger
[live cloud map](clouds.md#live-map) of views above zoom 1 are [below](#cloud-scenarios); its look, GPU memory and stalls, both graphics
APIs, the request, the lock screen and two screens are checked in [section
46](hardware-checklist.md#46-sharper-live-clouds) of the checklist.

## Install the build under test

Where Earth Live is the wallpaper already, run the [desktop script](#configure-the-desktop) first: it switches the space
station off, which the figures below are for. With the station on, its default, and the Earth shown, a start of
plasmashell sends CelesTrak a request only when one is due by the stored orbit, never within 2 hours of the last answer
([ISS scenarios](#iss-scenarios), "Few requests").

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
(`greeter/greeterapp.cpp`, `UnlockApp`: `PackageLoader::loadPackage("Plasma/Wallpaper")`). It finds the
wallpaper and the detail pack installed for the user (seen on both machines).

## Configure the desktop

Plasma's desktop scripting sets the wallpaper of every desktop (one per screen). Earth Live with a motion mode
(`fixed`, `orbit` or `sun`), the frame counter on and the auroras, the space station and the detail tiles off. All
three are on by default. The scenarios below price the Earth without NOAA's aurora forecast and without the station's
marker, whose costs are in [settings.md](settings.md#costs-at-a-glance), and the station off sends CelesTrak no
request at a restart. The scenarios' figures for close views assume the 8K maps alone: without this entry a machine
with the detail pack installed would hold and draw tiles in Close-up and Horizon. They also assume the finest live clouds, which are on by
default; the script writes their entry `FineClouds` too, because the [cloud scenarios](#cloud-scenarios) switch it off.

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
    d.writeConfig("Iss", false);
    d.writeConfig("DetailTiles", false);
    d.writeConfig("FineClouds", true);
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
Live with the frame counter, and without the space station and the detail tiles, as on the desktop:

```sh
kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin io.github.m5x.earthlive
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
    --group General --key Motion fixed
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
    --group General --key DebugFrameCounter true
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
    --group General --key Iss false
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
    --group General --key DetailTiles false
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

This example is the default view on a 3840×2160 screen by day or with the night sky off, with the space station
switched off, as the desktop script does; with it on, its marker raises the rate while it is in view
([below](#iss-scenarios)). While the view is dark the night sky's stars shorten the interval
([below](#night-sky-scenarios)). [pacing.md](pacing.md#frame-counter) explains the fields. `app=plasmashell` lines
come from the desktop, `app=kscreenlocker_greet` lines from the lock screen. The greeter's standard error is forwarded
to its parent, KWin (kscreenlocker `ksldapp.cpp`: `QProcess::ForwardedErrorChannel`), so its lines reach the
user journal with KWin's output. If no line appears within two minutes, the table's frames-per-minute rows are `n/a`.

**Compare from the second line after a start or a change.** A change of the view, the body, the place or the motion starts
the counter's minute again once the picture shows it, after a camera flight with its landing. So every line belongs to
one view, the first one comes at least a minute after the change, and a view shown for less than a minute gives no line.
That first line, like the first one after a start, can hold a few updates more, which bring the maps, the clouds and the
station in. A change of any other setting does not start the minute again: the line of that change mixes both rates
([pacing.md](pacing.md#what-a-line-holds)).

**On the lock screen `updates_pm` is the wallpaper's rate, and `fpm` is not.** The greeter's window draws every update of the
wallpaper twice and about two frames a second of its own: `fpm` is about `2 · updates_pm + 120`, and about
`2 · updates_pm + 160` in the first line, in which the lock screen appears ([pacing.md](pacing.md#what-a-line-holds)):

| Lock screen | `updates_pm` | `fpm` by the formula, steady / first line | Seen, GTX 1080, OpenGL ES | Seen, RX Vega 64, OpenGL |
|---|---|---|---|---|
| Whole Earth with the space station and the info line, the marker in view | at most 15, 3 to 6 more in the first line | up to 150 / up to 202 | 14 to 17, `fpm` 147 to 196 | 11 to 15, `fpm` 141 to 191 |
| Close-up with the detail tiles | 21 | 162 / 202 | 21, `fpm` 203 | 21, `fpm` 205 |
| ISS Chase | 641 | 1402 / 1442 | 641, `fpm` 1400 to 1430 | 618 to 620, `fpm` 1345 to 1383 |

The rows `frames per minute` and `frames counted` come from `fpm`. So for the lock screen compare the `updates_pm` of its journal lines
with an expected rate:

```sh
journalctl --user -o cat --since "-10min" | grep app=kscreenlocker_greet
```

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
second, timed from the start of the run, so a run of 300 seconds lasts about 300 seconds also where a
sample itself takes time; the scenarios that time an orbit count on that. The sampling (reading `/proc` and `/sys`,
starting `nvidia-smi`) costs the same in every scenario, so the baseline absorbs it.

Before the first run switch the automatic lock and the screen's power saving off
([hardware-checklist.md](hardware-checklist.md#the-test-session)): in a locked session the desktop draws nothing.

| # | Scenario | Set-up | Command | Result |
|---|---|---|---|---|
| 1 | Baseline: plain colour on both screens | desktop script "plain-colour baseline" | `tools/measure.sh baseline 300 > baseline.md` | GTX 1080, OpenGL ES: GPU memory 149 MiB, at another time 117 ([reading it on Nvidia](#gpu-memory-on-nvidia)); GPU busy 0.0 %; 9.4 to 9.8 W; CPU 0.00 %. RX Vega 64, OpenGL: GPU memory 144.6 MiB, after another start 142.6 ([reading it on AMD](#gpu-memory-on-amd)); GPU busy 0.0 %; 5.06 W; CPU 0.11 %; PSS 221.9 MiB. RX Vega 64, Vulkan: GPU memory 274.5 MiB |
| 2a | Earth Live, `orbit`, both screens visible | desktop script with `Motion` `orbit` | `tools/measure.sh orbit 300 > orbit.md` | |
| 2b | Earth Live, `fixed`, both screens visible | desktop script with `Motion` `fixed` | `tools/measure.sh fixed 300 > fixed.md` | |
| 2c | Earth Live, `sun`, both screens visible | desktop script with `Motion` `sun` | `tools/measure.sh sun 300 > sun.md` | |
| 3 | Both screens covered by maximized windows | Earth Live `orbit`; maximize a window on each screen during the delay | `tools/measure.sh --delay 20 covered-both 300 > covered-both.md` | |
| 4 | One screen covered, the other visible | Earth Live `orbit`; maximize a window on one screen during the delay | `tools/measure.sh --delay 20 covered-one 300 > covered-one.md` | |
| 5 | Locked, plain lock-screen wallpaper | desktop Earth Live `orbit`; lock screen plain colour | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-plain 300 > locked-plain.md` | GTX 1080, OpenGL ES: the desktop's window draws no frame while the session is locked, as in 6 |
| 6 | Locked, Earth Live on the lock screen | desktop Earth Live `orbit`; lock screen Earth Live `orbit` with the counter | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-earthlive 300 > locked-earthlive.md` | GTX 1080, OpenGL ES: with the desktop in `fixed` in the dark default view instead of an orbit, its line reads `fpm=0.0`, `updates_pm` 18 to 19, `paused=false`; the lock screen has GPU memory of its own, 348 MiB in Whole Earth with the space station, beside plasmashell's 210 to 212. RX Vega 64, OpenGL, both in Whole Earth in an orbit with the built-in clouds and the night sky off: the run took 315 s with its 15 s of delay; the lock screen: `frames per minute` 679.90, CPU 3.03 %, and in a [run as root](#the-table) PSS 176.1 MiB and GPU memory 390.7 MiB; plasmashell: `frames per minute` 49.10, whose first line can hold frames from before the lock, CPU 1.22 %, PSS 300.7 MiB, GPU memory 222.6 MiB; GPU busy 5.1 %; 7.28 W |
| 7 | Screens off | desktop Earth Live `orbit` | `(sleep 5; kscreen-doctor --dpms off) & tools/measure.sh --delay 15 screens-off 300 > screens-off.md` | GTX 1080, OpenGL ES: the desktop's line as in 6 |

`orbit` is the motion that draws most often, so it shows best whether covering, locking or turning
the screens off leaves any cost; scenarios 3 to 7 can be repeated with `fixed`. In scenario 7 any
input wakes the screens; alternatively lock the session and wait until the screens go to sleep, with
a `--delay` longer than the power-management timeout. In scenario 6 the table also lists the lock
screen's process; it starts when the session locks, so its CPU row covers only the samples in which
it ran and says so. Two of its memory rows need a [run as root](#the-table).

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
state. The expected frames per minute are computed from the pacing model for Whole Earth with the default settings but
the space station off, as the desktop script sets it ([pacing.md](pacing.md#rates-with-the-sky)); "landscape" is the
3840×2160 screen, "portrait" the 2160×3840 one.

| # | Scenario | Set-up | Command | Expected `fpm` (landscape / portrait) |
|---|---|---|---|---|
| 8a | `fixed`, night sky on, by day | `Motion` `fixed`, `NightSky` true, a place with `dark` 0.00 and the Moon out of frame (the second command below) | `tools/measure.sh sky-day 300 > sky-day.md` | 2.92 / 2.92, the same as 2b by day |
| 8b | `fixed`, night sky on, dark but not deep night | as 8a, a place with `dark` above 0.01 and `deep` 0.00 | `tools/measure.sh sky-dark 300 > sky-dark.md` | 18.60 / 18.71; prices the pacing rule with the stars alone |
| 8c | `fixed`, night sky on, deep night | as 8a, a place with `deep` near 1.00 | `tools/measure.sh sky-deep 300 > sky-deep.md` | 18.60 / 18.71, as 8b; the GPU busy and power rows against 8b price the Milky Way's pass |
| 8d | `fixed`, night sky off, deep night | as 8c with `NightSky` false | `tools/measure.sh sky-off-deep 300 > sky-off-deep.md` | 2.92 / 2.92; every row of 8c against 8d prices the whole night sky at night |
| 8e | `fixed`, constellations on, deep night | as 8c with `SkyLabels` true | `tools/measure.sh sky-labels 300 > sky-labels.md` | 18.60 / 18.71, as 8c; the `plasmashell CPU %` against 8c prices the labels |
| 8f | `orbit`, night sky on, one full orbit | `Motion` `orbit` (default speed), `NightSky` true | `tools/measure.sh sky-orbit 900 > sky-orbit.md` | per minute at most 1800 while the camera is over the dark side and 280.48 by day (2a's rate); at most 972.53 / 972.71 over the whole orbit; every update's own duration keeps the real rates below these ([pacing.md](pacing.md#scheduling)). The orbit is dark for 45.6 % of its 15 minutes when it starts above the default place at 00:00 UTC on 20 March 2026 (the share follows the season) |
| 8g | GPU memory once the Milky Way map has loaded | 8c and 8d in Whole Earth; then `View` `closeUp` with `Clouds` `live` in deep night, night sky on and off | the `… GPU memory` rows of 8c, 8d and the Close-up runs | the differences of [renderer.md](renderer.md#textures)'s night-sky table (the star table and meshes 1.42 MB, the Milky Way map 4.19 MB, and the Moon 2.86 MB, its map and the ring sampler's dummy texture, once the Moon has been drawn since the night sky was switched on); [hardware-checklist.md section 9](hardware-checklist.md#9-the-milky-way-map) checks that the map stays BC1 |
| 8h | `fixed`, night sky on, by day with the Moon in frame | as 8a, a place with `dark` 0.00 where the Moon is in frame and visible (the second command below) | `tools/measure.sh sky-moon-day 300 > sky-moon-day.md` | the Moon's day term ([pacing.md](pacing.md#the-moons-day-term)): 13.69 to 20.15 / 13.69 to 18.20 while the Moon is in frame, depending on the Moon's speed on screen (60 divided by the seconds it takes to move one pixel: at 0.263 px/s, 15.79 / 15.79); 2.92 / 2.92 once it has left the frame |

### Solar-eclipse scenarios

These scenarios price the solar eclipse's shadow and its pacing term. The wallpaper always shows the
present, so they can run only while a real solar eclipse is in progress: the next ones, with the
times at which `package/contents/ui/shadow.mjs` holds an eclipse in progress anywhere on the Earth
(UTC; the dates are those of NASA's catalogue):

| Eclipse | In progress |
|---|---|
| 2027-02-06, annular | 12:57:02 to 19:02:12 |
| 2027-08-02, total | 07:29:47 to 12:43:34 |
| 2028-01-26, annular | 12:06:14 to 18:09:30 |
| 2028-07-22, total | 00:27:10 to 05:23:44 |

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
| 10c | GPU memory with the Moon map | 10a and 10b, then 2b in Whole Earth with the night sky off | the `… GPU memory` rows of 10a, 10b and 2b | 10a against 2b: the Moon map and the view's Moon's dummy texture, 2.86 MB per screen; totals per screen with the packed 4096×2048 live map 77.3 MB (10a) and up to 82.9 MB with the Milky Way map (10b, 83.5 MB with the constellations, 83.6 MB after a switch from a view whose night-sky Moon was drawn), against the 125 MB budget ([renderer.md](renderer.md#textures)) |
| 10d | The cut | 2b (Whole Earth); during the run switch `View` to `earthMoon` with the desktop script, wait more than two minutes and switch back. Each view gives a line only once it has been shown for a whole minute | `tools/measure.sh earth-moon-cut 360 > earth-moon-cut.md` | the picture changes at once in both directions, without a camera flight (watch it: the frame counter never counts a flight); in the journal lines the first one after each switch shows at most two frames more than the view's rate (the switch and, for Earth & Moon, the Moon map's load) |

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
| 11a | GPU memory with a 4096×2048 body map | `Body` `mars` in Whole Earth; then `saturn`; against 2b (the Earth) | `tools/measure.sh body-mars 300 > body-mars.md`, `tools/measure.sh body-saturn 300 > body-saturn.md` | per screen 44.8 MB (Mars, with Qt's dummy texture in the ring sampler) and 44.8 MB (Saturn, with the ring strip and the dummy texture kept from Mars) against the Earth's 74.4 MB with the packed 4096×2048 live map ([renderer.md](renderer.md#textures)): the `… GPU memory` rows fall by about 30 MB per screen (no cloud map is held and no live-cloud request is made); 2.84 fpm (Mars) and 3.29 fpm (Saturn) |
| 11b | The switch's peak | 2b (the Earth, Whole Earth); during the run set `Body` `saturn`, wait 60 s, set `Body` `earth`, and sample the GPU memory once per second meanwhile (below) | `tools/measure.sh body-switch 180 > body-switch.md` | the GPU memory never above the Earth's set (the larger of the two sets, never their sum; on Nvidia freed textures stay counted for a time, and on AMD Qt's picture cache can hold the left body's map: [reading it on Nvidia](#gpu-memory-on-nvidia) and [on AMD](#gpu-memory-on-amd)): 74.4 MB per screen, also once a body without rings such as 11a's Mars has been shown since plasmashell started, whose dummy texture of 0.07 MB is kept ([renderer.md](renderer.md#textures)); one dark frame at each switch and no camera flight |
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
| 12c | The Sun on the lock screen | desktop as 2b; the lock screen with `Body` `sun` (its own configuration, [Configure the lock screen](#configure-the-lock-screen)), the live image on there (its default) | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-sun 300 > locked-sun.md` | the lock screen shows the procedural Sun; its process's frame counter 13.39 updates a minute (`updates_pm`; [`fpm` is higher there](#check-the-frame-counter)) in Whole Earth; no request leaves the machine (the greeter refuses it) |
| 12d | The Sun with the live image | as 12a with `SunLiveImage` true (`d.writeConfig("SunLiveImage", true);`, the default) and `SunCheckInterval` 30; in a second terminal `sudo tcpdump -n -i any host sdo.gsfc.nasa.gov` from before the switch to the Sun to the end of the run | `tools/measure.sh sun-live 2100 > sun-live.md` (35 minutes, across one check) | NASA's picture replaces the drawn disc within seconds of the switch; the frame counter falls to about 1 per `maxIntervalMs` (the Sun stands still) plus one redraw per new picture; the `… GPU memory` rows hold the picture's 8.39 MB per screen in addition to 12a's placeholder textures, which stay ([renderer.md](renderer.md#textures)); tcpdump shows one TLS connection to port 443 at the switch (the unconditional GET, about 200 KB from the server) and one more at the process's offset in the next 30-minute window (a few kilobytes for a 304, about 200 KB when SDO published a new picture); nothing between |

`tools/measure.sh` reads the GPU memory once, at the end of the run, so scenario 11b samples it
during the switches with the same sources, once per second:

```sh
while sleep 1; do date +%T; nvidia-smi -q -d PIDS | grep -A4 plasmashell | grep "Used GPU Memory"; done
while sleep 1; do date +%T; grep -h "drm-memory-vram" /proc/$(pgrep -nx 'plasmashell|\.plasmashell-wr')/fdinfo/* | sort -u; done
```

(the first line for NVIDIA, the second for AMD; `.plasmashell-wr` is plasmashell's name on [NixOS](#the-table)). A peak shorter than the second between two samples
can be missed; repeat the switch a few times.

Reading scenario 12d's tcpdump: every check opens a new TLS connection, because the server's
keep-alive (5 s) is far shorter than the interval. One check is a burst of packets of one connection
to `…:443`: the TCP handshake, the TLS handshake (a few kilobytes, mostly the server's certificate
chain), one request of a few hundred bytes, and then either a short answer (304, nothing changed) or
about 200 KB of data from the server (a new picture), then the connection's close. Count the bursts
per interval: one per check interval while the Sun is shown with the live image on, none while
another body is shown, none on the lock screen.

### Aurora scenarios

These scenarios price [the auroras](renderer.md#auroras) on the Earth's night side: the shader's term
(GPU busy and power), the redraws they add ([pacing.md](pacing.md#auroras): one per committed forecast
and one per removal of a stale forecast, nothing else), their GPU memory
([renderer.md](renderer.md#textures)) and their requests to NOAA ([aurora-data.md](aurora-data.md)).
Each runs in the Earth with the frame counter on, `Motion` `fixed`, `NightSky` false, `Iss` false, `DetailTiles`
false (Horizon is a close view, and its figures assume the 8K maps alone) and `Clouds` `bundled`, so that NOAA's server is
the only one Earth Live connects to, whatever was set before; `Auroras`
is `true` or `false` as the scenario says, and `View` is `wholeEarth` or `horizon`:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Body", "earth");
    d.writeConfig("View", "wholeEarth");
    d.writeConfig("Motion", "fixed");
    d.writeConfig("NightSky", false);
    d.writeConfig("Clouds", "bundled");
    d.writeConfig("PlaceChosen", true);
    d.writeConfig("PlaceLatitude", 50.09);
    d.writeConfig("PlaceLongitude", 14.40);
    d.writeConfig("DebugFrameCounter", true);
    d.writeConfig("Auroras", true);
    d.writeConfig("Iss", false);
    d.writeConfig("DetailTiles", false);
}'
```

The auroras are drawn only on the night side, so the camera's place must be dark. This prints, for
the latitude `LAT` (default 50.09) and every 15° of longitude, upstream's darkness and deep night
under the camera at this moment, as the night-sky scenarios' first command does
(`package/contents/ui/sky.mjs` `exposureAt`):

```sh
LAT=<latitude> nix develop --command node --input-type=module -e 'import { exposureAt } from "./package/contents/ui/sky.mjs"; const lat = Number(process.env.LAT ?? 50.09), t = Date.now(); for (let lon = -180; lon <= 180; lon += 15) { const e = exposureAt(lat, lon, t); console.log(String(lon).padStart(4), "dark", e.dark.toFixed(2), "deep", e.deep.toFixed(2)); }'
```

Choose a place with `deep` near 1.00, so that the globe's half towards the northern oval is in deep
night. The expected frames per minute of the two views in `fixed` with the night sky off, on both 4K
screens, from the pacing model (`pacing.mjs`, `camera.mjs`; the auroras add no term to it):

```sh
nix develop --command node --input-type=module -e 'import { redrawIntervalMs, framesPerMinute } from "./package/contents/ui/pacing.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; const lim = { maxFps: 30, maxIntervalMs: 60000 }; for (const v of ["wholeEarth", "horizon"]) { const cam = VIEWS[v]; console.log(v + ": expected fpm " + [[3840, 2160], [2160, 3840]].map(([w, h]) => framesPerMinute(redrawIntervalMs(Object.assign({ motion: "fixed", speed: 0.4, zoom: cam.zoom, pitch: cam.pitch, pixelWidth: w, pixelHeight: h }, lim))).toFixed(2)).join(" / ") + " (3840x2160 / 2160x3840)"); }'
```

It prints `wholeEarth: expected fpm 2.92 / 2.92` and `horizon: expected fpm 55.95 / 55.95`.

A texture that plasmashell has once allocated for a window can stay until the window is destroyed: Qt
Quick's texture atlas, which the wallpaper does not allocate, but a desktop icon or a widget's background
in the same window does ([renderer.md](renderer.md#textures)). So each run whose GPU memory is
compared starts from a fresh plasmashell: write the set-up, run `systemctl --user restart
plasma-plasmashell`, wait two minutes (the start-up's first forecast is committed meanwhile), then
start the run. Write down the time at the start and the end of every run (`date +%T`) to compare it
with the traffic log.

| # | Scenario | Set-up | Command | Expected |
|---|---|---|---|---|
| 13a | Whole Earth at night, auroras on | the set-up above, `Auroras` true, a place in deep night (the default 50.09, 14.40 at night there); plasmashell restarted; the traffic log of the paragraph below running in a second terminal from before the set-up is written to the end of 13c | `tools/measure.sh aurora-whole 2100 > aurora-whole.md` (35 minutes, across one check, as 12d) | `frames per minute` as 13b; `frames counted` that of 13b plus the number of new forecasts the traffic log shows between the run's start and end (a 304 adds none); each redraw adds the term's work of [renderer.md](renderer.md#auroras) "Cost per redraw": in Whole Earth over Prague a globe item of 1386×1386 with 1437552 pixels on the shell, 0.407 texture fetches per item pixel with a strong forecast and 0.218 with a weak one |
| 13b | Whole Earth at night, auroras off | as 13a with `Auroras` false, plasmashell restarted | `tools/measure.sh aurora-whole-off 2100 > aurora-whole-off.md` | `frames per minute` 2.92 / 2.92, as printed above; the GPU busy and power rows of 13a against 13b price the term in Whole Earth |
| 13c | Horizon at night under the northern oval, auroras on | as 13a with `View` `horizon` at Tromsø (`PlaceLatitude` 69.65, `PlaceLongitude` 18.96) while it is dark there (the first command with `LAT=69.65`, longitudes 15 and 30); when it shows no dark longitude at that latitude (around midsummer), the highest latitude at which it shows `dark` above 0.01, at a longitude where it does | `tools/measure.sh aurora-horizon 2100 > aurora-horizon.md` | `frames per minute` 55.95 / 55.95 as in 13d; `frames counted` that of 13d plus one per new forecast in the traffic log; [renderer.md](renderer.md#auroras) gives 0.800 (3840×2160) and 0.928 (2160×3840) fetches per item pixel at Tromsø with a strong forecast and 0.897 and 0.928 with a weak one. Horizon is the still view with the most redraws, so its GPU busy and power rows price the term best |
| 13d | Horizon at night, auroras off | as 13c with `Auroras` false | `tools/measure.sh aurora-horizon-off 2100 > aurora-horizon-off.md` | `frames per minute` 55.95 / 55.95, as printed above; the GPU busy and power rows of 13c against 13d price the term in Horizon |
| 13e | GPU memory with the auroras | the `… GPU memory` rows of 13a against 13b; then the same place with `NightSky` true, auroras on and off, each after a restart of plasmashell | `tools/measure.sh aurora-memory-sky 300 > aurora-memory-sky.md`, `tools/measure.sh aurora-memory-sky-off 300 > aurora-memory-sky-off.md` | per screen, from [renderer.md](renderer.md#textures): the grid picture is 311296 bytes (0.30 MiB); without a grid the aurora sampler holds the Earth's 128×128 placeholder, which is held in both runs. Each pair, 13a against 13b and the pair with the night sky on, differs by the grid alone, 0.30 MiB per screen, less than `nvidia-smi` can show ([reading it on Nvidia](#gpu-memory-on-nvidia)) (renderer.md's totals with the bundled map and the night sky off: 74.2 MB without a grid, 74.5 MB with it), and no difference shows the 64.00 MiB of Qt Quick's 4096×4096 texture atlas. From the commit of a new forecast to the view's next redraw (at most 20.5 s in Whole Earth) the old grid is still held: 622592 bytes (0.59 MiB) per screen. The process's row holds both screens, so each difference is twice the figure per screen. [hardware-checklist.md section 21](hardware-checklist.md#21-auroras-gpu-memory-and-qt-quicks-texture-atlas) interprets the result |

The lock screen's own `Auroras` entry and a dark place, for
[hardware-checklist.md section 23](hardware-checklist.md#23-auroras-on-the-lock-screen) (see
[Configure the lock screen](#configure-the-lock-screen)):

```sh
for kv in Body=earth View=wholeEarth Motion=fixed NightSky=false PlaceChosen=true PlaceLatitude=50.09 PlaceLongitude=14.40 Auroras=true Iss=false DebugFrameCounter=true; do
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
        --group General --key "${kv%%=*}" "${kv#*=}"
done
```

Reading the aurora traffic: NOAA's server is `services.swpc.noaa.gov`. In a second terminal, from
before the Earth is shown with the auroras on:

```sh
sudo tcpdump -n -i any host services.swpc.noaa.gov
```

tcpdump resolves the host name once, when it starts (libpcap compiles the addresses into the
filter), so a connection to an address NOAA's content delivery network hands out later is missed.
Cross-check with the connections of plasmashell, sampled once per second; with `Clouds` `bundled`, `Iss`
false and the Earth shown, Earth Live connects to no other server, so a new connection of plasmashell to
port 443 at the time of a check is NOAA's (another widget on the desktop can open its own; tell them
apart by the time):

```sh
while sleep 1; do date +%T; ss -tnp | grep plasmashell; done
```

One check is one burst of packets to `…:443`: the TCP and the TLS handshake, one request (193 bytes
of HTTP headers, 283 with the validators of a held forecast), and then either a 304 (641 bytes of
response headers and no body: nothing changed since the last check) or the changed forecast (761
bytes of headers and 152857 bytes of gzip-compressed body, about 0.15 MB)
([aurora-data.md](aurora-data.md#the-file)). NOAA publishes a new file about every 4 to 4.5 minutes,
so nearly every check downloads one. Count the bursts per 30-minute window aligned to UTC (:00 and
:30): one unconditional GET at once when the Earth is first shown with the auroras on (after a
restart of plasmashell too, [aurora-data.md](aurora-data.md#no-disk-cache)), then one per window, at
the same minute of each window (the process's offset, [aurora-data.md](aurora-data.md#windows-and-offset)),
and nothing in between; 48 a day ([aurora-data.md](aurora-data.md#requests-and-bytes-per-day)). The
frame counter shows one more frame in the minute of each new forecast.

### ISS scenarios

These scenarios price the International Space Station: its marker, label and path in Whole Earth
([pacing.md](pacing.md#the-iss-markers-term)) and the two [ISS views](camera.md#the-iss-views), whose picture moves
all the time ([pacing.md](pacing.md#the-iss-views)) and which hold the station's 3D model
([renderer.md](renderer.md#textures)).

**The set-up.** One script writes every entry that matters; the lines before the loop hold the values that differ
between the scenarios. `screens` is `both`, or the one screen that shows Earth Live, `landscape` or `portrait`; the
other one then shows a plain colour:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var view = "wholeEarth", motion = "fixed", iss = false, screens = "both";
var nightSky = false, skyLabels = false, clouds = "bundled";
var latitude = 50.09, longitude = 14.40;
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    var g = screenGeometry(d.screen);
    if (screens !== "both" && screens !== (g.width > g.height ? "landscape" : "portrait")) {
        d.wallpaperPlugin = "org.kde.color";
        d.currentConfigGroup = ["Wallpaper", "org.kde.color", "General"];
        d.writeConfig("Color", "#000000");
        continue;
    }
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Body", "earth");
    d.writeConfig("View", view);
    d.writeConfig("FineTuned", false);
    d.writeConfig("Motion", motion);
    d.writeConfig("NightSky", nightSky);
    d.writeConfig("SkyLabels", skyLabels);
    d.writeConfig("Clouds", clouds);
    d.writeConfig("FineClouds", true);
    d.writeConfig("Auroras", false);
    d.writeConfig("InfoLine", false);
    d.writeConfig("Iss", iss);
    d.writeConfig("IssPath", true);
    d.writeConfig("PlaceChosen", true);
    d.writeConfig("PlaceLatitude", latitude);
    d.writeConfig("PlaceLongitude", longitude);
    d.writeConfig("DebugFrameCounter", true);
}'
```

The info line is off because its minute tick adds redraws ([pacing.md](pacing.md#info-line)).

**Few requests.** CelesTrak updates its files every 2 hours and asks for one download per update
([iss-data.md](iss-data.md#the-file)). The wallpaper keeps to that by itself: the last orbit is in the file
`${XDG_STATE_HOME:-$HOME/.local/state}/io.github.m5x.earthlive/iss.ini` ([iss-data.md](iss-data.md#the-record)), a start
of plasmashell within 2 hours of the last answer sends no request and shows the station at once, and a later one sends
one only when it is due. Switching the station, the views or the body within one plasmashell sends none while the orbit
is held. So 14b to 14i can be run at any time after one another.

To force a request, delete the file while plasmashell is stopped, and only when the last request was at least 2 hours
ago, for the file is what keeps this distance. The first line says when the last answer came; with the station on or an
ISS view chosen the start asks at once:

```sh
f=${XDG_STATE_HOME:-$HOME/.local/state}/io.github.m5x.earthlive/iss.ini
date -r "$f"
systemctl --user stop plasma-plasmashell
rm "$f"
systemctl --user start plasma-plasmashell
```

**Expected rates, Whole Earth.** This steps the pacing model through the 24 hours from now, by day or with the night
sky off, for the place `LAT`, `LON` and the screen scale `SCALE` (2 for 200 %) (`pacing.mjs`, `iss.mjs`). It uses the
[fallback orbit](iss.md#fallback-orbit), which is a typical orbit and not the station's live position: it gives
typical rates, and does not tell whether the station is in view at this moment. No command of this section makes a
request:

```sh
LAT=50.09 LON=14.40 SCALE=1 nix develop --command node --input-type=module -e 'import { redrawIntervalMs, issMarkerIntervalMs, issMarkerPxPerSec } from "./package/contents/ui/pacing.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; import { FALLBACK_ORBIT } from "./package/contents/ui/iss.mjs"; const env = process.env, v = VIEWS.wholeEarth, camera = Object.assign({ lat: Number(env.LAT ?? 50.09), lon: Number(env.LON ?? 14.40) }, v), t0 = Date.now(), end = t0 + 86400000; for (const [w, h] of [[3840, 2160], [2160, 3840]]) { const lim = { pixelWidth: w, pixelHeight: h, maxFps: 30 }; const base = redrawIntervalMs(Object.assign({ motion: "fixed", speed: 0.4, zoom: v.zoom, pitch: v.pitch, maxIntervalMs: 60000 }, lim)); const args = (t) => Object.assign({ orbit: FALLBACK_ORBIT, timeMs: t, cameraAt: () => camera, pixelScale: Number(env.SCALE ?? 1), baseMs: base }, lim); const sum = { true: [0, 0], false: [0, 0] }, times = [], starts = []; let most = 0, before = true; for (let t = t0; t < end;) { const shown = issMarkerPxPerSec(args(t)) > 0, wait = issMarkerIntervalMs(args(t)); if (shown && !before && t < end - 600000) starts.push(t); if (shown) most = Math.max(most, 60000 / wait); before = shown; times.push(t); sum[shown][0] += 1; sum[shown][1] += wait; t += wait; } const fpm = (s) => (60000 * s[0] / s[1]).toFixed(2), tens = starts.map((s) => times.filter((t) => t >= s && t < s + 600000).length / 10); console.log(w + "x" + h + ": station off " + (60000 / base).toFixed(2) + " fpm; on, hidden " + fpm(sum.false) + ", shown " + fpm(sum.true) + " in the mean (" + (100 * sum.true[1] / (sum.true[1] + sum.false[1])).toFixed(0) + " % of the day), at most " + most.toFixed(1) + "; 10 minutes from its appearance " + Math.min(...tens).toFixed(1) + " to " + Math.max(...tens).toFixed(1)); }'
```

For the place and the scale above it prints, on both screens, about: station off 2.92; on, 2.9 while the marker is
hidden, 9.2 in the mean while it is shown (about 61 % of the day) and at most 13.8; a run of 10 minutes from the marker's
appearance has 3.1 to 11.0 in the mean, because the marker is slow near the globe's edge and fast over its middle, and
comes in elsewhere on every pass. The figures differ by a few hundredths with the day. They hold at a screen scale of
100 %: the marker moves in steps of 4 logical pixels, so at 200 % (`SCALE=2`) a step is 8 device pixels, with 4.8 in
the mean and at most 6.9.

**Expected rates, the ISS views,** now, on both 4K screens, by the same orbit, whose place on the way matters
little (`pacing.mjs` `issViewIntervalMs`):

```sh
nix develop --command node --input-type=module -e 'import { issViewIntervalMs } from "./package/contents/ui/pacing.mjs"; import { FALLBACK_ORBIT } from "./package/contents/ui/iss.mjs"; for (const view of ["issChase", "issAbove"]) console.log(view + ": expected updates a minute " + [[3840, 2160], [2160, 3840]].map(([w, h]) => (60000 / issViewIntervalMs({ view, orbit: FALLBACK_ORBIT, timeMs: Date.now(), pixelWidth: w, pixelHeight: h, maxFps: 30, maxIntervalMs: 60000 })).toFixed(0)).join(" / ") + " (3840x2160 / 2160x3840)");'
```

It prints 610 to 656 / 1060 to 1102 for ISS Chase and 422 to 431 / 422 to 431 for Above the ISS. In these views the
window draws more frames than the scheduler makes updates: every new pose of the station's model costs one frame more,
at most every 2700 ms in ISS Chase and every 4700 ms in Above the ISS, so 21 to 23 and 12 or 13 a minute
([pacing.md](pacing.md#the-iss-views)). While the station crosses the edge of the Earth's shadow, for about 20 s, the poses
follow its light: the minute that holds the crossing has 56 to 60 poses in all in ISS Chase and 45 to 52 in Above the
ISS, about 37 frames more than the others and not one update more. The `frames per minute` row counts the frames; the updates are in the journal
lines as `updates_pm`:

```sh
journalctl --user -o cat --since "-10min" | grep earthlive-pacing
```

The timer waits whole milliseconds, rounded up, and every update adds its own duration to the wait
([pacing.md](pacing.md#scheduling)), so a journal line shows a few per cent less than the command prints: the most
that a steady view makes is 606 to 652 / 1053 to 1091 updates a minute in ISS Chase and 420 to 429 in Above the ISS, by the
place in the orbit, and with an update that takes 5.5 ms, the longest seen, 574 to 615 / 960 to 992 and 404 to 412. A line
above that is the first one after a start or a change, with the updates that bring the view in, or one in which a setting
was changed: compare from the second line ([Check the frame counter](#check-the-frame-counter)). The screen scale
does not change these rates: they follow device pixels.

Run 14a to 14g in this order without a restart of plasmashell, with the traffic log below from before 14a. The
default lengths are 600 s, ten periods of the frame counter.

| # | Scenario | Set-up | Command | Expected `fpm` (landscape / portrait) |
|---|---|---|---|---|
| 14a | Whole Earth by day, ISS off | the script as printed (`iss = false`), at a place by day (`dark` 0.00 in the first command of the [night-sky scenarios](#night-sky-scenarios)) | `tools/measure.sh iss-day-off 600 > iss-day-off.md` | 2.92 / 2.92, as 2b by day ([pacing.md](pacing.md#rates-with-the-sky)) |
| 14b | Whole Earth by day, ISS on | as 14a with `iss = true`; start when the marker has just come into view | `tools/measure.sh iss-day-on 600 > iss-day-on.md` | changes from minute to minute: 2.92 while the marker is hidden, at most about 14 while it is shown ([settings.md](settings.md#costs-at-a-glance)); 3.1 to 11.0 in the mean of the run, 9.2 over whole appearances of about an hour, as the command above prints. The CPU, GPU busy and power rows against 14a price the station in the default view |
| 14c | Whole Earth by night, ISS off | the script with `iss = false`, `nightSky = true` at a dark place (`dark` above 0.01 in the same command) | `tools/measure.sh iss-night-off 600 > iss-night-off.md` | 18.60 / 18.71 ([pacing.md](pacing.md#rates-with-the-sky)) |
| 14d | Whole Earth by night, ISS on | as 14c with `iss = true` | `tools/measure.sh iss-night-on 600 > iss-night-on.md` | 18.60 / 18.71 as 14c, the marker shown or hidden: the stars redraw the view more often than the marker needs ([pacing.md](pacing.md#rates-with-the-marker)) |
| 14e | ISS Chase, landscape screen | the script with `view = "issChase"`, `iss = true`, `nightSky = true`, `screens = "landscape"` | `tools/measure.sh iss-chase-landscape 600 > iss-chase-landscape.md` | 574 to 652 updates a minute (638 in the mean of a day by the rule) and 21 to 23 frames for new poses: 595 to 675 on the landscape screen, no line for the other ([pacing.md](pacing.md#the-iss-views)) |
| 14f | ISS Chase, portrait screen | as 14e (`iss = true`) with `screens = "portrait"` | `tools/measure.sh iss-chase-portrait 600 > iss-chase-portrait.md` | 960 to 1091 updates a minute (1085 in the mean of a day by the rule) and 21 to 23 frames for new poses: 981 to 1114 on the portrait screen |
| 14g | Above the ISS, both screens | as 14e (`iss = true`) with `view = "issAbove"`, `screens = "both"` | `tools/measure.sh iss-above 600 > iss-above.md` | 404 to 429 updates a minute on both (427 in the mean of a day by the rule) and 12 or 13 frames for new poses: 416 to 442 / 416 to 442 |
| 14h | The reference for memory and power: Whole Earth in `orbit`, ISS off, with everything else that is held | the script with `iss = false`, `motion = "orbit"`, `nightSky = true`, `skyLabels = true`, `clouds = "live"`; then restart plasmashell (no request to CelesTrak: the station is off) and wait 20 minutes, one full orbit and the live map | `tools/measure.sh iss-memory-reference 900 > iss-memory-reference.md` (one orbit) | 280.48 by day and near 1800 over the dark side; 972.53 / 972.71 over an orbit that is dark for 45.6 % of its way (8f), more in winter and less in summer. GPU memory: below |
| 14i | ISS Chase on both screens, otherwise as 14h | in the same plasmashell the script as in 14h with `view = "issChase"`, `iss = true` (a request only when one is due: the orbit is read from its file); wait a minute, and until the larger cloud map has arrived and is shown (the clouds get finer; it is requested at once) | `tools/measure.sh iss-memory 900 > iss-memory.md` | 595 to 675 / 981 to 1114, as 14e and 14f. GPU memory: below. The GPU busy and power rows against 14h price the view; no figure for the power is known |

**GPU memory in 14h and 14i.** [renderer.md](renderer.md#textures) counts per screen, in MB of 10⁶ bytes;
`tools/measure.sh` prints MiB of 2²⁰ bytes, for the process and so for both screens together:

| Per screen | 14h, MB | 14i, MB | Held when |
|---|---|---|---|
| The Earth's three maps, the live cloud map (packed 4096×2048, in ISS Chase packed 8192×4096), the Earth's placeholder texture | 74.51 | 108.42 | always; until the live map is there the built-in one, 74.16 in 14h, and in 14i the 4096×2048 one of 14h, 74.51 |
| Star table, star meshes and constellations, at most | 2.00 | 2.00 | always |
| Milky Way map | 4.19 | 4.19 | once the camera has been over the dark side since the start of plasmashell, which the wait before 14h ensures |
| The night sky's Moon with its placeholder texture | 2.86 | 2.86 | once the Moon has been in the picture; it can come in only during 14i |
| The station's model | – | 23.23 | in ISS Chase (9.26 in Above the ISS) |
| **Together** | **83.57** (79.7 MiB) | **140.70** (134.2 MiB) | |

So 14i − 14h is 57.13 MB, 54.5 MiB per screen and 109.0 MiB for the process with both screens, and 2.73 MiB per screen
more when the Moon has come into the picture only during 14i. The rows themselves are larger than the
table: the driver counts the window's own buffers and Plasma's items too. renderer.md's largest total for ISS Chase,
141.1 MB, also counts what this set-up does not hold: an aurora grid (0.31 MB) and the placeholder textures of the Sun and of another
body (0.13 MB). When a new live cloud map replaces the last one, every three hours, both are held for one redraw interval,
11.53 MB per screen more in 14h and 45.44 MB in 14i; `tools/measure.sh` reads the memory once, at the end of the run, and practically never meets it.
The driver's own ways come on top: [reading it on Nvidia](#gpu-memory-on-nvidia) and [on AMD](#gpu-memory-on-amd).

The lock screen's own entries, for [hardware-checklist.md section 31](hardware-checklist.md#31-iss-the-lock-screen)
(see [Configure the lock screen](#configure-the-lock-screen)); the runs in ISS Chase have `View=issChase`. The lock screen
sends no request; it shows the station from the orbit the desktop loaded last, whatever the desktop's own switch says:

```sh
for kv in Body=earth View=wholeEarth FineTuned=false Motion=fixed NightSky=false SkyLabels=false Clouds=bundled PlaceChosen=true PlaceLatitude=50.09 PlaceLongitude=14.40 Auroras=false Iss=true IssPath=true InfoLine=true DebugFrameCounter=true; do
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
        --group General --key "${kv%%=*}" "${kv#*=}"
done
```

Reading the ISS traffic: CelesTrak's server is `celestrak.org`. In a second terminal, from before the station is
switched on:

```sh
sudo tcpdump -n -i any host celestrak.org
```

tcpdump resolves the host name once, when it starts, so a connection to an address handed out later is missed.
Cross-check with the connections of plasmashell, sampled once per second; in 14a to 14g CelesTrak is the only server
Earth Live contacts, in 14h and 14i the live clouds' server (`clouds.matteason.co.uk`) too (another widget on the
desktop can open its own connections; tell them apart by the time):

```sh
while sleep 1; do date +%T; ss -tnp | grep plasmashell; done
```

One check is one burst of packets to `…:443`: the TCP and the TLS handshake (a few kilobytes, mostly the server's
certificate), one request, and an answer whose body is one row of text, 269 bytes with gzip
([iss-data.md](iss-data.md#the-file)). There is no answer "nothing changed": every check loads the row. Expect one
burst at once when the station or an ISS view is first shown without a stored orbit, none at a start within 2 hours of
the last answer, and else one per 12-hour window aligned to UTC (00:00 and
12:00), at the same time into each window (the process's offset), but none sooner than 2 hours after the last
answer ([iss-data.md](iss-data.md#when-a-request-is-due)): usually 2 a day, at most 3 in 24 hours, restarts included
([iss-data.md](iss-data.md#requests-a-day)). Two bursts at once mean one QML engine per screen
([hardware-checklist.md section 32](hardware-checklist.md#32-iss-the-one-real-request-to-celestrak)).

Before other scenarios, run the script above once more with `view = "wholeEarth"` and `iss = false`: their figures are for
the station off, and the [base script](#configure-the-desktop) does not write `View`.

### Detail scenarios

These scenarios price the [detail tiles](renderer.md#the-detail-window): NASA's full-resolution maps and the water in the Earth's close
views, against the 8K maps alone. They need the detail pack of this build. The build downloads NASA's two files
when they are not in its cache ([development.md](development.md#the-detail-pack)). A pack that is already installed is removed first: an older one of
the same name and version may lack the water ([hardware-checklist.md](hardware-checklist.md), its preparation). "is not installed" from the second
command is no fault:

```sh
nix develop --command tools/build-detail-pack.sh
kpackagetool6 --type KPackage/Generic --remove io.github.m5x.earthlive.detail
kpackagetool6 --type KPackage/Generic --install .scratch/detail-pack/io.github.m5x.earthlive.detail-1.0.tar.xz
```

This sets both screens; `view` is `closeUp` or `horizon`, `tiles` switches the tiles, `motion` is `fixed` or `orbit`, and the second line is the place.
Everything else that draws or loads is off, and the clouds are the built-in map, so the runs of a pair differ by the tiles
alone:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var view = "closeUp", tiles = false, motion = "fixed";
var latitude = 50.09, longitude = 14.40;
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Body", "earth");
    d.writeConfig("View", view);
    d.writeConfig("FineTuned", false);
    d.writeConfig("Motion", motion);
    d.writeConfig("OrbitSpeed", 0.4);
    d.writeConfig("NightSky", false);
    d.writeConfig("Clouds", "bundled");
    d.writeConfig("Auroras", false);
    d.writeConfig("InfoLine", false);
    d.writeConfig("MaximumQuality", false);
    d.writeConfig("Iss", false);
    d.writeConfig("DetailTiles", tiles);
    d.writeConfig("PlaceChosen", true);
    d.writeConfig("PlaceLatitude", latitude);
    d.writeConfig("PlaceLongitude", longitude);
    d.writeConfig("DebugFrameCounter", true);
}'
```

The expected frames per minute of both views standing still and in an orbit at 0.4 °/s, with the night sky off
(`pacing.mjs`, `camera.mjs`; the tiles add no term to it):

```sh
nix develop --command node --input-type=module -e 'import { redrawIntervalMs, framesPerMinute } from "./package/contents/ui/pacing.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; const lim = { maxFps: 30, maxIntervalMs: 60000 }; for (const motion of ["fixed", "orbit"]) for (const v of ["closeUp", "horizon"]) { const cam = VIEWS[v]; console.log(motion + ", " + v + ": expected fpm " + [[3840, 2160], [2160, 3840]].map(([w, h]) => framesPerMinute(redrawIntervalMs(Object.assign({ motion, speed: 0.4, zoom: cam.zoom, pitch: cam.pitch, pixelWidth: w, pixelHeight: h }, lim))).toFixed(2)).join(" / ") + " (3840x2160 / 2160x3840)"); }'
```

It prints 17.46 / 17.46 for `fixed, closeUp`, 55.95 / 55.95 for `fixed, horizon`, 1676.05 / 1676.05 for `orbit, closeUp`
and the cap, 1800.00 / 1800.00, for `orbit, horizon`. The real rates of the orbits stay below these by each update's own
duration ([pacing.md](pacing.md#scheduling)).

**The place by day,** for 15g to 15j. This prints the second line of the script: the place that has the Sun overhead now, and one 84° west
of it. An orbit starts at its place when plasmashell starts and turns 24° a minute to the east, so from there it is 36° west of the
Sun after the wait of two minutes and 36° east of it at the end of a run of three:

```sh
nix develop --command node --input-type=module -e 'import { subsolarOfDate } from "./package/contents/ui/astronomy.mjs"; const s = subsolarOfDate(Date.now()); for (const [west, what] of [[0, "15g and 15h"], [84, "15i and 15j"]]) console.log("var latitude = " + s.lat.toFixed(1) + ", longitude = " + ((s.lon - west + 540) % 360 - 180).toFixed(1) + ";  // " + what);'
```

On 26 December at 12:00 UTC it prints:

```text
var latitude = -23.4, longitude = 0.1;  // 15g and 15h
var latitude = -23.4, longitude = -83.9;  // 15i and 15j
```

**Frame times,** for 15g to 15j. Qt writes the time of every frame to the journal while plasmashell runs with these two variables, and
`tools/measure.sh` then fills its rows `GPU frame time ms` and `longest frame ms` ([the table](#the-table)):

```sh
systemctl --user set-environment QSG_RHI_PROFILE=1 QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true
systemctl --user restart plasma-plasmashell
```

The restarted plasmashell has the variables and writes the lines: both rows with the RX Vega 64, under OpenGL and under Vulkan, and `longest frame ms` alone with the GTX 1080
under OpenGL ES (below).

Switch it off again after the last of these runs, because it writes several lines for each frame:

```sh
systemctl --user unset-environment QSG_RHI_PROFILE QT_LOGGING_RULES
systemctl --user restart plasma-plasmashell
```

- **Which window:** each screen's desktop is a window of its own, and so are panels and pop-ups. A desktop's window is one whose number of frames is about
  that of the rows `frames counted`. A Qt Quick program started from Plasma meanwhile inherits the variables and adds its windows: start none.
- **Missing lines:** the journal may drop some when a run writes many (a line "Suppressed … messages"). The mean stays valid, the number of frames is
  then too small, and the largest value may be missing.
- **No GPU time:** it needs desktop OpenGL 3.3 or Vulkan. Mesa gives plasmashell desktop OpenGL 4.6 on the RX Vega 64, so the time is there. With OpenGL ES the row
  `GPU frame time ms` is `n/a`. Nvidia's driver 580.196.07 gives plasmashell, and
  every Qt program on Wayland, OpenGL ES 3.2, also when desktop OpenGL is asked for, and Vulkan is no way out there, because Plasma's desktop stays black
  ([hardware-checklist.md section 9](hardware-checklist.md#the-vulkan-switch)). Read instead: `longest frame ms`; the frame counter against the expected rate,
  which an orbit stays clearly below when its frames take longer than the redraw interval; and the GPU busy row.
- **What is allowed:** in 15i and 15j a frame may take the redraw interval of that orbit, 35.8 ms ([pacing.md](pacing.md#redraw-interval)), with
  **60 frames per second during motion** on or off. In Horizon the cap applies, 33.3 ms, or 16.7 ms with that switch on. Two screens on one GPU share it, so the means
  of both desktop windows are added. With the RX Vega 64 one window's means are 2.19 ms in 15i and 2.51 in 15j under OpenGL, 2.65 and 2.85 under Vulkan, far below
  35.8, so the condition is met with one window; two together are open.
- **The orbit is what counts:** a GPU with nothing to do between two redraws lowers its clock, so in 15g and 15h, with a redraw every 3.4 s, a frame may take
  longer than in the orbit without meaning anything.

Write the set-up of a run, then restart plasmashell (`systemctl --user restart plasma-plasmashell`), so that no memory of
the run before is counted, wait two minutes and start the run. In 15b and 15d the ground sharpens soon after the globe
appears; if it does not, look for a line with `DetailTiles:` in the journal.

| # | Scenario | Set-up | Command | Expected (landscape / portrait) | Result |
|---|---|---|---|---|---|
| 15a | Close-up, 8K maps alone | the script as printed | `tools/measure.sh detail-closeup-off 300 > detail-closeup-off.md` | `frames per minute` 17.46 / 17.46 ([pacing.md](pacing.md#redraw-interval)) | GTX 1080, OpenGL ES: `frames per minute` 17.50; GPU memory 223 MiB, 74 above plain colour (191 in a session with one [window buffer](#gpu-memory-on-nvidia) less); GPU busy 1.2 %; 9.93 W; CPU 0.12 %; PSS 407 MiB. RX Vega 64, OpenGL: `frames per minute` 17.50; GPU memory 222.6 MiB, 78.0 above plain colour (144.6); GPU busy 0.1 %; 6.09 W; CPU 0.24 %; PSS 314.5 MiB. RX Vega 64, Vulkan: GPU memory 338.6 MiB |
| 15b | Close-up with the detail pack | as 15a with `tiles = true` | `tools/measure.sh detail-closeup 300 > detail-closeup.md` | `frames per minute` as 15a: a window that stays adds no redraw ([pacing.md](pacing.md#the-detail-window)). The GPU busy and power rows against 15a price the tiles in the shader; no figure for them is known | GTX 1080, OpenGL ES: `frames per minute` 17.50; GPU memory 239 MiB. RX Vega 64, OpenGL: `frames per minute` 17.50; GPU memory 263.4 MiB; GPU busy 0.3 %; 6.14 W. RX Vega 64, Vulkan: `frames per minute` 17.50; GPU memory 530.6 MiB right after the window came, 466.6 later |
| 15c | Horizon, 8K maps alone | as 15a with `view = "horizon"` | `tools/measure.sh detail-horizon-off 300 > detail-horizon-off.md` | `frames per minute` 55.95 / 55.95 | GTX 1080, OpenGL ES: `frames per minute` 56.00; GPU memory 191 MiB. RX Vega 64, OpenGL: `frames per minute` 56.00; GPU memory 216.7 MiB; GPU busy 0.5 %; 6.38 W. RX Vega 64, Vulkan: `frames per minute` 56.00 |
| 15d | Horizon with the detail pack | as 15c with `tiles = true` | `tools/measure.sh detail-horizon 300 > detail-horizon.md` | `frames per minute` as 15c. Horizon is the still view with the most redraws, so its GPU busy and power rows against 15c price the tiles best | GTX 1080, OpenGL ES: `frames per minute` 56.00; GPU memory 239 MiB. RX Vega 64, OpenGL: `frames per minute` 55.75; GPU memory 261.4 MiB; GPU busy 0.6 %; 6.35 W. RX Vega 64, Vulkan: `frames per minute` 55.75 |
| 15e | An orbit in Close-up with the detail pack | as 15b with `motion = "orbit"` | `tools/measure.sh detail-orbit 900 > detail-orbit.md` (15 minutes, one orbit) | `frames per minute` at most 1676.05 / 1676.05, by day and by night; every update's own duration keeps the real rate below it ([pacing.md](pacing.md#scheduling)). The orbit shows 6 windows, one every 2.5 minutes, and reads 24 files, 139.2 MB, mostly from the system's file cache; the one more redraw per window, and the one more for the first window, do not show in the rate ([pacing.md](pacing.md#the-detail-window)). The CPU row against the same run with `tiles = false` prices the loading | GTX 1080, OpenGL ES: `frames per minute` 1631.5; CPU 5.57 %; GPU busy 22.0 %; 19.24 W; GPU memory 239 MiB in every one of 1020 samples over six windows. RX Vega 64, OpenGL: `frames per minute` 1579.6; CPU 9.73 %; GPU busy 13.4 %; 12.21 W; GPU memory 262.9 MiB, after a new window 270.4, and once 272.9 for 31 s ([reading it on AMD](#gpu-memory-on-amd)). RX Vega 64, Vulkan: `frames per minute` 1579.1; CPU 9.10 %; GPU busy 14.7 %; 11.45 W; GPU memory 466.6 MiB in 972 of 1029 samples, 530.6 in the other 57 |
| 15f | GPU memory | the `… GPU memory` rows of 15b against 15a and of 15d against 15c | none of its own | 35.6 MB (33.9 MiB) more per screen with the tiles, so 67.9 MiB for the process with both screens: the tiles' 46.4 MB less the 10.8 MB by which the small relief picture is smaller than the fine one ([renderer.md](renderer.md#textures)); 15e holds one window too, never two | GTX 1080, OpenGL ES: with a restart before each run 48 MiB more (191 and 239); within one session 56 to 60 MiB more (191 and 251), because the driver keeps the fine relief picture's 12 MiB while the tiles show ([reading it on Nvidia](#gpu-memory-on-nvidia)). RX Vega 64, OpenGL: with a restart before each run 40.8 MiB more in Close-up (222.6 and 263.4) and 44.7 in Horizon (216.7 and 261.4); within one session 52.2 more (222.6 and 274.8) ([reading it on AMD](#gpu-memory-on-amd)). Under Vulkan it cannot be read |
| 15g | Close-up by day, 8K maps alone | as 15a with the first line of the command above; the timing lines on; plasmashell restarted | `tools/measure.sh --delay 120 detail-day-off 300 > detail-day-off.md` | `frames per minute` 17.46 / 17.46. `GPU frame time ms` of the two desktop windows: about 87 frames each in 5 minutes; no figure for the time is known | GTX 1080, OpenGL ES: `frames per minute` 17.33; GPU busy 1.1 %; 11.96 W; GPU memory 191 MiB. RX Vega 64, OpenGL: `frames per minute` 17.50; `GPU frame time ms` mean 2.20, largest 2.21 (93 frames); `longest frame ms` 1; GPU busy 0.3 %; 6.15 W; GPU memory 218.7 MiB. RX Vega 64, Vulkan: `frames per minute` 17.50; `GPU frame time ms` mean 2.65, largest 2.66 |
| 15h | Close-up by day with the detail pack | as 15g with `tiles = true` | `tools/measure.sh --delay 120 detail-day 300 > detail-day.md` | `frames per minute` as 15g. The GPU memory rows against 15g as in 15f. The frame time against 15g is what the tiles and their water cost, at the clock of a GPU that is mostly idle | GTX 1080, OpenGL ES: `frames per minute` 17.33; GPU busy 1.6 %; 11.93 W; GPU memory 271 MiB, a window buffer included ([reading it on Nvidia](#gpu-memory-on-nvidia)). RX Vega 64, OpenGL: `frames per minute` 17.50; `GPU frame time ms` mean 2.52, largest 2.53 (92 frames); `longest frame ms` 1; GPU busy 0.3 %; 6.12 W; GPU memory 262.8 MiB. RX Vega 64, Vulkan: `frames per minute` 17.50; `GPU frame time ms` mean 2.85, largest 2.86 |
| 15i | An orbit in Close-up by day, 8K maps alone | as 15g with the second line of the command and `motion = "orbit"`; plasmashell restarted in the same line as the run, because the orbit starts with it | `systemctl --user restart plasma-plasmashell; tools/measure.sh --delay 120 detail-day-orbit-off 180 > detail-day-orbit-off.md` | `frames per minute` at most 1676.05 / 1676.05. The means of `GPU frame time ms` of the two desktop windows together below 35.8 ms | GTX 1080, OpenGL ES: `frames per minute` 1633.5; `longest frame ms` 4; GPU busy 23.0 %; 18.58 W; CPU 5.75 %; GPU memory 223 MiB. RX Vega 64, OpenGL: `frames per minute` 1582; `GPU frame time ms` mean 2.19, largest 2.22; `longest frame ms` 2; GPU busy 14.5 %; 12.19 W; CPU 10.30 %; GPU memory 220.6 MiB. RX Vega 64, Vulkan: `frames per minute` 1581; `GPU frame time ms` mean 2.65, largest 2.67; `longest frame ms` 1; GPU busy 15.9 %; 11.65 W; CPU 9.55 % |
| 15j | The same with the detail pack | as 15i with `tiles = true` and the command's second line printed anew | `systemctl --user restart plasma-plasmashell; tools/measure.sh --delay 120 detail-day-orbit 180 > detail-day-orbit.md` | as 15i: also with the tiles below 35.8 ms together. The difference from 15i prices the tiles and their water. `longest frame ms` includes one or two new windows | GTX 1080, OpenGL ES: `frames per minute` 1631.8; `longest frame ms` 13; GPU busy 23.6 %; 18.87 W; CPU 5.95 %; GPU memory 239 MiB. RX Vega 64, OpenGL: `frames per minute` 1576; `GPU frame time ms` mean 2.51, largest 5.17; `longest frame ms` 14; GPU busy 13.2 %; 12.45 W; CPU 10.50 %; GPU memory 262.9 MiB. RX Vega 64, Vulkan: `frames per minute` 1576; `GPU frame time ms` mean 2.85, largest 3.55; `longest frame ms` 13; GPU busy 14.4 %; 11.80 W; CPU 9.87 % |
| 15k | Close-up with the detail pack and everything switched on | below | `tools/measure.sh detail-everything 60 > detail-everything.md` | GPU memory 153.3 MB (146.2 MiB) per screen, 292.4 MiB for the process with both screens, above the row of scenario 1 | GTX 1080, OpenGL ES: GPU memory 337 MiB, 188 above plain colour (149), and 175 above it in a session in which everything was switched on one by one; nothing is unpacked ([reading it on Nvidia](#gpu-memory-on-nvidia)); `frames per minute` 22; GPU busy 1.7 %; 10.1 W; PSS 695 MiB. RX Vega 64, OpenGL: GPU memory 345.3 MiB, 199 to 203 above plain colour (146.5 and 142.5); nothing is unpacked ([reading it on AMD](#gpu-memory-on-amd)); `frames per minute` 22; GPU busy 0.2 %; 6.10 W. RX Vega 64, Vulkan: GPU memory 466.6 MiB, as in 15b |

**15k, everything a close view can hold.** Two places are needed, because the Moon's map is loaded once the Moon has been in the picture and
the Milky Way's once the view has been dark; both then stay. This prints them for this moment:

```sh
nix develop --command node --input-type=module -e 'import { moonImageSpeed } from "./package/contents/ui/skybodies.mjs"; import { subsolarOfDate } from "./package/contents/ui/astronomy.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; const t = Date.now(), s = subsolarOfDate(t); let best = [-1]; for (let lat = -80; lat <= 80; lat += 4) for (let lon = -180; lon < 180; lon += 4) { const camera = Object.assign({ lat, lon }, VIEWS.closeUp); const inView = (ms) => [[3840, 2160], [2160, 3840]].every(([w, h]) => { const m = moonImageSpeed({ camera, timeMs: ms, stepMs: 60000, pixelWidth: w, pixelHeight: h }); return m.inFrame && m.visible; }); let min = 0; while (min < 60 && inView(t + min * 6e4)) min += 5; if (min > best[0]) best = [min, lat, lon]; } const line = (lat, lon, what) => console.log("var latitude = " + lat.toFixed(0) + ", longitude = " + lon.toFixed(0) + ";  // " + what); line(best[1], best[2], "the Moon in the picture for " + best[0] + " minutes and more"); line(-s.lat, (s.lon + 360) % 360 - 180, "midnight");'
```

1. This run asks the live clouds' server for a map (about 5 MB) and NOAA for a forecast at the start of plasmashell, and CelesTrak
   for the orbit when that is due, at most once in 2 hours ([ISS scenarios](#iss-scenarios), "Few requests"). Do not delete the stored orbit.
2. Run this with the first printed line, restart plasmashell and wait until the Moon, the live clouds and the sharp ground show, about two minutes:

   ```sh
   busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
   var latitude = 16, longitude = 12;
   var all = desktops();
   for (var i = 0; i < all.length; i++) {
       var d = all[i];
       d.wallpaperPlugin = "io.github.m5x.earthlive";
       d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
       d.writeConfig("Body", "earth");
       d.writeConfig("View", "closeUp");
       d.writeConfig("FineTuned", false);
       d.writeConfig("Motion", "fixed");
       d.writeConfig("NightSky", true);
       d.writeConfig("SkyLabels", true);
       d.writeConfig("Clouds", "live");
       d.writeConfig("FineClouds", true);
       d.writeConfig("Auroras", true);
       d.writeConfig("Iss", true);
       d.writeConfig("IssPath", true);
       d.writeConfig("DetailTiles", true);
       d.writeConfig("PlaceChosen", true);
       d.writeConfig("PlaceLatitude", latitude);
       d.writeConfig("PlaceLongitude", longitude);
       d.writeConfig("DebugFrameCounter", true);
   }'
   ```

3. Run it with the second line, without a restart, and wait until the Milky Way and the constellations show, about a minute. Then
   run the command of the table.

This holds everything that the largest total of [renderer.md](renderer.md#textures), 153.5 MB per screen, counts, but for three placeholder
textures, 0.2 MB together, which come only with the Moon in the picture, with Mars and with the Sun shown before. Afterwards switch the station off again:
the other scenarios are for the station off.

Before a scenario of another section that does not write `View`, run the script of 15a to 15j with `view = "wholeEarth"` and
`tiles = false`.

The lock screen's own entries, for
[hardware-checklist.md section 43](hardware-checklist.md#43-detail-tiles-the-lock-screen)
(see [Configure the lock screen](#configure-the-lock-screen)); a second run has `DetailTiles=false`:

```sh
for kv in Body=earth View=closeUp FineTuned=false Motion=fixed NightSky=false Clouds=bundled PlaceChosen=true PlaceLatitude=50.09 PlaceLongitude=14.40 Auroras=false Iss=false DetailTiles=true InfoLine=false DebugFrameCounter=true; do
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
        --group General --key "${kv%%=*}" "${kv#*=}"
done
```

### Cloud scenarios

These scenarios price the live cloud map of 8192×4096 texels, which views above zoom 1 show, against the one of 4096×2048, which they
show with **Finest live clouds in close views** off ([clouds.md](clouds.md#the-switch-of-the-finest-map)): its GPU memory, the redraws, a new map during an orbit,
and the downloads. The detail tiles, the auroras, the space station and the night sky are off, so the live clouds' server is the only one Earth Live connects to. The lines before the
loop hold what differs between the scenarios: the view of the landscape and of the portrait screen, `fine` for the entry `FineClouds`, and the motion:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var landscape = "closeUp", portrait = "closeUp", fine = false, motion = "fixed";
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    var g = screenGeometry(d.screen);
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Body", "earth");
    d.writeConfig("View", g.width > g.height ? landscape : portrait);
    d.writeConfig("SideViewLeft", false);
    d.writeConfig("FineTuned", false);
    d.writeConfig("Motion", motion);
    d.writeConfig("OrbitSpeed", 0.4);
    d.writeConfig("Clouds", "live");
    d.writeConfig("FineClouds", fine);
    d.writeConfig("DetailTiles", false);
    d.writeConfig("Auroras", false);
    d.writeConfig("Iss", false);
    d.writeConfig("NightSky", false);
    d.writeConfig("InfoLine", false);
    d.writeConfig("MaximumQuality", false);
    d.writeConfig("PlaceChosen", true);
    d.writeConfig("PlaceLatitude", 50.09);
    d.writeConfig("PlaceLongitude", 14.40);
    d.writeConfig("DebugFrameCounter", true);
}'
```

The expected frames per minute (`pacing.mjs`, `camera.mjs`; the size of the cloud map adds no term to it):

```sh
nix develop --command node --input-type=module -e 'import { redrawIntervalMs, framesPerMinute } from "./package/contents/ui/pacing.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; const lim = { maxFps: 30, maxIntervalMs: 60000 }; for (const [motion, v] of [["fixed", "closeUp"], ["fixed", "sideView"], ["fixed", "wholeEarth"], ["orbit", "closeUp"]]) { const cam = VIEWS[v]; console.log(motion + ", " + v + ": expected fpm " + [[3840, 2160], [2160, 3840]].map(([w, h]) => framesPerMinute(redrawIntervalMs(Object.assign({ motion, speed: 0.4, zoom: cam.zoom, pitch: cam.pitch, pixelWidth: w, pixelHeight: h }, lim))).toFixed(2)).join(" / ") + " (3840x2160 / 2160x3840)"); }'
```

It prints 17.46 / 17.46 for `fixed, closeUp`, 5.89 / 5.89 for `fixed, sideView`, 2.92 / 2.92 for `fixed, wholeEarth` and 1676.05 / 1676.05 for `orbit, closeUp`. A minute in
which a new map is shown counts one redraw more.

**Few requests.** Every start of plasmashell downloads the map again, because nothing is kept on disk ([clouds.md](clouds.md#no-disk-cache)). So restart it only where the table says so. Before 16a,
16b and 16c write the set-up, restart plasmashell (`systemctl --user restart plasma-plasmashell`), so that no memory of the run before is counted, and wait two minutes, until the live map is shown.
How the GPU memory rows of 16a to 16d are to be read: [GPU memory on Nvidia](#gpu-memory-on-nvidia), [GPU memory on AMD](#gpu-memory-on-amd).

| # | Scenario | Set-up | Command | Expected (landscape / portrait) | Result |
|---|---|---|---|---|---|
| 16a | Close-up, the switch off | the script as printed; plasmashell restarted | `tools/measure.sh clouds-closeup-small 300 > clouds-closeup-small.md` | `frames per minute` 17.46 / 17.46. GPU memory for the maps and the clouds 74.4 MB (71.0 MiB) per screen ([renderer.md](renderer.md#textures)), next to the window's own buffers | |
| 16b | Close-up, the switch on | as 16a with `fine = true`; plasmashell restarted | `tools/measure.sh clouds-closeup 300 > clouds-closeup.md` | `frames per minute` as 16a. GPU memory 108.4 MB (103.3 MiB) per screen: against 16a 33.9 MB (32.3 MiB) more, 64.7 MiB for the process with both screens. The GPU busy and power rows against 16a price the larger map; no figure for them is known | |
| 16c | Side View, the switch on | as 16b with `landscape = "sideView"`, `portrait = "sideView"`; plasmashell restarted | `tools/measure.sh clouds-sideview 300 > clouds-sideview.md` | `frames per minute` 5.89 / 5.89. GPU memory as 16b | |
| 16d | Close-up in an orbit, across a check | as 16b with `motion = "orbit"`, with no restart; the traffic log below and the once-a-second loop for the GPU memory of the [Sun scenarios](#sun-scenarios) running; started 5 minutes before the check, whose time the log of an earlier window tells | `tools/measure.sh clouds-orbit 900 > clouds-orbit.md` (15 minutes, one orbit) | `frames per minute` at most 1676.05 / 1676.05; every update's own duration keeps the real rate below it ([pacing.md](pacing.md#scheduling)). One burst in the traffic log, of about 5 MB when the map is new. For one redraw interval, 36 ms, at most 45.4 MB (43.3 MiB) per screen more GPU memory, which a loop with one sample a second rarely meets, then 16b's figure again. The motion is judged in [hardware-checklist.md section 46](hardware-checklist.md#46-sharper-live-clouds) | |
| 16e | Two screens, one far and one near | as 16b with `landscape = "wholeEarth"`; plasmashell restarted; the traffic log below from before the restart for at least two windows (more than 6 hours) | `tools/measure.sh clouds-two-screens 300 > clouds-two-screens.md` | `frames per minute` 2.92 / 17.46. One download per window for both screens, of the larger map, about 5 MB. At the start the smaller map may be requested too, because the screen in Whole Earth can start first; its transfer is then cut short or, if it was quicker, complete. Two bursts at two different minutes of a window mean one QML engine per screen. GPU memory of the landscape screen's clouds 11.4 MB, the larger map at half its size, or 11.5 MB | |
| 16f | The lock screen in Close-up | desktop as 16a with `Clouds` `bundled` (`d.writeConfig("Clouds", "bundled");`), so that any connection to the server would come from the greeter; the lock screen as written below; the traffic log running | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-clouds 300 > locked-clouds.md` | the built-in clouds; the greeter's `updates_pm` 18 / 18 with the info line on, 17.46 / 17.46 without it ([its `fpm` is higher](#check-the-frame-counter)); no burst in the traffic log | |

Before a scenario of another section that does not write `View`, run this script with `landscape = "wholeEarth"`, `portrait = "wholeEarth"` and `fine = true`.

The lock screen's own entries for 16f (see [Configure the lock screen](#configure-the-lock-screen)); `InfoLine=true` shows that the line does not say "Live clouds", and adds a redraw at
the start of every minute ([pacing.md](pacing.md#info-line)):

```sh
for kv in Body=earth View=closeUp FineTuned=false Motion=fixed NightSky=false Clouds=live FineClouds=true PlaceChosen=true PlaceLatitude=50.09 PlaceLongitude=14.40 Auroras=false Iss=false DetailTiles=false InfoLine=true DebugFrameCounter=true; do
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
        --group General --key "${kv%%=*}" "${kv#*=}"
done
```

Reading the cloud traffic: the live clouds' server is `clouds.matteason.co.uk`. In a second terminal, from before the set-up is written:

```sh
sudo tcpdump -n -i any host clouds.matteason.co.uk
```

tcpdump resolves the host name once, when it starts, so a connection to an address handed out later is missed. Cross-check with the connections sampled once a second, of plasmashell and, for
16f, of the greeter; with this section's script Earth Live connects to no other server (another widget on the desktop can open its own; tell them apart by the time):

```sh
while sleep 1; do date +%T; ss -tnp | grep -E "plasmashell|kscreenlocker"; done
```

One check is one burst of packets to `…:443`: the TCP and the TLS handshake (a few kilobytes), one request, and then either a short answer (`304`, the map is unchanged) or the new map, about 1.5 MB of
4096×2048 or 5 MB of 8192×4096 texels. TLS hides which file is asked for; its size tells it. Count the bursts per three-hour window aligned to UTC (00:00, 03:00, … 21:00): one at once when a map is first wanted
(after a restart of plasmashell too), then one per window, at the same offset into each (drawn once per process for each of the two maps), and nothing between
([clouds.md](clouds.md#live-cloud-fetch-policy)). A server that ignores the condition starts to send the map at every check, and the wallpaper ends that transfer early.

## The table

| Row | Meaning | Source |
|---|---|---|
| `plasmashell CPU %`, `kscreenlocker_greet CPU %` | CPU time used during the run divided by its length; 100 % is one core | `utime + stime` from `/proc/<pid>/stat` at the first and last sample, in clock ticks (`getconf CLK_TCK`, 100 when unavailable) |
| `… PSS MiB` | proportional set size at the end of the run: private memory plus a share of shared memory | `Pss:` in `/proc/<pid>/smaps_rollup` |
| `… GPU memory MiB (AMD)` | video memory of the process, which is more than its textures ([reading it on AMD](#gpu-memory-on-amd)) | DRM fdinfo, `/proc/<pid>/fdinfo/*`: `drm-memory-vram` (or `drm-resident-vram`), summed once per `drm-client-id` (kernel documentation "DRM client usage stats") |
| `… GPU memory (NVIDIA)` | GPU memory of the process as the NVIDIA driver lists it, in whole MiB; it does not follow the textures exactly ([reading it on Nvidia](#gpu-memory-on-nvidia)) | `Used GPU Memory` of the process in `nvidia-smi -q -d PIDS` |
| `AMD GPU busy % (cardN)` | mean GPU load | `/sys/class/drm/cardN/device/gpu_busy_percent` (amdgpu) |
| `AMD GPU power W (cardN)` | mean power of the GPU | `/sys/class/drm/cardN/device/hwmon/hwmon*/power1_average`, else `power1_input`, in microwatts (amdgpu hwmon) |
| `NVIDIA GPU busy % (gpu N)`, `NVIDIA GPU power W (gpu N)` | mean GPU load and power per GPU | `nvidia-smi --query-gpu=utilization.gpu,power.draw --format=csv,noheader,nounits` |
| `frames per minute (app=… screen=…)` | mean of the frame counter's `fpm` per process and screen; for the lock screen not the wallpaper's rate ([its counter](#check-the-frame-counter)) | `earthlive-pacing` lines in `journalctl --user` between the run's start and end |
| `frames counted (app=… screen=…)` | frames the instance drew in the counted minutes; what it drew in a minute that a change of view or body cut short, and during a camera flight, is left out | sum of the `fpm` values of the `earthlive-pacing` lines between the run's start and end (one line per minute) |
| `GPU frame time ms (window …)` | the GPU's own time of a frame, mean and largest value, per window; only with the variables of the [detail scenarios](#detail-scenarios), "Frame times", and never under OpenGL ES | Qt's lines `last retrieved GPU frame time was …` in the same journal, which `QSG_RHI_PROFILE=1` adds to those of the next row |
| `longest frame ms (window …)` | the longest time the window's render thread was busy with one frame: uploads and the compiling of shaders show here, and the wait for the display is in it | Qt's lines `frame rendered in …` in the same journal, with `QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true` |

A process is found by its name among the current user's processes; of several with one name the one with the highest PID counts. The name is that
of `/proc/<pid>/comm`, which the kernel cuts to 15 characters (proc(5)). On NixOS the programs are wrapped and run as `.<name>-wrapped`, so there are two forms:

| Program | Name | Name on NixOS |
|---|---|---|
| the desktop, `plasmashell` | `plasmashell` | `.plasmashell-wr` |
| the lock screen, `kscreenlocker_greet` | `kscreenlocker_g` | `.kscreenlocker_` |

On NixOS the lock screen's two helper processes, `kscreenlocker_worker`, have the name `.kscreenlocker_` too. So a process with a name of the last column counts only when
the first word of its command line (`/proc/<pid>/cmdline`) names the program as well, without its folder: `<name>` or `.<name>-wrapped`.

**The lock screen's memory needs root.** The lock screen's program keeps other programs of the same user out, so the kernel refuses them its `smaps_rollup` and `fdinfo`. The rows
`kscreenlocker_greet PSS MiB` and `kscreenlocker_greet GPU memory MiB (AMD)` are then `n/a`, with "permission denied, readable as root" in the source column; its CPU row needs no root.
The script reads both rows once, at the end of a run, so a short second run as root fills them. Root finds the processes of every user:

```sh
sudo -v; (sleep 5; loginctl lock-session) & sudo tools/measure.sh --delay 15 locked-memory 1 > locked-memory.md
```

The rows from the journal are `n/a` in this run, because root's journal is not the user's. Root reads both memory rows (seen with RX Vega 64,
OpenGL; the figures are in [scenario 6](#run-a-scenario)).

A source
that a machine lacks prints `n/a` with the reason in the source column; the script never fails for
a missing source. Plasma runs one wallpaper instance per screen in one plasmashell process, so the
process rows cover both screens, while the frames-per-minute rows are per screen.

## GPU memory on Nvidia

[renderer.md](renderer.md#textures) counts the bytes of the textures. The row `… GPU memory (NVIDIA)` shows what the driver holds for the process, and that
differs in four ways (seen with GTX 1080, OpenGL ES; AMD's ways are [below](#gpu-memory-on-amd), Intel is open):

1. **Whole MiB:** `nvidia-smi` prints no fractions, so a texture such as the auroras' grid (0.30 MiB) cannot be seen.
2. **Blocks of 2 MiB:** the driver gives each texture whole blocks of 2 MiB. Measured with one texture per process, above the 4 MiB of an empty window:

   | Texture | Its own size, MiB | In `nvidia-smi`, MiB |
   |---|---|---|
   | `day.ktx`, `night-linear.ktx` | 24.0 each | 24 each |
   | `relief-water.ktx` | 12.0 | 12 |
   | `relief-water-coarse.ktx` | 1.69 | 4 |
   | a night tile of the detail pack | 4.85 | 6 |
   | a day tile of the detail pack | 6.21 | 8 |
   | eight tiles and `relief-water-coarse.ktx` together | 45.9 | 60 |

   So BC1, sRGB BC1 and BC3 stay compressed, and a window of detail tiles costs 46 to 48 MiB more than the fine relief picture instead of 33.9.
3. **Freed textures stay counted:** they go after one to two minutes, or not while the process runs. After the detail tiles were switched off in Close-up the row
   stood at 251 MiB for 70 s, then at 237, and at 195 after 131 s. The change from Close-up with the tiles to Whole Earth gave 209 within 3 s. The live
   clouds' step from Whole Earth to Close-up, 239 to 283 MiB, was still there 3 minutes after the return, and then 271. 40 s with Mars changed
   nothing. While the tiles show, the fine relief picture's 12 MiB are not given back, so within one session the tiles cost 56 to 60 MiB.
4. **A window buffer comes and goes:** one buffer of a 3840×2160 window has 31.6 MiB. The plain colour itself read 149 MiB and at another time 117, and Close-up
   without the tiles 223 and 191: in both cases Close-up is 74 MiB above the plain colour.

How to compare two states there:

- Take both figures in one session of plasmashell, each after the view has stood still for a few minutes, and the plain colour in the same session too.
- A difference from the expected figure near a multiple of 31.6 MiB is most likely a window buffer and no texture. Measure again before you record it. About 63 MiB
  too many that stay in every session can also mean that the driver unpacks BC3
  ([hardware-checklist.md section 41](hardware-checklist.md#41-detail-tiles-gpu-memory), step 5): record them.
- A few MiB per texture too many are the driver's blocks.
- A texture that the driver unpacks would show a multiple of its size: 192 MiB instead of 24 for the day map
  ([hardware-checklist.md section 37](hardware-checklist.md#37-8k-maps-gpu-memory)).

With everything switched on (15k) this adds up to 175 to 188 MiB above the plain colour instead of 146.2. Nothing is unpacked, and the project owner has accepted the
figure: the wallpaper stays as it is.

Under Vulkan `nvidia-smi` counts the blocks of the Vulkan allocator instead of the textures: 60 MiB for `day.ktx` alone and 177 for the eight tiles with the small relief picture. The
budget cannot be read there.

## GPU memory on AMD

The row `… GPU memory MiB (AMD)` is the video memory of the whole process, as the kernel counts it, and not the sum of the textures that
[renderer.md](renderer.md#textures) counts (seen with RX Vega 64, OpenGL, one 3840×2160 screen; Vulkan: at the end of this section).

**What is not the wallpaper's.** The plain colour alone reads 142.5 to 146.5 MiB. 41.06 of it are the window's depth and stencil buffer, 64.12 its two colour buffers of 32.06 each, and 8.06
the texture atlas of the panel; the rest are small buffers.

**What the textures take.** Each has a buffer of its own:

| Texture | Its own size, MiB | Its buffer, MiB |
|---|---|---|
| `day.ktx`, `night-linear.ktx` | 24.0 each | 24.00 each |
| `relief-water.ktx` | 12.0 | 12.00 |
| `relief-water-coarse.ktx` | 1.69 | 1.88 |
| a night tile of the detail pack | 4.85 | 5.06 |
| a day tile of the detail pack | 6.21 | 7.50, or a reused buffer of 8.06 |
| the built-in cloud map, 2048×1024 with mip levels | 10.67 | 12.06 |
| a body's map, 4096×2048 with mip levels, for example Mars's | 42.67 | 48.19 |
| the packed live cloud map of 4096×528 texels | 11.00 | 16.13 |
| the packed live cloud map of 8192×1040 texels | 43.33 | 56.50 |

So BC1, sRGB BC1 and BC3 stay compressed, and the three maps have their exact size. A picture with mip levels takes 13 % more where its sides are powers of two, and the packed cloud maps about
50 and 30 % more. Small textures and buffers share blocks of 2 MiB.

**What moves the row without the wallpaper:**

1. **The window's colour buffers:** two or three of 32.06 MiB at 3840×2160. The third comes and goes with the frame rate.
2. **Uploads** pass through copies in system memory (GTT), which the list below shows too.
3. **Qt's picture cache** holds a left body's map for a minute or more. With Mars the row read 202.7 MiB, and a minute after the return to the Earth 282.8, with Mars's map still
   in the list.
4. **The driver keeps freed buffers** for reuse until the next buffer is freed. After the change from Close-up with the tiles to Whole Earth the row stood at 276.8 MiB for 70 s. After the tiles were
   switched off in Close-up it read 224.6 within 3 s.

**The buffers one by one.** The kernel lists them in debugfs. This needs root and a mounted debugfs (`/sys/kernel/debug`):

```sh
sudo sh -c 'set -- /sys/kernel/debug/dri/*/amdgpu_gem_info; cat "$1"' | awk '/^pid/ { shown = /plasmashell/ } shown'
```

A card has several folders with the same list there, so the command reads the first one. It prints one block for each DRM file that plasmashell has open, headed by a line with the process, and
in it one line for each buffer: its size in bytes in the second column, then where it lies, `VRAM` or `GTT` (the format of kernel 6.18). A buffer that several files have open is in several blocks
and counts once.

How to compare two states there:

- Restart plasmashell before each of the two, and wait two minutes, until everything is loaded. In one session the row holds what the state before left behind.
- Where the difference is not the expected one, the list decides and not the row: look for the textures of the table above and for buffers of 32.06 MiB, the window's.
- A texture that the driver unpacks would show in the list with a multiple of its size: 192 MiB instead of 24 for the day map
  ([hardware-checklist.md section 37](hardware-checklist.md#37-8k-maps-gpu-memory)).

With everything switched on (15k) the row reads 345.3 MiB, 199 to 203 above the plain colour instead of 146.2. The live cloud map's buffer is 13.2 MiB larger than the map, and the eight
tiles' buffers together 6.0 larger than the tiles. The rest is not broken down; small textures and buffers take blocks of 2 MiB. Nothing is unpacked, and the project owner has accepted the figure: the wallpaper stays as it is.

**Under Vulkan** Qt's allocator takes blocks of 64 and 128 MiB, and the row moves in such steps, so nothing can be read to the MiB there: the plain colour reads 274.5 MiB, Close-up 338.6, and both Close-up
with the tiles and everything switched on 466.6.
