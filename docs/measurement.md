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
are [below](#night-sky-scenarios).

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
motion mode (`fixed`, `orbit` or `sun`) and the frame counter on:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Motion", "fixed");
    d.writeConfig("DebugFrameCounter", true);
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
0.00; a place in deep night has `deep` near 1.00. Set `PlaceLongitude` (and `PlaceLatitude` 50.09) to
one of them, and re-run the command if the run lasts long enough for the place to cross into another
state. The expected frames per minute are computed from the pacing model for Whole Earth with the
default settings ([pacing.md](pacing.md#rates-with-the-sky)); "landscape" is the 3840×2160 screen,
"portrait" the 2160×3840 one.

| # | Scenario | Set-up | Command | Expected `fpm` (landscape / portrait) |
|---|---|---|---|---|
| 8a | `fixed`, night sky on, by day | `Motion` `fixed`, `NightSky` true, a place with `dark` 0.00 | `tools/measure.sh sky-day 300 > sky-day.md` | 2.92 / 2.92, the same as 2b by day |
| 8b | `fixed`, night sky on, dark but not deep night | as 8a, a place with `dark` above 0.01 and `deep` 0.00 | `tools/measure.sh sky-dark 300 > sky-dark.md` | 18.60 / 18.71; prices the pacing rule with the stars alone |
| 8c | `fixed`, night sky on, deep night | as 8a, a place with `deep` near 1.00 | `tools/measure.sh sky-deep 300 > sky-deep.md` | 18.60 / 18.71, as 8b; the GPU busy and power rows against 8b price the Milky Way's pass |
| 8d | `fixed`, night sky off, deep night | as 8c with `NightSky` false | `tools/measure.sh sky-off-deep 300 > sky-off-deep.md` | 2.92 / 2.92; every row of 8c against 8d prices the whole night sky at night |
| 8e | `fixed`, constellations on, deep night | as 8c with `SkyLabels` true | `tools/measure.sh sky-labels 300 > sky-labels.md` | 18.60 / 18.71, as 8c; the `plasmashell CPU %` against 8c prices the labels |
| 8f | `orbit`, night sky on, one full orbit | `Motion` `orbit` (default speed), `NightSky` true | `tools/measure.sh sky-orbit 900 > sky-orbit.md` | per minute near 1800 while the camera is over the dark side and 280.48 by day (2a's rate); 972.53 / 972.71 over the whole orbit, which is dark for 45.6 % of its 15 minutes when it starts above the default place at 00:00 UTC on 20 March 2026 (the share follows the season) |
| 8g | GPU memory once the Milky Way map has loaded | 8c and 8d in Whole Earth; then `View` `closeUp` with `Clouds` `live` in deep night, night sky on and off | the `… GPU memory` rows of 8c, 8d and the Close-up runs | the differences of [renderer.md](renderer.md#textures)'s night-sky table; [hardware-checklist.md section 9](hardware-checklist.md#9-the-milky-way-map) checks that the map stays BC1 |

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
