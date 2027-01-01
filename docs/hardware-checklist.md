# Checks on real hardware: settings page, info line, night sky, solar eclipse, Moon and planets, Earth & Moon view, other bodies, the Sun and its live image, city lights at small globe sizes, the auroras, the space station (ISS), the 8K maps, the water that reflects the Sun, the detail tiles and their pack, the sharper live clouds

The settings page, the info line, the "maximum quality" setting, the translations, the night sky
(its switches, the star image, the Milky Way map and the constellation labels), the solar eclipse
(the shadow's look and its notice), the Moon and the planets in the night sky (their look, the
Moon's day rate and their names), the Earth & Moon view with the lunar eclipse, the other bodies,
the Sun with its live image, the city lights at small globe sizes, the auroras, the space station (ISS), the 8K maps,
the water that reflects the Sun, the detail tiles with the optional detail pack, and the sharper live clouds are tested
headless (`tools/settings-test.sh`, `tools/pacing-test.sh`,
`tools/render-test.sh`, `tools/clouds-test.sh`, `tools/detail-pack-test.sh`; [development.md](development.md)). The development host has no Plasma session
and renders with Mesa llvmpipe only, so Plasma's own hosts and real GPUs are left to the items below.
Each item lists its steps and the expected result; record the outcome next to it, with the GPU, the driver and the graphics API.

Two machines have been through the items that carry an outcome. Both are virtual machines with NixOS, Plasma 6.8.4 with KWin on Wayland,
Qt 6.12.0 and one 3840×2160 screen at 100 %, rotated for portrait:

- **Seen, GTX 1080, OpenGL ES**: a GeForce GTX 1080 with driver 580.196.07 under OpenGL ES 3.2;
- **Seen, RX Vega 64, OpenGL** and **Seen, RX Vega 64, Vulkan**: a Radeon RX Vega 64 with kernel 6.18.67 and Mesa 26.3.2, under desktop OpenGL 4.6
  (radeonsi) and under Vulkan (RADV).

Intel, two screens and every item without an outcome are open. An outcome confirms an item for that machine and graphics API only, and where it names a part of the item,
for that part only.

Preparation, on a Plasma 6.8 or later Wayland session with the repository checked out:

```sh
tools/dev-install.sh
systemctl --user restart plasma-plasmashell
```

The space station is on by default. While it is on and the Earth is shown, or an ISS view is chosen, the wallpaper asks
CelesTrak for its orbit when a request is due: at once while no orbit is stored, never within 2 hours of the last answer,
restarts of plasmashell included ([iss-data.md](iss-data.md#the-record)). The station stays off between the sections
below, because their figures are for the station off: [section 1](#1-the-page-in-desktop-and-wallpaper) checks it on and
leaves it off, the desktop script of [measurement.md](measurement.md#configure-the-desktop) switches it off too, and it
is on only where a section says so. After such a section switch it off again and leave the two ISS views.

**The detail pack** of sections [39](#39-8k-maps-bc1-and-srgb-bc1-on-amd-and-nvidia) to [46](#46-sharper-live-clouds) must be the
one of this build. The night tiles of a pack built before the tiles held the water say nothing about it, and the wallpaper then
takes all but the brightest ground under the tiles for water: where the Sun is reflected, a grey veil of light lies over forest and dry land. Name and version of both
packs are the same (1.0), so neither the wallpaper nor the settings page warns. Remove the installed pack, build this one and check
it, install it and restart plasmashell ("is not installed" from the first command is no fault):

```sh
kpackagetool6 --type KPackage/Generic --remove io.github.m5x.earthlive.detail
nix develop --command bash -c 'tools/build.sh && tools/build-detail-pack.sh && tools/check-detail-pack.sh .scratch/detail-pack/io.github.m5x.earthlive.detail-1.0.tar.xz'
kpackagetool6 --type KPackage/Generic --install .scratch/detail-pack/io.github.m5x.earthlive.detail-1.0.tar.xz
systemctl --user restart plasma-plasmashell
stat -c %s ~/.local/share/kpackage/generic/io.github.m5x.earthlive.detail/contents/tiles-1/night-0-0.ktx
```

Expected: `check-detail-pack: PASS`, and at the end `5089604` (seen on both machines). A night tile without the water has 2544836 bytes. A pack in a system
folder, as on NixOS, is replaced by an update of the flake input and a rebuild; look at the same file there
([section 44](#44-detail-tiles-nixos)).

### The test session

A locked session or a dark screen spoils the checks: the desktop then draws nothing, and its frame counter's line reads `fpm=0.0` beside
running `updates_pm` and `paused=false` ([pacing.md](pacing.md#compositor-baseline)). Plasma locks an idle session after 5 minutes by default, which is the length
of most runs of [measurement.md](measurement.md#run-a-scenario). So switch the automatic lock off:

```sh
kwriteconfig6 --file kscreenlockerrc --group Daemon --key Autolock false
busctl --user call org.freedesktop.ScreenSaver /ScreenSaver org.kde.screensaver configure
```

KWin reads the entry only when it starts or after the second command. In **System Settings → Power Management** switch off that an idle
machine dims or turns off the screen or goes to sleep. Where you write these settings to `powerdevilrc` yourself while powerdevil runs, it reads them only after
`systemctl --user restart plasma-powerdevil`. Afterwards undo both: the first command with `true` in place of `false`, the second as it is, and the
settings of the power management.

## 1. The page in "Desktop and Wallpaper"

1. Right-click the desktop → **Desktop and Wallpaper** → Wallpaper type **Earth Live**.
2. Scroll through the page: the sections View, Place, Motion, Clouds, Display and About appear in this
   order; the labels of all sections line up with the dialog's own "Layout:" and "Wallpaper type:"
   labels; no text is cut off and no horizontal scroll bar appears, also with the dialog made as
   narrow as it goes.
3. Select **Close-up**: the dialog marks unsaved changes; **Cancel** leaves the desktop unchanged;
   reopen, select **Close-up** again and press **Apply**: the camera flies to the close-up view.
4. Move the **Zoom** slider and press **OK**: the camera flies to the new zoom; reopening shows the
   slider where it was left and **Reset to View** enabled.
5. Change a setting and close the dialog with the window's close button: Plasma asks whether to apply
   or discard the changes.
6. Keyboard: Tab moves through every control in order; Space toggles radio buttons and switches; in
   **Search** type `prag`, press Down and Return: the active-place line shows Prague.
7. Expected: every change takes effect only on Apply or OK, as described in
   [settings.md](settings.md).
8. The night sky's switches, in a dark view (a real night at the place, or a chosen place found as in
   [measurement.md](measurement.md#night-sky-scenarios)): the Display section shows **Night sky:
   Show the stars, the Milky Way, the Moon and the planets** (on) and **Constellations: Show constellations & deep-sky
   objects** (off), the latter showing a single `&`, not `&&`. Switch the constellations on
   and apply: the figures and names appear. Switch the night sky off: the constellations switch greys
   out at once and keeps its tick; apply: the stars, the Milky Way and the constellations disappear.
   Switch the night sky on again and apply: the stars and the constellations come back, and the
   constellations switch is available and still ticked.
9. With the Earth selected, Display also shows **Auroras: Show auroras (live from NOAA)** and **Space station: Show the
   ISS (live position)** with **Show its orbit** below it. On a desktop where Earth Live was not set up before, all
   three are on. Select Whole Earth and apply: the path is there without a click on these switches, and marker and
   label with it where the station is in view. Switch the station off: **Show its orbit** greys out and keeps its tick;
   apply: marker, label and path disappear. Switch it on again and apply: they are back at once, without a new request
   within 2 hours of the last one, because plasmashell holds the orbit. Switch it off once more and apply. With the
   station off, select **ISS Chase** or **Above the ISS** in the View section: the fine-tuning sliders and the Motion
   section's controls grey out, and **Show its orbit** can be used ([settings.md](settings.md#space-station)); select
   Whole Earth again before you apply. Where no orbit was stored, Earth Live has sent CelesTrak one request, so
   [section 32](#32-iss-the-one-real-request-to-celestrak), which deletes the stored orbit, has to be at least 2 hours
   away from this section. Leave the station off: the figures of the other sections are for the station off.
10. Below the station, with the Earth selected, Display shows **Map detail: Show full-resolution maps in close views**, on.
    Without the detail pack its help says that the pack is not installed, with the button **Open the Releases Page** below
    it; with the pack it says that the pack is installed, and there is no button ([settings.md](settings.md#map-detail)).
    The tiles, the pack and the button are checked in sections [40](#40-detail-tiles-the-look-on-the-4k-screens) to
    [45](#45-detail-tiles-the-releases-button).
11. The Clouds section shows **Cloud detail: Finest live clouds in close views**, on, below the three cloud modes, with its help
    below it. With **Live** and the Earth selected it can be used. Select **Built-in**, then **Off**, then with **Live** another
    body: each time the switch greys out, keeps its tick and does not react to a click. Select **Live** and the Earth again: it can be used
    ([settings.md](settings.md#clouds)). What it changes in the picture is checked in [section 46](#46-sharper-live-clouds).

## 2. The page in System Settings → Screen Locking → Configure Appearance…

1. Open **System Settings → Screen Locking → Configure Appearance…** and choose Wallpaper type **Earth Live**.
2. Change several settings (a view, a quick place, **Show the info line**): **Apply** becomes
   available at once.
3. Switch **Show constellations & deep-sky objects** on, then **Night sky** off: **Apply** becomes
   available after each, and the constellations switch greys out, still ticked, when the night sky
   goes off.
4. Press **Defaults**, then **Apply**: the page shows Whole Earth, the default place line, Stay above
   your place, Live clouds, **Finest live clouds in close views** on, info line off, night sky on, constellations off (and available), **Auroras** on,
   **Show the ISS (live position)** on, **Show its orbit** on and not greyed out, **Show full-resolution maps in
   close views** on, maximum quality off and frame counter off, and
   `kreadconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive --group General --key View`
   prints `wholeEarth` (or nothing, which means the default); the same command with `--key FineClouds`, `--key NightSky`,
   `--key Auroras`, `--key Iss`, `--key IssPath` and `--key DetailTiles` prints `true` and with
   `--key SkyLabels` prints `false` (or nothing for any of them).
5. Expected: the page loads without errors (`journalctl --user -b | grep -i earthlive` shows no QML
   warning from `config.qml` or `contents/ui/settings/`).

## 3. The info line on the desktop

1. Switch **Show the info line** on and apply.
2. Expected with Plasma's default panel (bottom, floating): bottom left above the panel, 32 px from the left edge of the
   screen and 28 px above the gap over the panel (logical pixels), the line
   `<place>  ·  <date and time>  ·  Sun overhead at …` in the formats of **System Settings → Region & Language**,
   followed by "Live clouds" while a live map is shown and, only with **Show the ISS** on ([section
   1](#1-the-page-in-desktop-and-wallpaper) leaves it off), by the next visible pass ([section
   33](#33-iss-a-visible-pass)); the time changes exactly when the clock's minute changes; on the portrait screen the
   line stays inside the screen and wraps upwards if it is wider than the screen.
3. The line's place, each time at once and without a restart of Plasma (panel settings: right-click on the panel, **Show
   Panel Configuration**):

   | Change | Expected place of the line |
   |---|---|
   | The panel made thicker | moves up with it, 28 px above its gap |
   | The panel's floating switched off | moves down with it, 28 px above the panel |
   | The panel moved to the left edge | 32 px to the right of the gap beside the panel, 28 px above the bottom edge of the screen |
   | The panel moved to the top or the right edge | 32 px from the left and 28 px above the bottom edge of the screen |
   | The panel moved to another screen | there above the panel; on the screen it left, 28 px above the bottom edge |
   | Visibility "Dodge windows", with a maximised window and without | above the panel's place, also while the panel is hidden |
   | Visibility "Auto hide" | 28 px above the bottom edge; the panel covers the line while it is shown |
   | The panel removed | 32 px from the left and 28 px above the bottom edge |
   | The screen rotated or its resolution changed | clear of the panel on the new screen |

   Seen, RX Vega 64, OpenGL: above the default panel (bottom, 46 px, floating), beside the panel at the left edge, 28 px above the bottom edge with "Auto hide", and in
   portrait above the panel. The other rows are open, and so is whether the line follows at once.

4. The redraws a minute: switch the frame counter on ([measurement.md](measurement.md#check-the-frame-counter)), choose
   Whole Earth and Stay above your place, and set the switches of each row. Expected `updates_pm` on a 3840×2160 and a
   2160×3840 screen at 100 %:

   | Show the ISS | Night sky | View | Info line on | Info line off |
   |---|---|---|---|---|
   | off | off | by day or by night | 3 | 2.9 on average |
   | off | on | dark | 19 | 18.6 (3840×2160), 18.7 (2160×3840) on average |
   | on | off | the station's marker in view | changes from minute to minute, at most 15 | the same, at most about 14 |
   | on | off | the marker out of view | 3 | 2.9 on average |

   With the line on, every minute starts with a redraw, so the count is the rate rounded up
   ([pacing.md](pacing.md#info-line), [the night sky's rates](pacing.md#rates-with-the-sky), [the marker's
   rates](pacing.md#rates-with-the-marker)). The first row needs the night sky off also by day: with it on, the Moon in
   view by day raises the rate to between 13.69 and 20.15, 18.20 in portrait
   ([pacing.md](pacing.md#the-moons-day-term)). A minute in which a new aurora forecast or a new live cloud map arrives
   can count one redraw more for each. Compare from the second line after a change
   ([measurement.md](measurement.md#check-the-frame-counter)). The rows with **Show the ISS** on need the station's orbit, which is stored after
   [section 1](#1-the-page-in-desktop-and-wallpaper); switch the station off again afterwards.

## 4. The info line on the lock screen

1. Configure the lock screen as in [measurement.md](measurement.md#configure-the-lock-screen) and
   add the info line:

   ```sh
   kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
       --group General --key InfoLine true
   ```

2. Lock with `loginctl lock-session`.
3. Expected: the line appears as on a desktop without panels, 32 px from the left and 28 px above the bottom edge of the
   screen, without "Live clouds" and without a visible pass of the space
   station: the greeter blocks network access, so the built-in clouds are shown with `Clouds` set to `live`, and the
   script switches the station off. It changes on the minute. With the station on in the lock screen's settings and a
   stored orbit the line can name the next pass ([section 31](#31-iss-the-lock-screen)).

   Seen, RX Vega 64, OpenGL: the line 32 px from the left and 28 px above the bottom edge.

## 5. Translations in each host

1. Build a pseudo catalog and install it into the package and into the user's locale directory:

   ```sh
   nix develop --command tools/settings-test.sh   # writes build/settings/pseudo.po
   mkdir -p package/contents/locale/de/LC_MESSAGES ~/.local/share/locale/de/LC_MESSAGES
   nix develop --command msgfmt -o package/contents/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo build/settings/pseudo.po
   cp package/contents/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo ~/.local/share/locale/de/LC_MESSAGES/
   tools/dev-install.sh
   ```

2. Desktop: `systemctl --user stop plasma-plasmashell; LANGUAGE=de plasmashell --replace &`, open the
   settings page and switch the info line on. Expected: every text of the page and of the line is
   wrapped in `⟦ ⟧`, the two night-sky switches and their explanations included. Switch **Show
   constellations & deep-sky objects** on in a dark view: every constellation name and every common
   name of a deep-sky object on the wallpaper is wrapped in `⟦ ⟧`, while designations such as M57 or
   IC 2391 stay plain.
3. Remove the copy in `~/.local/share/locale` and repeat step 2: expected the same, because
   plasmashell registers the package's `contents/locale/` (if the page opened before the wallpaper was
   loaded shows English texts, note it).
4. Lock screen and System Settings with only the package copy, then with the user copy: start
   `LANGUAGE=de systemsettings kcm_screenlocker` and lock the session after
   `systemctl --user set-environment LANGUAGE=de`, with `SkyLabels` true for the lock screen
   ([measurement.md](measurement.md#configure-the-lock-screen)) and the lock screen's place dark.
   Expected: with the user copy both show `⟦ ⟧` texts, the constellation and object names on the
   locked screen included and designations plain; record whether they do with only the package copy.
5. Clean up: `rm -r package/contents/locale ~/.local/share/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo`,
   `systemctl --user unset-environment LANGUAGE`, `tools/dev-install.sh`.

## 6. Number and date formats follow Region & Language

1. In **System Settings → Region & Language**, set Numbers and Time to a locale with a decimal comma
   and a different date order (for example Deutsch (Deutschland)), apply and log out and in.
2. Expected: the info line shows the date in that order and the Sun's coordinates with a decimal comma;
   the page's coordinates use a decimal comma and the latitude field accepts `50,5`.

## 7. Live clouds blocked on the lock screen

1. Desktop and lock screen with `Clouds` set to `live` and the info line on.
2. Expected: the desktop's line contains "Live clouds" once a live map has loaded (before the space station's next
   visible pass, if one is shown); the lock screen's line never does, and the lock screen shows the built-in clouds.

## 8. Maximum quality

1. Switch **60 frames per second during motion** on, select Horizon and Orbit, frame counter on.
2. Expected: `updates_pm` below 3600 (60 per second) while orbiting on a 3840×2160 screen, below 1800
   with the setting off ([settings.md](settings.md#maximum-quality)). Fewer than these caps is no fault: every update
   adds its own duration to the wait for the next one ([pacing.md](pacing.md#scheduling)), which takes a larger share
   with the setting on; the figures of the headless tests are in [pacing.md](pacing.md#the-tests)
   (`tst_maxquality.qml`, and "Caps" of `tst_pacing.qml`). Record the values. A camera flight after a view
   change runs at the display's smoothness up to 60 updates per second also on a display faster than 60 Hz; with Stay
   above your place and **Show the ISS** switched off, `updates_pm` is the same with the setting on and off.

## 9. The Milky Way map

The Milky Way map is a BC1-compressed KTX texture ([renderer.md](renderer.md#milky-way)); the headless
tests load it under llvmpipe only.

1. The map loads on an AMD and on an Nvidia GPU, under the OpenGL and, where Plasma's desktop draws with it, the Vulkan RHI:
   1. Show a view in deep night with the night sky on: a real night at the place, or `PlaceChosen`
      true with `PlaceLatitude` and `PlaceLongitude` set to a place in deep night
      ([camera.md](camera.md#configuration-entries)).
   2. Repeat under the Vulkan RHI ([the Vulkan switch](#the-vulkan-switch)).
   3. Expected, on each GPU and RHI: the band of the Milky Way visible behind the stars, and no
      `MilkyWay: the Milky Way map failed to load` line in `journalctl --user`.

   Seen, GTX 1080, OpenGL ES: the Milky Way shows, with everything else switched on too
   ([measurement.md](measurement.md#detail-scenarios), 15k).

   Seen, RX Vega 64, OpenGL, and RX Vega 64, Vulkan: the Milky Way shows with everything else switched on.
2. GPU memory after the map has loaded:
   1. Measure the GPU memory rows of `tools/measure.sh` ([measurement.md](measurement.md#the-table))
      with a view in deep night and the night sky on, once the band shows, and the same view with
      `NightSky` false.
   2. Expected: the difference is about 4.0 MiB plus the star table and star meshes (1.36 MiB) per
      screen; a difference near 32 MiB per screen for the map means the driver decompressed BC1 to
      RGBA8. A window buffer of about the same size can come or go between two runs:
      read [GPU memory on Nvidia](measurement.md#gpu-memory-on-nvidia) or [on AMD](measurement.md#gpu-memory-on-amd) first.

   Seen, RX Vega 64, OpenGL: the map's buffer has 4.06 MiB, so BC1 stays compressed. The row's difference between the two runs is open.

### The Vulkan switch

Plasma's desktop draws with OpenGL or OpenGL ES unless plasmashell runs with another graphics API of Qt. These two lines start it with Vulkan, and the
next two undo it:

```sh
systemctl --user set-environment QSG_RHI_BACKEND=vulkan
systemctl --user restart plasma-plasmashell
```

```sh
systemctl --user unset-environment QSG_RHI_BACKEND
systemctl --user restart plasma-plasmashell
```

**Try a plain colour first** ([measurement.md](measurement.md#configure-the-desktop)). On the GTX 1080 with driver 580.196.07 the switch works, plasmashell runs on Vulkan and
the panel draws, but the desktop stays black, with Earth Live and with Plasma's own plain colour alike, and Qt logs that a window "is
determined to have broken vsync throttling". On such a machine nothing can be checked under Vulkan in Plasma's desktop: leave the Vulkan half of an
item open.

On the RX Vega 64 with Mesa 26.3.2 plasmashell runs on RADV and the desktop draws the wallpaper, so the Vulkan half of an item can be done there. Whole Earth, Close-up by day and by night,
Horizon by night, the Río de la Plata, the Congo and the Paraná without and with the detail tiles, and the view with everything switched on look as under OpenGL.

What was seen under Vulkan on the GTX 1080 is the package's `EarthView` in a window of its own, with the same pictures as under OpenGL ES 3.2 at the same instant. The
largest difference of a colour value, of 255:

| View | Largest difference |
|---|---|
| Close-up by day, Close-up by night, the Río de la Plata, each without and with the detail tiles; Horizon with the night sky; the bundled clouds; Mars; Saturn | 1 to 6 |
| Above the ISS, at edge pixels | 6 |
| The Sun | 10, in the mean 0.19 |
| ISS Chase, at edge pixels | 19 |
| Earth & Moon | 84 at the Earth's edge and 183 at the Moon's, one row of pixels; it looks the same |

The same on the RX Vega 64, desktop OpenGL against Vulkan:

| View | Largest difference |
|---|---|
| The Earth's views, Mars, the Sun | 1 to 2 |
| Saturn | 5 |
| Earth & Moon | 36 |
| The station's model, at edge pixels | 61 and 94, in the mean below 0.004 |

And the RX Vega 64 under desktop OpenGL against the GTX 1080 under OpenGL ES: in the mean 0.003 to 0.37 of 255, for the Sun 0.62. The largest single pixels are 7 in Close-up by day, 21 to 38 in
the views by night and at the edges of the Sun's reflection, 61 and 94 at the station's edges, and 183 at the Moon's edge in Earth & Moon.

The repository has no tool for these comparisons.

## 10. Star image

The star image is a pixel-integrated Gaussian with a sigma of 0.7 logical pixels for the faintest
stars, scaled with the screen's device pixel ratio ([renderer.md](renderer.md#night-sky)); the
headless tests run at a ratio of 1 and stand in for 2.

1. Show a view in deep night with the night sky on (Whole Earth, then Horizon), on the landscape and
   the portrait 4K screen, at 100 % and at 200 % scale (**System Settings → Display & Monitor →
   Scale**).
2. Expected, on each screen and scale: the stars are round and sharp; brighter stars are larger and
   coloured; over several minutes they glide as the sky turns, without flicker, twinkling or stepping
   from pixel to pixel; at 200 % each star covers about twice the width in device pixels that it
   covers at 100 %, while the globe keeps its size on the screen.
3. Record whether the faintest stars look right at sigma 0.7, or should be sharper or softer
   ([decisions.md](decisions.md#night-sky): the final value is set after viewing on the 4K screens).

## 11. Constellation labels

1. Switch **Show constellations & deep-sky objects** on, in Horizon and in Whole Earth, on both 4K
   screens at 100 % and at 200 % scale, once in deep night and once with the view's place by day.
2. Expected: the constellation names (in capitals) and the object names are legible at both scales,
   with a font size of 10 logical pixels at both scales, so 20 device pixels at 200 %
   ([renderer.md](renderer.md#constellations-and-deep-sky-objects)); no two names overlap; a name
   or symbol the Earth's edge would cut is left out, so nothing is drawn over the Earth's disc; the
   figures' lines are thin and even; over the day side the names, symbols and lines are fainter than in
   deep night.

## 12. Solar eclipse

The wallpaper always shows the present, so the shadow and its notice can be seen in Plasma only
while a real solar eclipse is in progress; [measurement.md](measurement.md#solar-eclipse-scenarios)
lists the next ones with their times and prints where the shadow is.

Before a real eclipse:

1. Run `nix develop --command tools/render-test.sh` and view the grabs of
   `build/render/eclipse-4k/` at 100 % on both 4K screens: `wholeEarth-landscape.png`,
   `closeUp-landscape.png` on the landscape screen, `wholeEarth-portrait.png`,
   `closeUp-portrait.png` on the portrait screen (the total eclipse of 2024-04-08 at its greatest
   eclipse, the shipped maps, rendered with Mesa llvmpipe).
2. Expected: a soft half-shadow over a wide area of the Americas and the Pacific, darkest in a core
   around the umbra over Mexico; record whether the core's look, with upstream's exponent 0.6
   (`ECLIPSE_SURFACE_EXPONENT` in `shaders/earth.frag`, [renderer.md](renderer.md#solar-eclipse)),
   is kept, or whether the linear fraction (a sharper, smaller dark spot) is wanted instead.

During a real eclipse, on both 4K screens:

1. Set the desktop with the desktop script of measurement.md: `Motion` `fixed`, the place at the
   printed shadow axis, the clouds live, the info line on.
2. Expected: the shadow's core over the printed point, with the look recorded above; the half-shadow
   fades out smoothly on the ground and darkens the clouds as well (on the clouds without the core's
   exponent); the shadow moves smoothly, without visible jumps; away from the shadow the globe looks
   as on any other day.
3. With the info line on, the line ends with "Solar eclipse in progress" on the desktop and on the
   lock screen (section 4's set-up), also with the place on the far side of the Earth from the
   shadow; with a catalog installed (section 5) the notice is translated in both hosts. It disappears
   on the minute after the eclipse has ended.

## 13. The Moon and the planets

The Moon is a lit disc and the planets are points with the star image of their brightness
([renderer.md](renderer.md#the-moon-and-the-planets)); the headless tests render them with Mesa
llvmpipe at a device pixel ratio of 1. Find a moment when the Moon is in a view by day and one when it
is in a view at night with the commands of [measurement.md](measurement.md#night-sky-scenarios).

1. **The Moon, by day and by night,** on the landscape and the portrait 4K screen at 100 %: its look
   (the maria, the grey surface, the dark side faintly blue-grey, no earthshine), its phase (the lit
   part as on the real sky that day), the orientation of its lit side against the real sky (towards
   the Sun's place), and, when the camera's view puts it at the Earth's edge, the Earth's limb hiding
   it with a smooth edge and without any pixel of the Moon over the globe. The grabs
   `build/screenshots/sky-bodies-*-3840x2160.png` and `…-2160x3840.png` (the Moon at the limb, by day,
   over Prague and over Sydney, rendered with llvmpipe) show what to expect.
2. **The points of Venus and Jupiter** at 100 % and at 200 % scale: round, warm white, as bright as
   the brightest stars or brighter, about twice as wide in device pixels at 200 %; over several
   minutes they glide with the sky without flicker, twinkling or stepping; a planet setting behind the
   Earth's limb fades like a star.
3. **The day rate:** with the frame counter on and the Moon in frame by day (scenario 8h of
   [measurement.md](measurement.md#night-sky-scenarios)), the logged frames per minute match the expected figure while
   the Moon is in frame and fall back to 2.92 once it has left (the scenario's script switches the space station off);
   while paused the log shows no frames. Record whether the Moon moves smoothly between redraws.
4. **The names,** with **Show constellations & deep-sky objects** on: "Moon" and the planets' names in
   the object texts' warm colour, mixed case, right of the body (the Moon's clear of its disc), no
   name for a body hidden by the Earth, and no other text over them.

## 14. Earth & Moon view

The view shows the Earth and the Moon side by side from far out ([camera.md](camera.md#the-earth--moon-view),
[renderer.md](renderer.md#the-earth--moon-views-moon)); the headless tests render it with Mesa
llvmpipe at a device pixel ratio of 1. Its 4K grabs `build/screenshots/earth-moon-<case>-landscape-4k.png`
and `…-portrait-4k.png` (`gibbous`, `lunar-eclipse`, `crescent`) and
`build/screenshots/sky-moon-lunar-eclipse-landscape-4k.png` (the night sky's Moon during the totality
of 2025-03-14) show what to expect.

1. **The cut,** on both 4K screens with the frame counter on and **Show the ISS** switched off: select **Earth &
   Moon** in the settings page and apply, then Whole Earth again. Expected: the picture changes at once, with no
   camera flight in either direction (watch the picture: the frame counter never counts a flight); the Moon appears a
   moment after the Earth, once its map has loaded; the first journal line after each change, when the view has been
   shown for a minute, has at most two frames more than the view's rate (scenario 10d of [measurement.md](measurement.md#earth--moon-scenarios)).
2. **Landscape and portrait:** on the landscape screen the Earth and the Moon side by side, on the
   portrait screen fitted to the width; both bodies wholly in frame with a margin, north up on both
   (the Earth's north pole towards the top of the screen, no rolled picture).
3. **The Moon's look:** its phase as on the real sky that day (seen from far out, opposite the Moon),
   the maria in their places, the dark side faintly blue-grey; its size against the Earth (about a
   quarter of the Earth's diameter); the stars, the planets and the constellation lines never showing
   through the Moon's disc.
4. **The rate:** with the frame counter on and the space station off as in step 1 (scenarios 10a and 10b), the
   logged frames per minute match the printed figures; while paused the log shows no frames.
5. **The settings page in both hosts** (sections 1 and 2): the radio button reads "Earth & Moon" with
   its ampersand (no underlined letter, no doubled "&&"); with it selected the fine-tuning sliders and
   **Reset to View** are greyed out with the note "The Earth & Moon view places its own camera;
   fine-tuning does not apply to it.", and the Place and Motion sections show their notes; selecting
   another view brings the sliders back and hides the notes.
6. **GPU memory per screen** with the Moon map (scenario 10c): about 2.86 MB more than Whole Earth
   (the Moon map and the ring sampler's dummy texture), at most 83.6 MB per screen with the clouds,
   the Milky Way map and the constellations, also after a switch from a view whose night-sky Moon
   was drawn, within the 125 MB budget.
7. **The lunar eclipse:** view the grabs `earth-moon-lunar-eclipse-*-4k.png` and
   `sky-moon-lunar-eclipse-landscape-4k.png` at 100 %: the Moon dark and reddish in the umbra
   (upstream's shading and glow); record whether the depth and the colour are kept. During a real
   lunar eclipse (the next, with the minutes at which `shadow.mjs` `lunarEclipseInProgress` holds:
   2026-03-03, total, 09:50 to 13:17 UTC; 2026-08-28, partial, 02:34 to 05:52 UTC), with the info line on, the line
   ends with "Lunar eclipse in progress" from the umbra's first to its last contact on the desktop and
   on the lock screen, in every view, translated in both hosts with a catalog installed (section 5);
   in the Earth & Moon view and wherever the Moon shows in the night sky it darkens and reddens.

## 15. Other bodies

`Body` shows the Moon or a planet instead of the Earth ([renderer.md](renderer.md#other-bodies),
[camera.md](camera.md#views-for-another-body)). Select it in the settings page's Body section
([16](#16-other-bodies-on-the-settings-page-and-the-wallpaper)) or with the desktop script of
[measurement.md](measurement.md#configure-the-desktop) (`d.writeConfig("Body", "saturn");`), with the
frame counter on. The headless references
`tests/render/reference/body-<case>-<orientation>.png` (320×180 and 180×320) show what to expect.

1. **Each body's look,** on both 4K screens (landscape and portrait), in Whole Earth with `Motion`
   `sun`: `moon`, `mercury`, `venus`, `mars`, `jupiter`, `saturn`, `uranus`, `neptune`. Expected: the
   map's features sharp and in their places, the terminator soft, the night side black (the Moon's a
   faint blue-grey), the haze at the lit limb and a thin glow just outside it for Venus, Mars and the
   giant planets, none for the Moon and Mercury; the stars and the Milky Way around the body, never
   through its disc.
2. **Saturn's rings and both shadows** as the present shows them (the wallpaper shows the present: in
   2026 and 2027 the Sun stands a few degrees from the ring plane, so the rings are lit thinly; they
   open towards 2032): the camera stands at 25° S, so the rings show tilted; lit on the Sun's side and
   dim seen from the other side; the planet's shadow cut out of the rings behind it; the rings' shadow
   as a band on the planet where the Sun is high enough above the rings; the rings passing in front of
   the planet over it and behind it hidden; the gaps showing the stars. Compare the look with the
   references `body-saturn-rings-open-*.png` (2032) and `body-saturn-ring-plane-crossing-*.png`
   (2025).
3. **Saturn in Close-up** (scenario 11c of [measurement.md](measurement.md#other-body-scenarios)):
   smooth, no stutter at the frame rate the counter logs (19.66 fpm expected in `fixed`); record the
   GPU busy and power figures against the Earth's Close-up.
4. **One dark frame on a switch:** switch `Body` `earth` → `saturn` → `earth` during a run (scenario
   11b): the picture goes black for about one frame, then the new body appears (once its map has
   loaded) with no camera flight; the GPU memory never shows both sets at once.
5. **No cloud request with another body:** with `Clouds` `live` and a body shown across a live-cloud
   window's check (the windows are three hours long, [clouds.md](clouds.md)), `ss -tnp | grep
   plasmashell` shows no connection to the cloud server; back on the Earth the live clouds return.
6. **Both orientations:** every check above on the landscape and the portrait screen: the body
   centred as the Earth is, Saturn's rings wholly in frame in Whole Earth on both.

## 16. Other bodies on the settings page and the wallpaper

The Body section and the sections per body are tested headless in both hosts' protocols
(`tests/settings/tst_settingspage.qml`); the screenshots `build/screenshots/settings-body.png` and
`settings-{place,motion,clouds,display}-jupiter.png` (`tools/settings-test.sh`) show what to expect.
Check in both hosts, the desktop's "Desktop and Wallpaper" and System Settings → Screen Locking →
Configure Appearance…:

1. **The Body section** heads the page with the ten bodies (Sun, Mercury, Venus, Earth, Moon, Mars,
   Jupiter, Saturn, Uranus, Neptune), Earth selected by default; the radios wrap at the dialog's
   minimum width. **Tab** reaches each radio and **Space** selects it, as with the view buttons.
2. **Each body's sections:** for every body other than the Earth, the Place section shows the body's
   named places as buttons (Mars: Valles Marineris, Olympus Mons, Jezero Crater, Gale Crater, North
   Pole) and the coordinate fields, and no city search, quick places or **Use the Default Place**
   (nor their labels); View reads **Whole Globe** and offers no Earth & Moon; Motion offers **As seen
   from the Earth** with its help text; Clouds' radios are disabled with "Clouds are shown on the
   Earth only."; **Bands: Let the cloud bands flow** shows for Jupiter and Saturn only. Back on the
   Earth everything is as before.
3. **Apply versus immediate writes:** on the desktop a body, a place or the band switch changes only
   with **Apply**/**OK** (the dialog marks unsaved changes); on the lock screen each change is written
   at once. In both, selecting a body changes nothing but the body.
4. **Defaults** (lock screen): the Earth selected again, the band switch off, and the body places
   forgotten (each body back at its first place).
5. **The last place per body:** choose Olympus Mons on Mars, select the Earth (your place is still
   there), select Mars again: Olympus Mons; Saturn shows Ring View, its first place.
6. **The info line** with a planet and with the Moon: the body's name, the date and time, "Sun
   overhead at …" for the body and "… AU from the Earth" (the Moon: "… km from the Earth"); during a
   lunar eclipse the Moon's line ends with "Lunar eclipse in progress". The headless line for Jupiter
   at 2026-01-15 12:00 UTC is `Jupiter  ·  15 01 2026 12:00  ·  Sun overhead at 1.4° N, 20.9° W  ·  4.23 AU from the Earth`.
7. **As seen from the Earth:** the Moon in this motion shows its phase as it is in the sky tonight
   (compare with a phase calendar), its near side facing you; the place buttons do not move the camera
   in this motion. The reference `tests/render/reference/body-moon-fromearth-*.png` is the first
   quarter of 2026-01-26. Venus in this motion near inferior conjunction (for example 2026-10-24) shows a dark
   disc whose night side is faintly visible, with a thin lit edge towards the Sun, and the info line ends
   with "almost exactly between the Earth and the Sun – we see its night side (… % lit)"; compare with
   `tests/render/reference/body-venus-inferior-conjunction-*.png` (2026-10-24 14:00 UTC).
8. **The band animation on Jupiter,** on both 4K screens, in Whole Globe and Close-up (scenarios 11d
   and 11e of [measurement.md](measurement.md#other-body-scenarios)): the bands drift slowly against
   each other and the Great Red Spot turns, smoothly, without a visible jump when the flow's 24 s cycle
   wraps; the frame counter logs about 61 fpm in Whole Globe and 365 fpm in Close-up. Switched off,
   the bands stand still and the counter falls to about 7 and 42 fpm. Compare the look with the
   references `body-jupiter-bands-a-*.png` and `body-jupiter-bands-b-*.png`.

## 17. The Sun

`Body` `sun` shows the Sun instead of the Earth ([renderer.md](renderer.md#the-sun),
[camera.md](camera.md#views-for-the-sun)). Select it in the settings page's Body section or with the
desktop script of [measurement.md](measurement.md#configure-the-desktop)
(`d.writeConfig("Body", "sun");`), with the frame counter on. The headless references
`tests/render/reference/sun-{whole-earth,close-up}-{landscape,portrait}.png` (320×180 and 180×320)
and the screenshots `build/screenshots/settings-{place,motion,display}-sun.png`
(`tools/settings-test.sh`) show what to expect.

1. **The look** on both 4K screens (landscape and portrait), in Whole Earth and Close-up: a
   yellow-white disc deepening to orange at its edge, a fine seething pattern over it, a soft orange
   glow around it with faint rays, fading to black within about two radii; only a few bright stars
   around it, no Milky Way, never a star on the disc.
2. **The granulation moves smoothly** on AMD and on NVIDIA: at the frame counter's rate (about 13 fpm
   in Whole Earth, 80 in Close-up, scenarios 12a and 12b of
   [measurement.md](measurement.md#sun-scenarios)) the pattern shifts slightly from frame to frame,
   with no stripes, blocks, a frozen pattern or noise that changes at random between frames (the
   hash's `sin` needs full precision, [renderer.md](renderer.md#shader-variants)).
3. **The corona's seam:** to the left of the disc, where the rays' angle wraps (upstream's `atan`),
   look for a visible line in the rays; record whether one shows (none is visible in the headless
   references at 320×180).
4. **The phase wrap:** the pattern's phase wraps every 100 000 s of the clock (27.8 hours), at the
   moment the clock's seconds since 1970 pass a multiple of 100 000 (for example 2027-01-01 10:40:00
   UTC, then 2027-01-02 14:26:40 UTC); watch the Sun across that moment: the pattern changes once,
   which should pass unnoticed.
5. **The settings page in both hosts:** the Sun first in the Body section; with the Sun selected the
   Place section shows only "The Sun looks the same from every side, so it has no places.", Motion
   only **Stay above the place** and **Orbit** with the Sun's help texts, Clouds disabled with "Clouds
   are shown on the Earth only.", Display without the band switch and with the info line's help naming
   the Sun's items; a stored "Follow the Sun" shows **Stay above the place** selected and is kept.
6. **The lock screen with the Sun** (scenario 12c): the procedural Sun appears, and the info line
   (when on) reads `Sun  ·  <date and time>  ·  0.98 … 1.02 AU from the Earth`.
7. **No live-cloud traffic with the Sun:** with `Clouds` `live`, `SunLiveImage` false and the Sun
   shown across a live-cloud window's check, `ss -tnp | grep plasmashell` shows no connection at all;
   back on the Earth the live clouds return. With the live image on, the only connections are those
   of [18](#18-the-suns-live-image).
8. **The switch:** `earth` → `sun` → `earth` during a run: one dark frame at each switch, no camera
   flight, and the GPU memory falls to the night sky's share with the Sun (no map held).

## 18. The Sun's live image

With `Body` `sun` and `SunLiveImage` on (its default), the wallpaper shows NASA's latest SDO picture of
the disc ([sun-image.md](sun-image.md)). The headless references
`tests/render/reference/sun-image-whole-earth-{landscape,portrait}.png` (an SDO-like test picture, red
above and green below the centre) and the screenshot `build/screenshots/settings-display-sun.png`
(`tools/settings-test.sh`) show what to expect. Scenario 12d of
[measurement.md](measurement.md#sun-scenarios) records the traffic and the frame counter.

1. **The picture appears:** within seconds of selecting the Sun, the drawn disc gives way to NASA's
   picture (sunspots, an even orange-white disc darkening to its edge), with the drawn glow around it;
   north up, not mirrored (compare the sunspots with the picture at
   `https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg` in a browser), and no caption
   or text anywhere on the disc, on both 4K screens and in both orientations.
2. **One conditional GET per interval with the Sun shown:** `sudo tcpdump -n -i any host
   sdo.gsfc.nasa.gov` shows one connection at the switch to the Sun and then one per check interval
   (every 30 minutes by default) at the process's fixed offset; after an interval in which SDO
   published nothing, the connection carries no picture (a 304 of a few kilobytes). With two screens,
   record whether both screens' wallpapers share one connection per interval (one QML engine) or make
   one each.
3. **None with another body:** with the Earth or another body shown, tcpdump shows no connection to
   `sdo.gsfc.nasa.gov` across a full interval, and switching the live image off with the Sun shown
   returns the drawn Sun at once and stops the connections.
4. **None from the lock screen:** with the lock screen set to the Sun (its own configuration, the live
   image on), lock the session across a check interval: the lock screen shows the drawn Sun, no error
   text appears, and tcpdump shows no connection from it.
5. **The info line:** with the info line on, it reads `Sun (live image: NASA SDO)  ·  <date and
   time>  ·  <distance>` while the picture is shown, and `Sun  ·  …` with the live image off or before
   the picture has loaded.
6. **The settings page in both hosts:** with the Sun selected, Display shows **Live image:** with
   "Show NASA's latest picture of the Sun" (on) and **Check for a new picture:** (every 30 minutes,
   every hour, every 3 hours), disabled while the switch is off; neither shows for another body; the
   About section shows "Sun: Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams."; the lock
   screen's Defaults restores the switch on and every 30 minutes.
7. **The Sun stands still:** with the picture shown and the camera still, the frame counter shows
   about one frame per maximum interval, plus one when a new picture arrives.
8. **The GPU memory:** the `… GPU memory` rows hold about 8.4 MB per screen more than the drawn Sun
   while the picture is shown, and fall back when another body is selected.

## 19. City lights at small globe sizes

The levels of the night map's pyramid average linear light, as the mip levels of upstream's sRGB
texture do ([renderer.md](renderer.md#colour)); the headless tests `test_sparseLights` and
`test_lightsDoNotAlias` check this under llvmpipe only. Upstream's `detail=high` shows its 8K night map, the counterpart
of Earth Live's. Compare Earth Live with upstream side by side:

1. Fetch upstream at the pinned commit with its textures into the git-ignored scratch directory and
   serve its web page locally:

   ```sh
   git init -q .scratch/earth-now-full
   git -C .scratch/earth-now-full fetch --depth 1 https://github.com/Hensobo/earth-now.git 3688d667ab5c31df7db08966ccb49c839b381006
   git -C .scratch/earth-now-full checkout -q FETCH_HEAD
   python3 -m http.server -d .scratch/earth-now-full/web --bind 127.0.0.1 8765
   ```

2. Pick a place in deep night over a lit region (India or the eastern United States, depending on
   the hour) and set Earth Live to View **Far Out**, Motion **Stay above your place**, Clouds **Off**,
   **Show the ISS** switched off (upstream's page runs without it too),
   with `PlaceChosen` true and `PlaceLatitude`, `PlaceLongitude` set to that place
   ([camera.md](camera.md#configuration-entries)).
3. Open
   `http://127.0.0.1:8765/index.html?motion=fixed&lat=<lat>&lon=<lon>&zoom=0.3&pitch=0&tilt=18&fov=30&clouds=off&fx=0&iss=0&issPath=0&detail=high&dpr=<screen scale>`
   full screen on the 3840×2160 screen, next to the wallpaper, then on the 2160×3840 screen.
4. Repeat with View **Whole Earth** (`zoom=0.62`) and View **Horizon**
   (`zoom=4.2&pitch=66&tilt=0&fov=50`).
5. Repeat on an AMD and on an Nvidia GPU, under the OpenGL and the Vulkan RHI ([the Vulkan switch](#the-vulkan-switch),
   if the desktop draws with it).
6. Expected, on each screen, GPU and RHI: the sparse small lights (towns, highways) at Far Out and
   towards the Horizon view's horizon show in Earth Live with the density and brightness of
   upstream's; the close lights look the same in both. Record the outcome (and screenshots, if taken)
   next to this item.

## 20. Auroras: no added redraws

The auroras stand still between two forecasts: one redraw per committed forecast, one per removal of
a stale forecast, nothing else ([pacing.md](pacing.md#auroras)). `tests/pacing/tst_aurora.qml`
measures that every view's rate with a strong grid committed equals the rate without the auroras,
one update per committed file and per stale-forecast removal, and no frame while paused;
`tests/clouds/tst_aurora.qml` measures a 304 without a frame and exactly one update and one frame per
new file. Both run headless against a loopback stand-in for NOAA. Left to real hardware: the same in
plasmashell with NOAA's forecast. Scenarios 13a to 13d of
[measurement.md](measurement.md#aurora-scenarios) give the set-up, the frame counter and the traffic
log.

1. **The rate:** run 13a and 13b, then 13c and 13d. Observe the `frames per minute` and `frames
   counted` rows and the per-minute lines (`journalctl --user -o cat | grep earthlive-pacing`).
   Expected: `frames per minute` 2.92 / 2.92 in Whole Earth and 55.95 / 55.95 in Horizon, with the
   auroras on and off alike; `frames counted` with the auroras on exceeds the run without them by the
   number of new forecasts the traffic log shows during the run, and by nothing else. In the
   per-minute lines the minute of a new forecast has one frame more; at a rate that is not a whole
   number the minutes differ by one frame anyway, so the count is the result to record.
2. **A 304 adds nothing:** in a window whose burst carries no forecast (a 304, 641 bytes of response
   headers and no body, [aurora-data.md](aurora-data.md#the-file)), the frame counter's minute shows
   no extra frame. NOAA publishes about every 4 to 4.5 minutes, so a 304 is rare; record whether one
   was seen.
3. **Optional, the stale forecast:** after a new forecast, disconnect the network and leave it off.
   Expected: the auroras disappear at the forecast's Forecast Time + 30 min (about 1 h 39 min after
   its fetch in the design's measurement, [aurora-data.md](aurora-data.md#staleness)), with exactly one
   extra frame in that minute and none after it; the failed checks meanwhile add no frame.
4. **Paused:** whenever a line shows `paused=true`, its `fpm` is `0.0` with the auroras on as without
   them ([pacing.md](pacing.md#signals) lists when the desktop pauses); record whether a pause was
   seen.

## 21. Auroras: GPU memory and Qt Quick's texture atlas

[renderer.md](renderer.md#textures) counts the grid picture: 4096×19 RGBA8, 311296 bytes (0.30 MiB)
per screen, 622592 bytes (0.59 MiB) from the frame that shows a new forecast to the view's next
redraw; without a grid the aurora sampler holds the Earth's 128×128 placeholder texture. It also
records, from apitrace traces under llvmpipe, that no picture of the wallpaper enters Qt Quick's
texture atlas, one 4096×4096 RGBA8 texture, 67108864 bytes (64.00 MiB), per 3840×2160 or 2160×3840
window. Plasma's own items in the same window can allocate it: on the desktop a desktop icon or a
widget's background, on the lock screen the login form's user picture and buttons. Once allocated it
stays until plasmashell restarts, with the wallpaper's auroras, night sky and Sun on or off alike.
Left to real hardware: that no step of about 64 MiB per screen follows a switch of the wallpaper's
settings. On an AMD GPU (the `… GPU memory MiB (AMD)` row, DRM fdinfo) and on an Nvidia GPU (the
`… GPU memory (NVIDIA)` row, `nvidia-smi`), under the OpenGL RHI and under the Vulkan RHI
([the Vulkan switch](#the-vulkan-switch), if the desktop draws with it). `nvidia-smi` shows whole MiB and the driver's own blocks, so
on Nvidia differences below 2 MiB cannot be read there
([GPU memory on Nvidia](measurement.md#gpu-memory-on-nvidia)). On AMD the row moves by itself, and the list of the buffers decides
([GPU memory on AMD](measurement.md#gpu-memory-on-amd)):

1. Run scenario 13e of [measurement.md](measurement.md#aurora-scenarios): 13b and 13a with the night
   sky off, then `aurora-memory-sky-off` and `aurora-memory-sky` with it on, each after a restart of
   plasmashell. The process's row holds both screens, so every figure below appears twice.
2. **The grid:** 13a against 13b, and `aurora-memory-sky` against `aurora-memory-sky-off`: expected
   0.30 MiB per screen more with the auroras on, and 0.59 MiB only when a new forecast was committed and
   the view has not redrawn since (in Whole Earth at most 20.5 s). A difference that stays at 0.59 MiB
   over later redraws means that the driver keeps the freed texture's memory: record it.
3. **The night sky:** `aurora-memory-sky-off` against 13b (both with the auroras off). Expected: the
   night sky's own difference of section 9 (1.36 MiB per screen, 4.0 MiB more once the Milky Way map has
   loaded, and the Moon's 2.86 MB while it has been in frame), without 64.00 MiB on top.
4. **The Sun's picture:** scenario 12d against 12a of measurement.md, each after a restart of
   plasmashell. Expected: 8.0 MiB per screen more with NASA's picture shown. About 68 MiB more means that
   the picture entered the atlas, because NASA's file is progressive or has restart markers
   ([sun-image.md](sun-image.md#the-texture)): record what `file` says of the picture saved from the
   browser.
5. Whether Plasma has allocated the atlas shows in no difference of these pairs, because its items are
   there in both runs. To see it, compare 13b on a desktop with icons or widgets against the same run
   with neither, each after a restart of plasmashell: about 64 MiB per screen more with them is Plasma's
   own atlas. No decision is asked here: record the outcome next to this item.

## 22. Auroras: two screens, one engine, one request

All views of one QML engine share one agent, one check per window and one forecast
([aurora-data.md](aurora-data.md#sharing-between-views)): `tests/clouds/tst_aurora.qml` measures two
views sharing one GET against the loopback stand-in, and `tests/node/aurora.test.mjs` simulates two
views making the same 48 GETs a day as one. Left to real hardware: whether plasmashell gives both
screens' desktops one QML engine; section 18 step 2 asks the same for the Sun's live image.

1. Both screens on Earth Live with the auroras on (the set-up of scenario 13a of
   [measurement.md](measurement.md#aurora-scenarios)), the traffic log (tcpdump and the `ss` loop)
   running across at least two windows (more than an hour).
2. Expected with one engine: one burst per 30-minute window in total, both screens' frame counters
   showing the new forecast's extra frame in the same minute; 48 requests a day
   ([aurora-data.md](aurora-data.md#requests-and-bytes-per-day)), not twice that.
3. Two bursts per window, at two different minutes of the window (one offset per engine), mean one
   engine per screen and twice the requests a day. Record which.

## 23. Auroras on the lock screen

The lock screen's greeter refuses non-local requests, and a `WorkerScript`'s `XMLHttpRequest` uses
the network access manager factory of the engine that created it, so the refusal reaches the aurora
worker's request too: every GET ends with status 0 and backs off silently, and no grid is shown
([aurora-data.md](aurora-data.md#the-lock-screen-and-no-network), from the Qt sources).
`tests/clouds/tst_aurora.qml` measures that a refused connection commits nothing. Left to real
hardware: that in `kscreenlocker_greet` no request leaves the machine and no auroras are drawn.

1. The desktop with `Auroras` false (the desktop script of
   [measurement.md](measurement.md#configure-the-desktop) writes it) or another body, so that any
   connection to NOAA would come from the greeter.
2. The lock screen with Earth Live, `Auroras` true, the frame counter, the night sky off and a place
   in deep night (the `kwriteconfig6` loop of [measurement.md](measurement.md#aurora-scenarios)).
3. Start tcpdump as in [measurement.md](measurement.md#aurora-scenarios) and
   `while sleep 1; do date +%T; ss -tnp | grep kscreenlocker; done`, then lock the session across a
   window boundary plus the offset, at least 35 minutes as in scenario 12d:
   `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-aurora 2100 > locked-aurora.md`.
4. Expected: no burst in the tcpdump log; no connection of the greeter in the `ss` loop; on the lock
   screen no auroras, also over the place in deep night, and no error text; the greeter's `updates_pm`
   2.92 / 2.92 on average (Whole Earth, `fixed`, the night sky off) with no extra update in any minute. Its `fpm` is higher
   ([measurement.md](measurement.md#check-the-frame-counter)).

## 24. Auroras: the check against NOAA's real server

The fetch policy ([aurora-data.md](aurora-data.md#fetch-policy)) is measured headless against a
loopback stand-in with NOAA's headers: the conditional headers, gzip, a 304 without a frame, the
backoff, no request with another body, with the auroras off or while paused, and the release and
return (`tests/clouds/tst_aurora.qml`, `tests/clouds/tst_aurorawallpaper.qml`), and over simulated
days (`tests/node/aurora.test.mjs`). Left to real hardware: the same against NOAA's server and its
content delivery network, through plasmashell's network stack. Every step uses the traffic log of
[measurement.md](measurement.md#aurora-scenarios) (tcpdump and the `ss` loop) and the set-up of
scenario 13a; no step sends a request to NOAA by any other means.

1. **First show and the windows:** write the set-up with `Auroras` true while the traffic log runs.
   Expected: one burst at once (nothing is held: an unconditional GET), then one per 30-minute window
   aligned to UTC, at the same minute of each window (the process's offset), and nothing in between.
   Record the offset's minute.
2. **304 or a new forecast:** NOAA publishes a new file about every 4 to 4.5 minutes
   ([aurora-data.md](aurora-data.md#the-file)), so nearly every burst carries a changed forecast
   (152857 bytes of compressed body); a 304 (641 bytes of response headers, no body) appears only
   when nothing has changed since the last check. Record whether one was seen. That the request is
   conditional (`If-None-Match` with the weak `ETag`, `If-Modified-Since`) is measured by the loopback
   tests; TLS hides the headers on the wire.
3. **Another body:** set `Body` `mars` with the desktop script for more than a full window (35
   minutes). Expected: no burst. Back on the Earth: one burst at once, an unconditional GET, because
   the last view that left released the forecast
   ([aurora-data.md](aurora-data.md#release-and-return)).
4. **Auroras off:** `Auroras` false for more than a full window: no burst. Switched on again: one
   burst at once.
5. **Paused:** while every view is paused no request is sent
   ([aurora-data.md](aurora-data.md#requests-in-flight-pause-and-abort)). On the desktop
   [pacing.md](pacing.md#signals) lists `window-hidden` (when Plasma moves the desktop's window to
   another output and shows it again) and the other signals, which have not been examined on real hardware; a covered desktop, a
   locked session and screens switched off have no QML signal and are not paused, so their checks
   continue. If the frame counters of both screens show `paused=true` across a check's minute,
   expected: no burst in that window. If no pause of both screens can be produced, record "not
   observed": the pause cases of `tests/clouds/tst_aurora.qml` and
   `tests/clouds/tst_aurorawallpaper.qml` cover it.
6. **After a failure:** disconnect the network a few minutes before the process's offset and
   reconnect it about five minutes after it. Expected: no burst at the moment of reconnecting; the
   retries follow the backoff, 1, 2, 4, 8, 16, 32, 60 minutes after each failed attempt
   ([aurora-data.md](aurora-data.md#a-check)), so the first burst after reconnecting comes about 7
   minutes after the failed check (the retries after 1 and 3 minutes failed; later if an attempt
   waited for the 120-s time limit); no two bursts closer than the backoff; after that success, one
   burst per window again at the offset.

## 25. Auroras: the look on the 4K screens

`tests/render/tst_aurora.qml` asserts under llvmpipe, with synthetic grids, that the auroras are
drawn only on the night side and inside the oval's cap, light the antialiased limb, show no seam at
magnetic longitude ±180° or at geographic longitude 0°/360°, and leave every pixel unchanged with no
grid ([renderer.md](renderer.md#render-tests)). Left to real hardware: the look of NOAA's live
forecast on the real screens. On the 3840×2160 and the 2160×3840 screen, at 100 % scale, at night
with live data, in Whole Earth (scenario 13a's set-up) and in Horizon (scenario 13c's, at Tromsø) of
[measurement.md](measurement.md#aurora-scenarios):

1. **A weak forecast,** the usual case: faint green where NOAA's oval lies, on the night side only,
   nothing on the day side of the terminator. Record whether it is visible and whether it should be
   brighter or fainter.
2. **The green shell at the limb:** over the night side the thin green arc stands just outside the
   Earth's edge (the shell is at 1.010 Earth radii, [renderer.md](renderer.md#auroras)), smooth,
   without a gap or a step at the antialiased limb; in Horizon along the horizon.
3. **No seams:** no line or step where the oval crosses geographic longitude 0°/360° (the Greenwich
   meridian) or magnetic longitude 180°. The render tests see both lines cross the oval in Horizon at
   Madrid (40.42° N 3.70° W) at night, in both orientations, the magnetic one about 470 px and the
   geographic one about 270 px right of the frame centre in landscape (`tests/render/tst_aurora.qml`);
   set the place there (`PlaceLatitude` 40.42, `PlaceLongitude` -3.70, `View` `horizon`) and record
   whether the oval is lit there and whether either line shows.
4. **A strong aurora:** NOAA's forecast cannot be replaced by a local grid in an installed wallpaper:
   the grid picture (`EarthView.auroraGridImage`) and the forecast's URL (`WallpaperView.auroraUrl`)
   are test inputs that `main.qml` does not set, and no configuration entry reaches them. Judge the
   strong look from the render references instead: run `nix develop --command tools/render-test.sh`
   and view at 100 % the strong synthetic oval (upstream's `synthOvation(7)`, rendered with Mesa
   llvmpipe) in `build/render/aurora-4k/whole-earth-night-landscape.png` and
   `horizon-night-landscape.png` on the landscape screen and `whole-earth-night-portrait.png` and
   `horizon-night-portrait.png` on the portrait screen, and the references
   `tests/render/reference/aurora-whole-earth-night-{landscape,portrait}.png` (320×180 and 180×320).
   Then judge it again from live data on a night of high aurora activity.
5. Record the outcome next to each item, per screen.

## 26. ISS: the station's mesh on AMD and Nvidia

The two [ISS views](camera.md#the-iss-views) draw the station as a mesh in a layer of its own, with a depth buffer
and 4 samples a pixel ([renderer.md](renderer.md#the-space-stations-model)). `tests/render/tst_issmodel.qml` and
`tests/render/tst_issviews.qml` check its shape, place, light and edges under Mesa llvmpipe with OpenGL only; the
references `tests/render/reference/iss-model-*.png`, `iss-chase-*.png` and `iss-above-*.png` and the README's pictures
of the two views show what to expect. Left to real hardware: the layer's depth buffer and antialiasing on real
drivers.

Do this check with the network disconnected, so that nothing loaded meanwhile changes the picture. The station then flies
the stored orbit while that is at most 14 days old, else the [fallback orbit](iss.md#fallback-orbit); either serves this
check. A machine that is reached over the network has to keep it: leave it on and do the check within 2 hours of the last answer from CelesTrak, for which
no request is sent ([measurement.md](measurement.md#iss-scenarios), "Few requests", tells the time of the last answer).

1. Disconnect the network (`nmcli networking off`). Write the set-up of the [ISS scenarios](measurement.md#iss-scenarios)
   with `view = "issChase"` and `nightSky = true`, and restart plasmashell.
2. Look at the station for several minutes on the landscape and on the portrait 4K screen; repeat with
   `view = "issAbove"` (no restart).
3. Repeat both under the Vulkan RHI ([the Vulkan switch](#the-vulkan-switch), if the desktop draws with it).
4. Repeat 1 to 3 on the other vendor's GPU (AMD and Nvidia).
5. Write the set-up with `view = "wholeEarth"` and `iss = false`, undo the environment switch, restart plasmashell, and
   only then reconnect the network (`nmcli networking on`).
6. Expected, on each GPU, RHI and screen: the whole station with its eight solar wings; no torn, missing or
   flickering faces, nothing far showing through something near; smooth edges on the wings and the truss, without
   steps and without red or cyan pixels; `journalctl --user -b | grep -i earthlive` shows no shader or QML warning.

   Seen, GTX 1080, OpenGL ES: as expected in both views, landscape and portrait, with the network on and a stored orbit, for which no request was sent. Under Vulkan the same
   pictures in [a window of its own](#the-vulkan-switch).

   Seen, RX Vega 64, OpenGL: as expected in both views, landscape and portrait, with the network on and a stored orbit, for which no request was sent.

   Seen, RX Vega 64, Vulkan: both views draw on the desktop, without a shader or QML warning. In [a window of its own](#the-vulkan-switch) the pictures differ from those under OpenGL by
   more than 2 of 255 at edge pixels of the model only.

## 27. ISS: the views' frame counters

`tests/node/pacing.iss.test.mjs` computes the ISS views' rates over a day, and `tests/pacing/tst_iss.qml` measures them
headless over 10 s ([pacing.md](pacing.md#the-iss-views)). Left to real hardware: the same rates in plasmashell. Run
the scenarios 14e, 14f and 14g of [measurement.md](measurement.md#iss-scenarios) and read the journal lines
(`journalctl --user -o cat | grep earthlive-pacing`), which carry the updates (`updates_pm`) and the frames (`fpm`):

1. Expected updates and frames a minute of a steady view. The timer waits whole milliseconds and every update adds its own
   duration to the wait ([pacing.md](pacing.md#the-iss-views)), so a line shows a few per cent less than the rule's rate. The
   frames are the updates plus one for every new pose of the station's model, 21 to 23 a minute in ISS Chase and 12 or 13
   in Above the ISS:

   | View | Screen | The rule's rate | `updates_pm` | `fpm` |
   |---|---|---|---|---|
   | ISS Chase | 3840×2160 | 638 in the mean of a day, 610 to 656 | 574 to 652 | 595 to 675 |
   | ISS Chase | 2160×3840 | 1085, 1060 to 1102 | 960 to 1091 | 981 to 1114 |
   | Above the ISS | both | 427, 422 to 431 | 404 to 429 | 416 to 442 |

   Every line belongs to one view, because the counter's minute starts again with a change of view; compare from the second
   line after it, since the first can hold a few updates more, which bring the view in
   ([pacing.md](pacing.md#what-a-line-holds)). A minute in which the station enters or
   leaves the Earth's shadow has about 37 frames more, and no update more.

   Seen, GTX 1080, OpenGL ES: ISS Chase in landscape `updates_pm` 630 to 634 and `fpm` 656 to 666, at an interval of 92.1 ms.
   Above the ISS has no steady reading on this card: record `updates_pm` and `fpm` from the second line on.

   Seen, RX Vega 64, OpenGL: ISS Chase in landscape `updates_pm` 610 and `fpm` 647, at an interval of 92.2 ms. Above the ISS, with the set-up of the ISS scenarios, `iss = false` and
   `nightSky = true`: `updates_pm` 409.5 to 413 and `fpm` 425 to 435, at an interval of 140.1 ms. One more line had 412 updates and 462 frames, which fits a minute with the edge of the
   Earth's shadow.
2. `fpm` near twice `updates_pm` would mean that the model's layer is drawn anew with every update: record it.
3. Switch **60 frames per second during motion** on in ISS Chase. Expected: `updates_pm` as before.
4. Look at the picture: the ground glides without jumps, the station stands still in the frame.

## 28. ISS: the marker's steps

In the Earth's views the marker moves in steps of 4 logical pixels while it is in view
([pacing.md](pacing.md#the-iss-markers-term)); `tests/pacing/tst_issmarker.qml` measures the redraws that this costs.
Left to real hardware: the rates in plasmashell, and whether the steps disturb.

1. **The rates:** run the scenarios 14a to 14d of [measurement.md](measurement.md#iss-scenarios). Expected, on both 4K
   screens at 100 %: by day 2.92 redraws a minute without the station and while the marker is hidden, at most about
   14 while it is shown; by night 18.60 (3840×2160) and 18.71 (2160×3840), with and without the station.
2. **The steps:** in Whole Earth by day at 100 % with the station on (the set-up of 14b), watch the marker while it
   crosses the middle of the globe, where it is fastest: at up to 0.92 px/s it makes a step of 4 px about every 4 s;
   near the globe's edge the steps come much more slowly. Watch it from the usual distance and from close by. Then
   set the screen to 200 %: a step is 8 device pixels, twice as far on the panel, and comes half as often.
3. **The appearance:** the marker comes into view at the globe's edge at most an eighth of the wait between two
   redraws late, 2.6 s in Whole Earth.
4. Record, per scale, whether the steps disturb. A finer step costs more redraws by day.

## 29. ISS: GPU power of the views

The ISS views redraw many times a second, day and night. How much power that takes is not known from any headless test.

1. Run the scenarios 14h and 14i of [measurement.md](measurement.md#iss-scenarios) and compare the GPU busy and power
   rows: ISS Chase on both screens against Whole Earth in `orbit`. For scale, the redraws a minute: 638 and 1085 in ISS
   Chase, against at most 280.48 by day and at most 1800 over the dark side in the orbit; a redraw of an ISS view shades
   more of the screen than one of Whole Earth. Run 14g too when the figure for Above the ISS (427 on each screen) matters.
2. Record both figures. No expected value exists.
3. Read the two help texts below the views' buttons in the settings page: they say "redraws up to about 11 times a second
   on a landscape and 18 times on a portrait 4K screen" and "about 7 times a second". With the measured figures in mind,
   decide whether they say clearly enough what the views cost, or should name the power as well.

## 30. ISS: GPU memory of the views

[renderer.md](renderer.md#textures) counts the station's model with its layer, 23.2 MB per screen in ISS Chase and
9.3 MB in Above the ISS, and measures with traces under llvmpipe that these are all the model adds. An ISS view shows the packed
8192×4096 cloud map and holds at most 141.1 MB per screen (Above the ISS 127.2 MB), within the 155 MB budget. Left to real hardware: what the drivers
allocate for the layer and its 4 samples, and that AMD's drivers allocate no scratch memory for the station's path
([renderer.md](renderer.md#shader-variants), Scratch memory).

1. Run the scenarios 14h and 14i of [measurement.md](measurement.md#iss-scenarios), whose table lists what each holds, and
   compare the `… GPU memory` rows. Expected: 14i above 14h by about 54.5 MiB per screen, so 109.0 MiB for the process with
   both screens, and by 2.73 MiB per screen more when the Moon has come into the picture only during 14i.
2. The Earth Live share by that table is 134.2 MiB per screen in 14i, against the budget of 147.8 MiB (155 MB). The rows
   show more, because they count the window's buffers and Plasma's own items: subtract the row of scenario 1 (plain
   colour) to compare. Record a share well above the budget, and any difference far from step 1's.
3. **Optional, the cloud swap's peak:** when a new live cloud map replaces the last one (at most every three hours), both
   are held for one frame, 186.6 MB per screen at most, 31.6 MB above the budget, which counts what a view holds steadily
   ([decisions.md](decisions.md#8kultra-detail)). The once-a-second loops for the GPU
   memory in [measurement.md](measurement.md#sun-scenarios) show it only by luck; expected is that the memory after the
   swap is that before it.
4. Back in Whole Earth, a minute later: the model's share is freed.

   Seen, RX Vega 64, OpenGL: the three buffers of the model's layer in ISS Chase (12.50, 10.38 and 2.56 MiB) were still listed 75 s after the change to Above the ISS and were gone 60 s later.
   Two that come with Above the ISS (5.00 and 3.88 MiB) were still listed 120 s after that view was left: the driver keeps freed buffers
   ([GPU memory on AMD](measurement.md#gpu-memory-on-amd)).
5. **Optional, entering from a close view with two screens,** in the plasmashell of step 1, which holds the orbit:
   both screens in Close-up with live clouds and with the detail pack where it is
   installed; then switch one screen to ISS Chase. Its clouds stay the same, without a moment without them. With the detail pack the station
   appears one redraw after the view, once the tiles are released; without it at once. Expected: no stall and no error, and the memory of
   that screen a few seconds later is that of step 1. Record any spike that
   the once-a-second loop shows.
6. **On AMD, the path's scratch memory:** write the set-up of step 1's scenarios with `view = "wholeEarth"` and `iss = false`
   and restart plasmashell; such a buffer stays until plasmashell ends, so the path must not have been drawn in it
   before. A minute later list plasmashell's buffers of 32 MiB and more. It needs root and a mounted debugfs:

   ```sh
   sudo sh -c 'cat /sys/kernel/debug/dri/*/amdgpu_gem_info' | awk '/^pid/ { shown = /plasmashell/ } shown && $3 == "byte" && $2 >= 33554432' | sort -u
   ```

   The second column is the size in bytes (the format of kernel 6.18). Then write the set-up with `iss = true`, which shows the path, and a
   minute after the path has come list them again. Expected: no buffer more than in the first list, in particular none of
   52428800 bytes, the size such a buffer has on a Radeon RX Vega 64; other cards have another number of waves and so
   another size. Do it under OpenGL and under Vulkan ([the Vulkan switch](#the-vulkan-switch)), and write the set-up with
   `iss = false` at the end.

   Seen, RX Vega 64, OpenGL, and RX Vega 64, Vulkan: no buffer of 50.00 MiB (52428800 bytes) and none of another size that stays, with the path in Whole Earth and in Close-up and in both ISS
   views, each read 75 s after the change. Under OpenGL a third colour buffer of the window (32.06 MiB) came at the end.

## 31. ISS: the lock screen

The lock screen's greeter refuses non-local requests. It shows the station from the orbit the desktop stored last, for up
to 14 days; without one the Earth's views have no marker, path or pass text and the ISS views fly the [fallback
orbit](iss.md#fallback-orbit) ([iss-data.md](iss-data.md#the-lock-screen-and-no-network)). `tests/clouds/tst_issstore.qml`
checks the stored orbit, `tests/clouds/tst_iss.qml` and `tests/pacing/tst_iss.qml` a refused connection. Left to real
hardware: that the greeter, which KWin starts, finds the same file (it has to see the same `XDG_STATE_HOME`), that the
station's 3D model is drawn in `kscreenlocker_greet`, and that no request leaves the machine.

1. The desktop with the set-up of the [ISS scenarios](measurement.md#iss-scenarios) as printed (`iss = false`, Whole
   Earth), so that any connection to CelesTrak would be the greeter's.
2. The lock screen with the `kwriteconfig6` loop of the same section (`View` `wholeEarth`, `Iss` and `InfoLine` true). The
   orbit is stored, for example by [section 32](#32-iss-the-one-real-request-to-celestrak): the file
   `~/.local/state/io.github.m5x.earthlive/iss.ini` (under `$XDG_STATE_HOME` if that is set) is there, and `date -r` with
   it shows a time less than 14 days ago.
3. Start tcpdump as described there and `while sleep 1; do date +%T; ss -tnp | grep kscreenlocker; done`, then lock the
   session: `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-iss 600 > locked-iss.md`. Ten
   minutes hold a first attempt that is due, and the repeated ones 1, 2 and 4 minutes after one another.
4. Expected with the file: Whole Earth with the path from the first picture on, and the marker with its label where the
   station is in view; the info line names the next visible pass when one starts within 3 days. The greeter's `updates_pm` changes from
   minute to minute: 3 on each 4K screen by day or with the night sky off while the marker is hidden (2.92 and the info
   line's minute tick), at most 15 while it is shown (the marker's steps, at most about 14, and the minute tick), and 3 to 6
   more in the first line, which holds the updates that bring the maps, the clouds and the station in. Its `fpm` is about
   `2 · updates_pm + 120`, in the first line about `2 · updates_pm + 160`
   ([measurement.md](measurement.md#check-the-frame-counter)). The command under "Expected rates, Whole Earth" in the [ISS
   scenarios](measurement.md#iss-scenarios) prints the rates without the info line for the place.

   Seen, GTX 1080, OpenGL ES: marker, label and path from the stored orbit, and the info line. `updates_pm` 14 to 17 and
   `fpm` 147 to 196: by the formula 147 frames belong to 14 updates in a steady line, and 196 to 17 in the first line of a
   start. GPU memory of the greeter 348 MiB, beside 210 to 212 for plasmashell.

   Seen, RX Vega 64, OpenGL: marker, label and path from the stored orbit, and the info line. Five minutes with the loop's set-up, in order: `updates_pm` 15, 11, 13, 12 and 12, `fpm` 191,
   141, 145, 146 and 142. The first line is that of the start, and both it and the others are as described above. The greeter's GPU memory on this card, with an orbit instead of this
   set-up, is in [scenario 6](measurement.md#run-a-scenario).
5. Repeat with `View` `issChase`. Expected: the station with the ground moving below it, on its live orbit, so without
   "ISS: not the live position" in the info line; `updates_pm` as in [section 27](#27-iss-the-views-frame-counters), `fpm` by
   the formula of item 4.

   Seen, GTX 1080, OpenGL ES: the station's model, without "ISS: not the live position"; `updates_pm` 641, `fpm` 1400 to 1430, GPU busy 23 %; GPU memory of the greeter with the
   night sky on 374 MiB.

   Seen, RX Vega 64, OpenGL: the station's model; `updates_pm` 618 to 620, `fpm` 1345 to 1383, GPU busy 13.4 %, 11.80 W.
6. Move the file away, in its folder: `mv iss.ini iss.ini.away`. The desktop's station is off (step 1), so plasmashell
   writes no new one. Repeat step 3 for both views. Expected: Whole Earth without marker, label and path, the info line
   without a word about the ISS and `updates_pm` 3; in ISS Chase the station and the ground moving below it on the
   fallback orbit, and "ISS: not the live position" in the info line. Put the file back: `mv iss.ini.away iss.ini`.
7. Expected in every run: no packet to `celestrak.org` in the tcpdump log, no connection of `kscreenlocker` in the `ss`
   loop, no error text on the screen.

   Seen, GTX 1080, OpenGL ES: no connection of `kscreenlocker` in the `ss` loop and no warning. The stored orbit was fresh, so this does not show that the greeter refuses a
   request that is due: that stays open.

   Seen, RX Vega 64, OpenGL: no connection of `kscreenlocker` in the `ss` loop, with a fresh orbit too.

## 32. ISS: the one real request to CelesTrak

No test, tool or gate step of this repository contacts CelesTrak, so this is the only check against the real server.
The fetch policy ([iss-data.md](iss-data.md#fetch-policy)) is measured against a loopback stand-in
(`tests/clouds/tst_iss.qml`, `tests/clouds/tst_isswallpaper.qml`, `tests/clouds/tst_issstore.qml`) and simulated over 30
days (`tests/node/issorbit.test.mjs`). CelesTrak asks for one download per update, every 2 hours, and the stored orbit is
what keeps restarts to that. So do step 1, which deletes it, **once**, and at least 2 hours after the last request, for
example that of [section 1](#1-the-page-in-desktop-and-wallpaper).

1. Both screens on Earth Live, the set-up of the [ISS scenarios](measurement.md#iss-scenarios) as printed (`iss = false`).
   Begin without an orbit: run the commands of that section's "Few requests", which show the time of the last answer and
   delete the file while plasmashell is stopped. Start the section's traffic log (tcpdump and the `ss` loop), then write
   the set-up with `iss = true`.
2. Expected: one burst to `celestrak.org:443` in total, not one per screen, within seconds; the marker with its label and
   path on both screens, as soon as the station is in view (the path shows at once); no message about the orbit in
   `journalctl --user -b | grep -i earthlive`. TLS hides the answer's status; the path on the screen proves a usable
   answer.
   The file `~/.local/state/io.github.m5x.earthlive/iss.ini` (under `$XDG_STATE_HOME` if that is set) is there, one for
   both screens, and `date -r` with it shows the time of the burst. On a distribution other than NixOS too: record it.
3. Two bursts at once mean that plasmashell gives each screen its own QML engine, and twice the requests a day
   (the same question as in [section 22](#22-auroras-two-screens-one-engine-one-request)): record which.
4. Without a restart, a minute apart: `view = "issChase"`, `"issAbove"`, `"wholeEarth"`, then `Body` `mars`
   ([Other-body scenarios](measurement.md#other-body-scenarios)) and back to `earth`. Expected: no burst; the station is
   back at once each time, at its live position (with the info line on, no "ISS: not the live position").
5. Leave it running for a day with the traffic log. Expected: one burst per 12-hour window (00:00 to 12:00 and 12:00 to
   24:00 UTC) at the same time into each window, none sooner than 2 hours after the last one, so 2 in most periods of
   24 hours and at most 3 ([iss-data.md](iss-data.md#requests-a-day)). Restarts and logins in between add none of their
   own.
6. Within 2 hours of a burst, with the station on, restart plasmashell: `systemctl --user restart plasma-plasmashell`.
   Expected: no burst; the path, and the marker where the station is in view, are there with the first picture.
7. Within 2 hours of a burst, log out and in. Expected: no burst, and the station as in step 6.
8. If no path appears although a burst was seen, CelesTrak has refused the request or sent something else. The wallpaper
   itself asks again after 24 hours, and after a second refusal in a row stops with one warning in the journal, which
   names the reason. A restart asks no sooner: the file holds the refusals and the time of the last one, and after two in a
   row the next request comes from a plasmashell started at least 7 days later. Do not delete the file to try again.
   Record it.

## 33. ISS: a visible pass

With the info line and the station on, the line tells the next visible pass over your place. A pass counts from when the
station is at least 10° above the horizon, the Sun is lower than −6° at the place and the station is lit, to when one of
these ends ([iss.md](iss.md#visible-passes)); the search is compared headless with an independent prediction. Left to
the real sky:

1. Choose your own place in the settings page, choose Whole Earth, and switch **Show the info line** and **Show the
   ISS** on. Any plasmashell serves: it has the stored orbit, or asks for one when that is due. Expected: the line
   contains, for example, `ISS visible from Prague: Wed 04:54, up to 66° high`, and in the last hour "in 5 min"; no
   such text when no pass comes in the next 3 days: wait for one, and prefer a pass above 40°.
2. Before the start go outside with a free view of the sky. Expected: within a minute of the time given the station can
   be seen, a steady bright point that moves quickly and does not blink: either climbing through 10°, or, on many
   passes, lighting up high in the sky as it leaves the Earth's shadow.
3. Expected at its highest: about the height the line gave (a fist at arm's length is about 10°). A pass can end high in
   the sky, where the station enters the shadow.
4. Meanwhile the line says "now", and the marker in Whole Earth stands near your place; after the pass the line shows the
   next one. Record the time and the height seen next to the line's.

## 34. ISS: 30 view changes, sleep and wake

`tests/pacing/tst_iss.qml` enters, leaves and changes the ISS views headless and measures updates and frames; traces under
llvmpipe show that leaving frees the model's layer and mesh ([renderer.md](renderer.md#textures)). Left to real hardware:
the same with a real driver, and a suspended machine.

1. Write the set-up of the [ISS scenarios](measurement.md#iss-scenarios) with `iss = true`; its clouds are the built-in
   map, so Close-up asks no server either. Set `view` to `issChase`, to `issAbove`
   and back to `wholeEarth` once, wait a minute, and record the memory: `tools/measure.sh iss-changes-before 60`.
2. Start the traffic log, then change the view 30 times, 10 s apart:

   ```sh
   for n in $(seq 1 15); do
       for v in $([ $((n % 2)) = 1 ] && echo issChase wholeEarth || echo issAbove closeUp); do
           busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
   var all = desktops();
   for (var i = 0; i < all.length; i++) {
       all[i].currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
       all[i].writeConfig("View", "'"$v"'");
   }'
           sleep 10
       done
   done
   ```

3. Expected during the loop: every change is a cut, without a camera flight; the station is there, lit, in each ISS view,
   never black and never missing; the path, and the marker where it is in view, are back in the Earth's views.
4. The loop ends in Whole Earth. Wait a minute and run `tools/measure.sh iss-changes-after 60`. Expected: the `… GPU
   memory` rows and the PSS are those of step 1, give or take a few MiB; growth of about 22 MiB per screen or a multiple
   means that the model's layer is not freed: record it.
5. Set `view` to `issChase` and suspend (`systemctl suspend`) for a few minutes, then wake the machine. Expected: within a
   second or two the station stands in place again, whole and lit, over the ground where the station is at that moment
   (the ground jumps ahead), and the frame counter goes on at its rate. Repeat with `issAbove`, and once for more than
   an hour.
6. Expected for the whole section: `coredumpctl list plasmashell` shows no new crash; no burst to `celestrak.org`, except one
   when a new 12-hour window's offset has passed meanwhile (also during the sleep).

## 35. ISS: the look on the 4K screens

The design follows Earth Now's cameras, sizes and colours ([decisions.md](decisions.md#iss)). The headless references are
small and rendered by llvmpipe; the look on the real screens decides. View ISS Chase, Above the ISS and the Earth's views
on the 3840×2160 and the 2160×3840 screen, with live data and with the night sky on; any plasmashell with the stored
orbit serves. For each item, confirm it or note the change wanted:

1. **The station's size** in ISS Chase and in Above the ISS (4300 and 3800 times its true size,
   [iss.md](iss.md#cameras)), and its place in the picture: below the horizon in ISS Chase, in the middle in Above the ISS.
2. **Its light:** in sunlight the modules light grey and the wings golden, darker and reddish from behind; in the Earth's shadow a dim shape that can still be
   seen, not a black hole and not brighter than the city lights around it; between them it dims or lights up smoothly
   over about 20 s. The station flies through the shadow in most revolutions, for about half an hour each time.
3. **The arrays** face the Sun: the wings turn slowly, in steps too small to notice, and the lit side is the Sun's side.
4. **The ground and the clouds** are soft in both views, because the maps are enlarged there. The live clouds are the server's
   finest map, the one of Close-up. Is that acceptable?
5. **The horizon** in ISS Chase: the curved edge of the Earth with the thin glow of the atmosphere, the stars above it, by
   day and by night, and the city lights below at night.
6. **Marker, label and path** in Whole Earth, Close-up, Horizon, Side View, Far Out and Earth & Moon, at 100 % and at 200 %
   scale, with **Show the ISS** switched on: the marker easy to find and not too large, "ISS" legible beside it and
   never cut at the frame's edge, the path thin and even, brighter ahead of the station than behind it, hidden
   behind the globe. In Horizon the station is almost never in the picture
   ([pacing.md](pacing.md#rates-with-the-marker)).
7. **The path in Above the ISS** runs straight up the picture through the station, behind the model.

Afterwards switch **Show the ISS** off, choose Whole Earth and apply: the restarts of the sections below send no
request then.

## 36. 8K maps: the look on the 4K screens

The day and the night map are BC1 pyramids of 8192×4096 texels ([renderer.md](renderer.md#textures)). The headless tests
check their levels and seams under llvmpipe; the look on the real screens decides. View Close-up, Side View and Horizon
over a place with coasts and mountains (Italy, for example), then Whole Earth and Far Out, on the 3840×2160 and the
2160×3840 screen, with the clouds and **Show the ISS** off and, if the detail pack is installed, **Show
full-resolution maps in close views** off. To compare with 4K maps, install the last build that has them (any commit
whose `package/contents/textures/` holds `day.jpg`) and take screenshots of the same views.

1. **Sharpness by day:** in Close-up, Side View and Horizon coastlines, lakes and mountain ridges show clearly more detail
   than with the 4K maps; Whole Earth gains a little, Far Out looks the same.
2. **No seam:** with the place on the equator at longitude 180° in Close-up and Horizon, and near a pole (latitude 85°),
   no line, step or dark strip runs along the ±180° meridian, and no smeared or dark spot sits at the pole. The same holds on
   the Arctic Ocean north of 83.6° N in the summer half-year, in daylight and where the Sun is reflected.
3. **Deep-sea gradients:** over the open Atlantic and Pacific in Close-up, by day and at the terminator, no 4×4 blocks and no
   coloured bands beyond those of the 4K maps.
4. **The city lights:** at night over Europe, India and the eastern United States, in Horizon, Close-up and Whole Earth:
   more small towns show and the lights are brighter as a whole than with the 4K maps, in Horizon clearly so. They
   should look like towns and roads, not like noise, and their edges should not look square. Is the brightness
   right?

   Seen, GTX 1080, OpenGL ES: the lights look right in Close-up over Europe.

   Seen, RX Vega 64, OpenGL: the lights look right in Whole Earth and in Close-up over East Asia, which was looked at instead of the places above; RX Vega 64, Vulkan: the same.
5. **No flicker:** in Whole Earth and Far Out with Motion **Orbit** at night the small lights glide without flashing on and
   off.
6. **The Sun's glint on ice, islands and dry lake beds,** without the detail pack: in December in Horizon near the Ross Ice Shelf (latitude
   −88°, longitude −178°, about midnight UTC) and in July in Whole Earth at zoom 4 over Hawaii (latitude 20°, longitude −157°,
   about 22:30 UTC) the glint lies on the sea and ends at the ice front and at the islands' coasts, which show as land.
   In June in Whole Earth at zoom 4 near the Aral Sea (latitude 48°, longitude 65°, about 9:00 UTC) it lies on the green eastern
   basin and the dark western one, and not on the pale dry bed around them. Dark green lakes such as Great Slave Lake shine like the sea.
7. **Rivers, their mouths and lakes,** without the detail pack, or with `tiles = false` in the script: Amazon's mouth, Río de la Plata, Yangtze's
   mouth, Lake Chad, Yellow River's delta, Bahía Anegada; then the rivers: lower Amazon, Congo, Paraná, Mississippi, Ganges and
   Brahmaputra, Ob, Lena. For each place let the command of [the views with the Sun's reflection](#the-views-with-the-suns-reflection)
   print its line, run the script there with it, and look at both screens. The Ob and the Lena can be seen in the summer half-year only, or with the
   [machine's clock set to it](#another-time-by-the-machines-clock). Expected: river, mouth and sea are one surface of
   reflected light, without a dark or coloured rim, without blocks and without dark gaps between them. Around the middle of the
   picture the reflection fades evenly, and farther out the water has the map's colours. Without the tiles the banks are softer than the
   ground beside them, and narrow rivers are paler and wider than in the picture, in lighter and darker stretches. Record
   per place and screen whether it is so, and anything that is not in [Known and accepted](#known-and-accepted), with the place, the
   printed line, the time and a screenshot.

   Seen, GTX 1080, OpenGL ES: all 13 places in landscape and portrait as expected, with nothing that is not in the list; the Ob and the Lena with the clock set to 21 June.

   Seen, RX Vega 64, OpenGL: the Río de la Plata, the Congo, Lake Chad and the Paraná as expected: river, mouth and sea one surface, soft banks, lakes as specks. RX Vega 64, Vulkan: the
   Río de la Plata, the Congo and the Paraná the same. The other places are open.
8. **The reflection's colour,** in the views of item 7 of the Río de la Plata and Amazon's mouth, on each screen: on the brown water and on the
   blue water beside it. Expected: both look like sunlight on water, cream white on the brown and bluish white on the blue, and one
   changes softly into the other. Over the deep sea the reflection is greyer, and the edge of the shallow sea shows through it.
   Record a tint that looks wrong, a hard step between brown and blue, or a burnt-out patch without any shade.

   Seen, GTX 1080, OpenGL ES: at both places cream white on the brown water, bluish white on the blue, a soft change and no burnt-out patch.

### Known and accepted

None of this has to be recorded in item 7:

- Rivers are flat white, without shades or waves, and their banks have small steps.
- Bright specks on the land: lakes of 50 km² and more.
- Dashes on narrow side rivers, such as the Sangha, which joins the Congo from the north, and gaps in others.
- Other places that shine: the salt ponds beside the Yellow River's delta, Lake Chad's open pool, the flats in Bahía Anegada's bay
  and the wetlands of Bangladesh.
- With the tiles a fine grey line along parts of a snowy shore, and a dark one along the front of the Filchner-Ronne Ice Shelf.
- Faint soft spots on the land, where the water map holds a pond or a piece of a river smaller than one of its texels.
- Without the tiles the channels of a delta (Ganges, Mississippi) melt into lighter and darker spots.
- Not the water, but the day map's compression: without the tiles small coloured dots along narrow white beaches, such as those
  north-east of the Río de la Plata.

### The views with the Sun's reflection

The wallpaper always shows the present, so where the Sun is reflected depends on the time. This command, run in the repository, places the
camera so that a place reflects the Sun in the middle of the picture now. For each place it prints either until when that is possible
today and the line for the script below, or the local times of the next 24 hours at which it is, with the Sun at least 25° high there:

```sh
nix develop --command node --input-type=module - <<'EOF'
import { latLonToVec, subsolarOfDate } from "./package/contents/ui/astronomy.mjs";
const places = [["Amazon's mouth", 0.6, -49.4, 5], ["Río de la Plata", -34.8, -57.4, 5], ["Yangtze's mouth", 31, 122.2, 5],
    ["Lake Chad", 13.17, 14.96, 7], ["Yellow River's delta", 37.77, 119.2, 7], ["Bahía Anegada", -40.46, -62.11, 7],
    ["Lower Amazon", -2.2, -55, 5], ["Congo", -0.5, 17.2, 5], ["Paraná", -32, -60.6, 7], ["Mississippi", 30, -90.6, 7],
    ["Ganges and Brahmaputra", 23.9, 89.7, 5], ["Ob", 67.5, 73, 5], ["Lena", 64.5, 126.2, 5]];
const D = Math.PI / 180, now = process.env.T ? Date.parse(process.env.T) : Date.now();
const wrap = (d) => ((d + 540) % 360 + 360) % 360 - 180, clock = (t) => new Date(t).toTimeString().slice(0, 5);
const altitude = (lat, lon, t) => {
    const s = subsolarOfDate(t), a = latLonToVec(lat, lon), b = latLonToVec(s.lat, s.lon);
    return Math.asin(a.x * b.x + a.y * b.y + a.z * b.z) / D;
};
const bearing = (la, lo, lb, lp) => Math.atan2(Math.sin((lp - lo) * D) * Math.cos(lb * D),
    Math.cos(la * D) * Math.sin(lb * D) - Math.sin(la * D) * Math.cos(lb * D) * Math.cos((lp - lo) * D)) / D;
for (const [name, lat, lon, zoom] of places) {
    const high = [];
    for (let t = now; t < now + 864e5; t += 3e5) if (altitude(lat, lon, t) >= 25) high.push(t);
    if (!high.length) { console.log(name + ": the Sun stays below 25 degrees there today"); continue; }
    let end = high.findIndex((t, i) => i > 0 && t - high[i - 1] > 3e5); if (end < 0) end = high.length;
    if (high[0] > now + 3e5) { console.log(name + ": from " + clock(high[0]) + " to " + clock(high[end - 1])); continue; }
    const s = subsolarOfDate(now), z = 90 - altitude(lat, lon, now);
    const pitch = Math.asin(Math.sin(z * D) * Math.sin(Math.atan(zoom * Math.tan(15 * D)))) / D, e = (z - pitch) * D;
    const b = (bearing(lat, lon, s.lat, s.lon) + 180) * D;
    const la = Math.asin(Math.sin(lat * D) * Math.cos(e) + Math.cos(lat * D) * Math.sin(e) * Math.cos(b)) / D;
    const lo = wrap(lon + Math.atan2(Math.sin(b) * Math.sin(e) * Math.cos(lat * D), Math.cos(e) - Math.sin(lat * D) * Math.sin(la * D)) / D);
    console.log(name + ": until " + clock(high[end - 1]) + "\n    var lat = " + la.toFixed(2) + ", lon = " + lo.toFixed(2) + ", zoom = " + zoom
        + ", pitch = " + pitch.toFixed(1) + ", heading = " + bearing(la, lo, lat, lon).toFixed(1) + ";");
}
EOF
```

`T=<ISO time>` in front of the command prints the settings and times of another moment, for example `T=2027-01-05T14:00:00Z nix develop …`.

Put the printed line of the place into the script in place of its first `var` line. `tiles` is `true` for the detail tiles; the
script sets both screens:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var lat = -37.03, lon = -55.14, zoom = 5, pitch = 11.4, heading = -40.1;
var tiles = false, motion = "fixed", shiftY = 0;
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Body", "earth");
    d.writeConfig("View", "wholeEarth");
    d.writeConfig("FineTuned", true);
    d.writeConfig("Zoom", zoom);
    d.writeConfig("Pitch", pitch);
    d.writeConfig("Heading", heading);
    d.writeConfig("Tilt", 0);
    d.writeConfig("Fov", 30);
    d.writeConfig("ShiftX", 0);
    d.writeConfig("ShiftY", shiftY);
    d.writeConfig("Motion", motion);
    d.writeConfig("OrbitSpeed", 0.4);
    d.writeConfig("PlaceChosen", true);
    d.writeConfig("PlaceLatitude", lat);
    d.writeConfig("PlaceLongitude", lon);
    d.writeConfig("Clouds", "off");
    d.writeConfig("NightSky", false);
    d.writeConfig("Auroras", false);
    d.writeConfig("Iss", false);
    d.writeConfig("InfoLine", false);
    d.writeConfig("DetailTiles", tiles);
}'
```

- **North is often not at the top,** because the camera looks towards the Sun: over the Yangtze at noon south is at the top.
- **A line holds for about half an hour.** After that the reflection moves off the place: run the command again.
- **Short days:** around the turn of the year the Yellow River's delta can be seen for about 3 hours a day, the mouths of the Yangtze and the
  Mississippi for about 5, the other places for 6 to 10.
- **The Ob** can be seen from 27 March to 16 September, **the Lena** from 20 March to 24 September. In the other months
  the Sun's reflection shows there only with the [machine's clock set to a summer day](#another-time-by-the-machines-clock).

Afterwards this returns to Whole Earth above the default place, with the live clouds, the night sky, the auroras and the detail
tiles on. The space station stays off, as between all sections. A place of your own has to be chosen again on the settings page:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("FineTuned", false);
    d.writeConfig("Motion", "fixed");
    d.writeConfig("PlaceChosen", false);
    d.writeConfig("Clouds", "live");
    d.writeConfig("NightSky", true);
    d.writeConfig("Auroras", true);
    d.writeConfig("DetailTiles", true);
}'
```

#### Another time by the machine's clock

The wallpaper shows the time of the machine's clock. Set to another time, it shows every place at any hour, and the Ob and the Lena in winter. Stop the
time synchronisation and set the clock in UTC, for example to a summer day on which both rivers reflect the Sun:

```sh
sudo systemctl stop systemd-timesyncd
sudo date -u -s '2027-06-21 05:00:00'
```

Then run the command and the script above as usual. Set the clock again for the next place, and at the end start the synchronisation, which brings the right time
back:

```sh
sudo systemctl start systemd-timesyncd
```

What does not work meanwhile:

- **Live data:** live clouds, auroras, the Sun's picture and the station's orbit are asked for at the wrong time or refused. Keep them off, as the script does,
  and start the synchronisation before you switch them on.
- **The journal by time:** after a step back `journalctl --since` finds nothing, and so the journal rows of `tools/measure.sh` are `n/a`, until the journal has been
  rotated and its older entries deleted (`sudo journalctl --rotate`, then `sudo journalctl --vacuum-time=1s`). Measure before you set the clock.
- **The frame counter:** the line of the minute with the step has no reliable rate ([pacing.md](pacing.md#frame-counter)). Read the lines after it.

The wallpaper goes on through such a step. Seen, RX Vega 64, OpenGL, on the desktop in Whole Earth by day with the info line on: with the clock set back 10 minutes every line of the frame
counter still read 3.0 updates and frames, and the info line showed the new time 40 s after the step. With the clock put right again, so forwards, the info line followed too; one line of the
counter read 0.3 and the next 4.0.

## 37. 8K maps: GPU memory

[renderer.md](renderer.md#textures) counts the day and the night map as 25165824 bytes (24.0 MiB) of BC1 each per screen, the
relief and water map as 12582912 bytes (12.0 MiB) of BC3. On an
AMD GPU (the `… GPU memory MiB (AMD)` row) and on an Nvidia GPU (`… GPU memory (NVIDIA)`), as described in
[measurement.md](measurement.md#run-a-scenario), under the OpenGL and the Vulkan RHI ([the Vulkan switch](#the-vulkan-switch),
if the desktop draws with it):

1. Whole Earth with the night sky off and live clouds (scenario 2b) against the plain-colour wallpaper (scenario 1), each
   after a restart of plasmashell: about 74.4 MB (71.0 MiB) per screen for the maps and the clouds, next to the window's
   own buffers.

   Seen, RX Vega 64, OpenGL: 224.7 MiB, after another start 226.7, against 144.6 with the plain colour, so 80 to 82 more.
2. Close-up and Horizon with live clouds, `DetailTiles` false and `FineClouds` true as in the set-ups there: about 33.9 MB (32.3 MiB) per screen more, the packed 8192×4096 cloud map in place of the
   packed 4096×2048 one.

   Seen, GTX 1080, OpenGL ES: 239 MiB in Whole Earth and 283 in Close-up, so 44 more, within a second.

   Seen, RX Vega 64, OpenGL: 268.8 MiB in Close-up and 256.8 in Horizon, each after a restart, so 42 to 44 and 30 to 32 more than in Whole Earth.
3. **A driver that unpacks BC1 and BC3** would hold the day and the night map as 8192×6144 pixels of 4 bytes, 201.3 MB (192 MiB)
   each, and the relief and water map as 4096×3072, 50.3 MB (48 MiB), so the process would hold about 390 MB per screen more than
   step 1 says. Record any figure near that.

   Seen, GTX 1080, OpenGL ES: this driver does not unpack them: `day.ktx` and `night-linear.ktx` take 24 MiB each and `relief-water.ktx` 12.

   Seen, RX Vega 64, OpenGL: this driver does not unpack them either: 24.00 MiB each and 12.00, in the list of the buffers.
4. **The cloud swap:** in Close-up wait for a new live map (at most every three hours) while the once-a-second loops for the
   GPU memory in [measurement.md](measurement.md#sun-scenarios) run: for one redraw interval at most 45.4 MB per screen more, after it the same
   as before.
5. **Away and back:** set `Body` to `mars`, wait a minute, set it to `earth`: the memory falls by about 30 MB per screen with
   Mars and returns to step 1's figure with the Earth, never above it.

   Seen, GTX 1080, OpenGL ES: three times 40 s with Mars, and the memory did not fall.

   Seen, RX Vega 64, OpenGL: 202.7 MiB after two and after four minutes with Mars, without the Earth's maps in the list of the buffers. A minute after the return to the Earth 282.8, about 60
   above the Earth's figure, with Mars's map still in the list.

**What more means on Nvidia.** The driver gives each texture whole blocks of 2 MiB, returns the memory of freed textures after one to two minutes or not while
plasmashell runs, and a buffer of the window's size, 31.6 MiB at 3840×2160, comes and goes. So steps 1, 2 and 5 cannot be confirmed there to the MiB, and a
difference of that size is no fault of the wallpaper: [GPU memory on Nvidia](measurement.md#gpu-memory-on-nvidia) tells how to compare.

**What more means on AMD.** The row counts the process's video memory and not the textures alone. A picture with mip levels takes more than its size, the packed live cloud maps 16.13 MiB instead of 11.00 and
56.50 instead of 43.33. Qt's picture cache holds a left body's map for a minute or more, the driver keeps freed buffers for reuse, and a third buffer of the window, 32.06 MiB at 3840×2160, comes
and goes. So "never above it" in step 5 holds for the textures the wallpaper uses and not for the row, which can stand above step 1's figure for a minute or more. The list of the buffers
decides: [GPU memory on AMD](measurement.md#gpu-memory-on-amd) has the command and tells how to compare. Under Vulkan the row moves in blocks of 64 and 128 MiB and cannot confirm a step.

## 38. 8K maps: stalls while a map uploads

The day and the night map are a single upload of 25 MB each, the relief and water map one of 13 MB. The first frame with the globe also compiles its shader, unless the driver or Qt has the
compiled one on disk ([renderer.md](renderer.md#shader-variants)). How long a real driver holds up the picture for either is
what these steps find out.

The restarts below are with **Show the ISS** off, so that they send CelesTrak no request.

1. Restart plasmashell with a view of the Earth: record whether the desktop, the panel or the pointer stands still when the
   globe appears, and for how long.
2. With an animated widget on the desktop, or a video playing in a window beside it, change `Body` from the Earth to Mars and back
   a few times: the return to the Earth uploads all three maps. Expected: one dark frame at each switch and no visible stop of the
   animation.

   Seen, GTX 1080, OpenGL ES: the longest frame of the desktop's window 17 ms from the Earth to Mars, and 36, 32 and 31 ms back to the Earth, of which rendering took 12 to 13.

   Seen, RX Vega 64, OpenGL: the longest frame 26 ms from the Earth to Mars, and 29, 31 and 26 ms back to the Earth, of which rendering took 18 to 21.
3. The same with both 4K screens showing the wallpaper, where both views upload.
4. **The first start after an update of the wallpaper**, on AMD and on Nvidia: record how long the desktop, the panel and the
   pointer stand still when the globe appears for the first time. This start compiles the shader if the update changed it. To
   repeat it without an update, restart plasmashell with `MESA_SHADER_CACHE_DISABLE=true` (AMD) or `__GL_SHADER_DISK_CACHE=0`
   (Nvidia) and `QSG_RHI_DISABLE_DISK_CACHE=1` in the user environment, set as [the Vulkan switch](#the-vulkan-switch) sets
   `QSG_RHI_BACKEND`, and unset them afterwards.

   Seen, GTX 1080, OpenGL ES: in Whole Earth, started twice with these variables, the longest frame was 210 and 190 ms, of which rendering took 183 and 163.

   Seen, RX Vega 64, OpenGL: in Whole Earth, started twice with these variables, the longest frame was 90 and 84 ms, of which rendering took 62 and 56 and the swap 26 and 22.
5. **The second start:** without these variables restart plasmashell twice and record the same for the second restart. The
   difference from step 4 is the compilation; what remains is the upload.

   Seen, GTX 1080, OpenGL ES: the longest frame 40 and 43 ms, of which rendering took 14 and 16 and the swap 24.

   Seen, RX Vega 64, OpenGL: in three starts the longest frame 36, 38 and 34 ms, of which rendering took 23 to 26 and the swap 8 to 11.

## 39. 8K maps: BC1 and sRGB BC1 on AMD and Nvidia

The day map is the wallpaper's only texture in sRGB BC1 (`GL_COMPRESSED_SRGB_S3TC_DXT1_EXT`, in Vulkan
`VK_FORMAT_BC1_RGB_SRGB_BLOCK`); the night map is in linear BC1 as the Milky Way map is.
The relief and water map, in its two sizes, and the detail pack's night tiles are in BC3, which belongs to the same S3TC support. On an AMD, an Intel and an
Nvidia GPU, under the OpenGL and the Vulkan RHI ([the Vulkan switch](#the-vulkan-switch), if the desktop draws with it; its restarts are with
**Show the ISS** off):

1. The globe shows by day and by night, not black. A black Earth with stars and the atmosphere's glow around it means
   that the driver refused a texture: record the journal of plasmashell from its start and the GPU's largest texture
   size (`glxinfo -l | grep GL_MAX_TEXTURE_SIZE`, `vulkaninfo | grep maxImageDimension2D`), which must be at least
   8192.
2. The day side's colours are the same under both RHIs and on both GPUs, and those of the README's pictures. A washed-out,
   too bright day side would mean that the texture was read without the sRGB decoding, a too dark one that it was
   decoded twice.
3. The city lights are the same under both RHIs.
4. **The water and the relief, in BC3.** Without the pack the wallpaper draws them from the large picture, `relief-water.ktx`. With the
   pack and **Show full-resolution maps in close views** on, close views draw them from the night tiles, and from the small picture,
   `relief-water-coarse.ktx`, outside the tiles. So look at each of these once without the pack and once with it:
   1. by day a place of [the views with the Sun's reflection](#the-views-with-the-suns-reflection) with a coast, for example the Río de la Plata, with
      `tiles = false` and then `tiles = true`;
   2. by day Close-up and Whole Earth over mountains (the Andes, the Himalayas);
   3. by night Close-up over Europe.

   Expected, the same on every GPU and under both RHIs: no black or wrongly coloured ground; the sea, the lakes and the rivers shine and dry land does
   not; the mountains look lit by the Sun, bright on its side; the city lights in Close-up are finer with the pack and otherwise as without it.
   Record the outcome per GPU and RHI, and a screenshot of any fault.

   Seen, GTX 1080, OpenGL ES: items 1 and 4 as expected by day (the Río de la Plata, the Andes, the Himalayas) and by night (Europe). Under Vulkan the same pictures, colours and
   city lights in [a window of its own](#the-vulkan-switch).

   Seen, RX Vega 64, OpenGL: items 1 and 4 as expected by day (the Río de la Plata, the Andes, and Africa in Whole Earth) and by night over East Asia, which was looked at instead of Europe. RX Vega 64,
   Vulkan: the same pictures as under OpenGL, on the desktop; the largest texture size is 16384 (`maxImageDimension2D`). The Himalayas are open.

   What a fault would point to:

   | What you see | The texture |
   |---|---|
   | The whole Earth is black, without the pack | the day map or the large picture was refused: the records of step 1, and `glxinfo \| grep -i s3tc`, which must name `GL_EXT_texture_compression_s3tc` |
   | Black or wrongly coloured ground in close views, and only with the tiles | a day tile, a night tile or the small picture |
   | With the tiles a grey veil of light on dry land around the reflection | the night tiles' water is read as 1 everywhere: a pack without the water (the preparation at the top of this page), or alpha is lost |
   | The same veil without the tiles, or no water shines anywhere | the large picture's water |
   | With the tiles no water shines inside them | the night tiles' water is read as 0 |
   | Mountains look pressed in, or lit from the wrong side | the red and the green of a relief picture |
   | City lights are missing, coloured or square, and only with the tiles | the night tiles' colours |

## 40. Detail tiles: the look on the 4K screens

With the detail pack of this build installed (the preparation at the top of this page) close views draw the ground from NASA's
full-resolution maps, in a window of 2×2 tiles of 60° ([renderer.md](renderer.md#the-detail-window)). The headless tests
check the window's place, edges and colours on generated tiles; the look of the real ones decides here. On the
3840×2160 and the 2160×3840 screen, with the clouds and **Show the ISS** off, compare each view with **Show
full-resolution maps in close views** on and off (**Apply** after each change). The 8K maps on their own are checked
in [section 36](#36-8k-maps-the-look-on-the-4k-screens), whose [script](#the-views-with-the-suns-reflection) also makes the views of
items 3, 4 and 8.

1. **By day,** in Close-up and Horizon over coasts and mountains (Italy, Norway, the Andes): clearly more detail with the
   tiles than without them, the same colours and the same brightness, and no line, grid or step on the ground.

   Seen, GTX 1080, OpenGL ES: Close-up over the Andes is sharper with the tiles, in the same colours.

   Seen, RX Vega 64, OpenGL, and RX Vega 64, Vulkan: Close-up over the Andes without and with the tiles, no black ground.
2. **By night,** the same views over Europe, India and the eastern United States: the lights of towns and roads are finer,
   not brighter or darker as a whole, and do not look square.

   Seen, GTX 1080, OpenGL ES: as expected in Close-up; the lights look right in Horizon too.

   Seen, RX Vega 64, OpenGL, and RX Vega 64, Vulkan: Close-up over East Asia, instead of the places above, and Horizon, each without and with the tiles, no black ground.
3. **Coasts and water,** by day: the places of [section 36](#36-8k-maps-the-look-on-the-4k-screens), item 7, again with the same command and
   the script with `tiles = true`, each compared with `tiles = false`. Expected: river, mouth and sea are one surface of reflected
   light without a rim, blocks or dark gaps, as there, and now with banks as sharp as the ground beside them; narrow rivers are
   thinner and shine at almost the full brightness; dry land, salt and ice do not shine. The list
   [Known and accepted](#known-and-accepted) holds here too, but for its last two points: with the tiles the channels of the deltas are
   drawn one by one and the beaches have no dots, while the dashes on narrow side rivers are more and clearer. Record per place and screen
   whether it is so, and anything else with the place, the printed line, the time and a screenshot.
   Over deep ocean, with the Sun above it (the open Pacific around local noon), the glint is one smooth bright spot without holes or
   hard edges, the same with the tiles as without them. Under the tiles the relief is weaker, because the maps show the terrain
   themselves. Does it look right?

   Seen, GTX 1080, OpenGL ES: all 13 places in landscape and portrait with sharp banks, the channels of the deltas one by one, narrow rivers thin and bright, no veil on the land and
   no black ground. The ground west of Lake Chad is chequered: these are dune islands, and NASA's own picture shows them so. The thin dark line along
   snowy shores is accepted.

   Seen, RX Vega 64, OpenGL, and RX Vega 64, Vulkan: the Río de la Plata, the Congo and the Paraná with sharp banks, the channels of the delta, bright narrow rivers, no veil on the land and no black
   ground. The other places are open.
4. **The window's edge and the ground outside it:** in a close view near a pole the tiles cover only part of the ground: about a third on the
   landscape screen and 60 % on the portrait screen. Outside them the small relief picture draws relief and water on the 8K maps. Run the
   script with `tiles = true` and `shiftY = -0.35` (Close-up's place in the picture), and with
   - from March to September, between 8:00 and 14:00 UTC: `var lat = 65, lon = 14, zoom = 2.2, pitch = 20, heading = 0;`. The window
     holds Greenland, Svalbard and Novaya Zemlya; Canada's islands and Siberia from the Yamal Peninsula on lie outside;
   - from October to February, when it is dark there, the mirror image, between 12:00 and 20:00 UTC:
     `var lat = -65, lon = -62, zoom = 2.2, pitch = 20, heading = 180;`. The window holds West Antarctica; the Transantarctic Mountains
     and East Antarctica lie outside.

   Compare with `tiles = false`. Expected: a soft change to the 8K maps over 4.8° at the window's edge, no line; outside softer relief than
   with `tiles = false`, and softer banks where water reflects the Sun, in the same colours. Record per screen whether the edge or the softer ground catches the eye.

   Seen, GTX 1080, OpenGL ES: the southern view in landscape and portrait: no line at the window's edge, and the softer relief outside does not catch the eye at 100 %.
5. **The replacement:** in Close-up with Motion **Orbit** at 0.4 °/s a new window comes about every 2.5 minutes. Expected:
   the ground that the old and the new window share stays sharp, the rest is soft for a moment and then sharp, and no black
   or empty ground shows. Record how long it stays soft and whether it disturbs.
6. **A flight** from Whole Earth to Close-up, and one to a place on another continent: soft ground on the way, sharp ground
   at the end. Record the time from the camera's stop to the sharp ground, if there is any.
7. **±180° and the poles:** Close-up and Horizon over Fiji (17° S, 179° E) and at 85° N and 85° S: no line along the
   meridian and no smeared spot at the pole, in the Sun's reflection on the Arctic Ocean too.
8. **A turning globe:** the rivers of the Amazon in an orbit at the default speed, between 14:00 and 17:00 UTC, when the Sun is high there.
   This prints two lines for the script, for the date:

   ```sh
   nix develop --command node --input-type=module -e 'import { subsolarOfDate } from "./package/contents/ui/astronomy.mjs"; const s = subsolarOfDate(Date.now()).lat; for (const [zoom, f] of [[2.5, 0.4], [1.6, 0.6]]) console.log("    var lat = " + (-2 - f * s).toFixed(1) + ", lon = -85, zoom = " + zoom + ", pitch = 0, heading = 0;");'
   ```

   Run the script with the first line, `tiles = true` and `motion = "orbit"`. The camera starts over the Pacific and turns east at 0.4 °/s. After about half a
   minute the Sun's reflection reaches the upper Amazon and runs down to its mouth in a little over a minute. Watch the rivers
   from 0:30 to 2:30 after the start; it comes again every 15 minutes, or at once when the script is run with `motion = "fixed"` and then with
   `"orbit"`. Then the same with the second line: there the tiles fade out over the 8K maps, because the globe is small. Expected:
   the rivers brighten and fade evenly and do not flicker, sparkle or crawl, neither the wide ones nor the thin side rivers. Record what
   flickers, at which zoom and on which screen.

   Seen, GTX 1080, OpenGL ES: at zoom 2.5 in landscape and portrait and at zoom 1.6 in landscape the rivers keep their shape and brighten and fade evenly in screenshots 0.55 to 0.65 s
   apart. Whether they flicker from one frame to the next has to be judged by eye and is open.

## 41. Detail tiles: GPU memory

[renderer.md](renderer.md#textures) counts 35580032 bytes (35.6 MB, 33.9 MiB) more per screen with a window: its eight tiles, less what
the small relief picture saves against the fine one. In close views with everything switched on that is at most 153.5 MB
per screen, within the budget of 155 MB by 1.5 MB. On an AMD GPU (the
`… GPU memory MiB (AMD)` row), on an Nvidia GPU (`… GPU memory (NVIDIA)`) and on an Intel GPU (step 6), under the OpenGL and the Vulkan RHI
([the Vulkan switch](#the-vulkan-switch), if the desktop draws with it):

1. Scenarios 15a to 15d of [measurement.md](measurement.md#detail-scenarios). Expected: 33.9 MiB per screen more with the
   tiles, 67.9 MiB for the process with both screens. About seven times as much would mean that the driver unpacks BC1 and
   BC3: record it.

   Seen, GTX 1080, OpenGL ES: 48 MiB more with the tiles, in Close-up and in Horizon (191 and 239); within one session of plasmashell 56 to 60 more. Nothing is unpacked: see the
   Nvidia case in step 5.

   Seen, RX Vega 64, OpenGL: 40.8 MiB more in Close-up (222.6 and 263.4) and 44.7 in Horizon (216.7 and 261.4), each after a restart; within one session 52.2 more (222.6 and 274.8). Nothing is unpacked:
   see the AMD case in step 5. Under Vulkan 338.6 and 466.6 in Close-up, in the allocator's blocks, so the difference cannot be read.
2. **When a window is replaced:** scenario 15e with the once-a-second loops for the GPU memory in
   [measurement.md](measurement.md#sun-scenarios) running. Expected: the memory may fall for a moment when a new window
   comes, and never rises above one window's figure.

   Seen, GTX 1080, OpenGL ES: 239 MiB in every one of 1020 samples over six windows.

   Seen, RX Vega 64, OpenGL: 262.9 MiB, after a new window 270.4, and once 272.9 for 31 s, so up to 10 MiB above one window's figure. On AMD "never rises above" holds for the tiles in use and not
   for the row, because the driver keeps freed buffers: the list of the buffers decides ([GPU memory on AMD](measurement.md#gpu-memory-on-amd)). Under Vulkan 466.6 MiB in 972 of 1029 samples and 530.6 in the other 57.
3. **Leaving the close view:** from 15b set `View` to `wholeEarth`. Expected: 33.9 MiB per screen less within a second, and the same
   more after the return to `closeUp`. Memory that never falls means that the driver keeps freed textures: record it.

   Seen, GTX 1080, OpenGL ES: 251 MiB in Close-up, 209 within 3 s in Whole Earth, and 251 again in Close-up.

   Seen, RX Vega 64, OpenGL: 274.8 MiB in Close-up, 276.8 in Whole Earth for the 70 s that were watched, and 274.9 again in Close-up. So on AMD the row does not fall "within a second": the driver keeps the freed
   buffers until it frees the next one. Nothing is lost, and the list of the buffers decides here too. Under Vulkan the row fell at once, from 466.6 to 338.6.
4. **Switching off:** `DetailTiles` false in the close view gives the figure of 15a.

   Seen, GTX 1080, OpenGL ES: 251 MiB for 70 s, then 237, and 195 after 131 s, against 191 before the tiles.

   Seen, RX Vega 64, OpenGL: 274.8 MiB for 3 s, then 224.6 and 222.7, against 222.6 before the tiles.
5. **Everything switched on:** scenario 15k of [measurement.md](measurement.md#detail-scenarios), on each GPU. Subtract the row of scenario 1
   (plain colour), which holds the window's buffers and Plasma's own items, and divide by the number of screens. Expected: 146.2 MiB
   (153.3 MB) per screen, 292.4 MiB for both, against the budget of 147.8 MiB (155 MB). Record the figure per GPU and RHI, also when it fits. What more
   would mean, per screen:
   - some MiB: the driver rounds each texture up to its own blocks of memory. Step 1's difference is then only a little above 33.9 MiB;
   - about 30 to 40 MiB, on Nvidia: whole blocks of 2 MiB for each texture, freed textures that are still counted, and a window buffer
     ([GPU memory on Nvidia](measurement.md#gpu-memory-on-nvidia)). With GTX 1080, OpenGL ES a window of tiles costs 46 to 48 MiB more than the fine relief picture instead of 33.9, and everything
     switched on 175 to 188 MiB more than the plain colour instead of 146.2. Nothing is unpacked. The project owner has accepted these figures, and nothing changes in the
     product;
   - about 53 to 57 MiB, on AMD: with RX Vega 64, OpenGL everything switched on reads 345.3 MiB, 199 to 203 more than the plain colour instead of 146.2. The live cloud map's buffer is 56.50 MiB for a
     map of 43.33, the eight tiles' buffers are together 6.0 MiB larger than the tiles, and small textures and buffers take blocks of 2 MiB ([GPU memory on
     AMD](measurement.md#gpu-memory-on-amd)). Nothing is unpacked, which the list of the buffers tells from the next case. The project owner has accepted these figures too, and nothing changes in the
     product. Under Vulkan the row reads 466.6 MiB against 274.5 with the plain colour, in the allocator's blocks;
   - about 63 MiB: the driver unpacks BC3, the night tiles and the small relief picture, to four bytes a texel. Step 1's difference is then
     about 61 MiB instead of 33.9;
   - about 600 MiB: it unpacks BC1 and BC3, as in step 1.

   Record a figure above the budget and change nothing: the way out would be a small relief picture 1024 texels wide instead of 1536, and
   whether to take it is the project owner's decision.
6. **On Intel** `tools/measure.sh` prints `n/a` in its two rows of GPU memory, because it reads the names that amdgpu gives its video
   memory. Intel's drivers write the same kind of lines with other names. This adds up what plasmashell holds, once per client, by kind of memory:

   ```sh
   awk 'FNR == 1 { id = "" } $1 == "drm-client-id:" { id = $2 } $1 ~ /^drm-(memory|resident)-/ && !seen[id, $1]++ { sum[$1] += $3 == "MiB" ? $2 * 1024 : $3 == "KiB" ? $2 : $2 / 1024 } END { for (k in sum) printf "%s %.1f MiB\n", k, sum[k] / 1024 }' /proc/$(pgrep -nx 'plasmashell|\.plasmashell-wr')/fdinfo/*
   ```

   A graphics chip without memory of its own uses main memory; the kind is then expected to be `system` or `gtt`, and on a card with its own memory
   `local` or `vram`. To be confirmed. Record all lines it prints for scenarios 1, 15a, 15b and 15k; their differences count as on the other GPUs.

## 42. Detail tiles: stalls while a window loads

A window is eight uploads, four of 6.5 MB and four of 5.1 MB; the next window of an orbit is half of them. Before the first window the
small relief picture is uploaded (1.8 MB), and after the tiles have gone the fine one (12.6 MB). How long a real
driver holds up the picture for them is what these steps find out. With an animated widget on the desktop, or a video playing in a window
beside it, on one and then on both 4K screens:

1. **At the end of a flight** from Whole Earth into Close-up and into Horizon: record whether the camera, the panel, the
   pointer or the animation stands still when the ground sharpens, and for how long. The same on the way back to Whole Earth, where the fine
   relief picture is uploaded during the flight.
2. **While orbiting** in Close-up at 0.4 °/s (a window about every 2.5 minutes) and at 1 °/s (every minute): the camera moves
   on without a visible stop when a window comes.
3. **Faster than 1 °/s** no tiles are loaded: with the speed set above 1 °/s the ground is that of the 8K maps and the GPU
   memory that without tiles. Back at 1 °/s or less the tiles return.
4. **After a restart of the machine** the files are not in the system's file cache yet: record how much later than usual the
   ground sharpens the first time.
5. **The first window of a session, and switching the tiles on and off,** in a still Close-up by day. Switch Qt's timing lines on as in
   [measurement.md](measurement.md#detail-scenarios) ("Frame times"), write the set-up of scenario 15g and restart plasmashell. Then, with an
   animation running as above:
   1. start `tools/measure.sh tiles-first 30`, and within these 30 seconds run the script with `tiles = true`: the first window of
      this plasmashell. Record how long the animation stands still, if it does, and the rows `longest frame ms` of the desktop's windows;
   2. the same as `tiles-off` with `tiles = false`, as `tiles-on` with `tiles = true` once more, and as `tiles-still` without touching anything, which
      tells how long the desktop's longest frame is anyway.

   Expected: at most a short hitch each time, the longest at the first window. On the development computer, with a software renderer and a
   small window, the ground sharpened 51 to 105 ms after the switch, for the first window of a process after 0.67 to 0.72 s, and
   the longest pause of the main thread was 11 to 21 ms, once 100 ms ([pacing.md](pacing.md#the-detail-window)).

   Seen, GTX 1080, OpenGL ES: the longest frame 25 ms at the first window, 8 ms switching off, 23 ms switching on again, and 0 ms while nothing changes.

   Seen, RX Vega 64, OpenGL: 28 ms at the first window (the GPU's own time of that frame 7.72 ms), 7 switching off, 28 switching on again, 1 while nothing changes. RX Vega 64, Vulkan: 22, 6, 26 and 0 ms.
6. **The time of a frame by day,** on each GPU: scenarios 15g to 15j of [measurement.md](measurement.md#detail-scenarios). Expected in the orbits, 15i and
   15j: the means of `GPU frame time ms` of both desktop windows, added together, stay below 35.8 ms, the redraw interval of that orbit. In Horizon
   the interval is 33.3 ms, with **60 frames per second during motion** 16.7 ms. Record per GPU and RHI, for each window, the
   mean and the largest value without the tiles (15i) and with them (15j), and the GPU's name and driver, also when they are far below. The work that the water
   and the tiles add to each frame by day was accepted on condition of this measurement.

   Seen, GTX 1080, OpenGL ES: the GPU's own time cannot be read under OpenGL ES ([measurement.md](measurement.md#detail-scenarios), "No GPU time"), so this condition is open there. What can be
   read: without the tiles 1633.5 frames a minute, the longest frame 4 ms and the GPU busy 23.0 %; with them 1631.8, 13 ms and 23.6 %.

   Seen, RX Vega 64 with Mesa 26.3.2, the one window of its screen, in ms:

   | | 15i, mean / largest | 15j, mean / largest | `longest frame ms` in 15j |
   |---|---|---|---|
   | OpenGL | 2.19 / 2.22 | 2.51 / 5.17 | 14 |
   | Vulkan | 2.65 / 2.67 | 2.85 / 3.55 | 13 |

   So the condition is met with one window under both graphics APIs. Two windows together and Horizon are open.

## 43. Detail tiles: the lock screen

The lock screen's process runs as the user and refuses only requests to other machines, so it should read the pack as the
desktop does. That it does can be seen only on a real session.

1. The desktop with the plain colour of [measurement.md](measurement.md#configure-the-desktop); the lock screen with the
   `kwriteconfig6` loop of the [detail scenarios](measurement.md#detail-scenarios).
2. Start `while sleep 1; do date +%T; ss -tnp | grep kscreenlocker; done`, then lock the session:
   `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-detail 300 > locked-detail.md`.
3. Expected: the ground is as sharp as in the desktop's close views; no connection of `kscreenlocker` in the `ss` loop; no
   line with `DetailTiles:` in the journal.

   Seen, GTX 1080, OpenGL ES: the lock screen shows the tiles, with no connection of `kscreenlocker` in the `ss` loop and no warning; its process has 387 MiB of GPU memory, `updates_pm` 21 and
   `fpm` 203.

   Seen, RX Vega 64, OpenGL: the lock screen shows the tiles, with no connection of `kscreenlocker` in the `ss` loop; `updates_pm` 21 and `fpm` 205.
4. The same with `DetailTiles` false on the lock screen (`locked-detail-off`). Expected: the 8K maps, and 33.9 MiB per screen
   less in the GPU memory row of the lock screen's process. On AMD the lock screen's memory rows, here and in item 5, need a
   [run as root](measurement.md#the-table).
5. **The greeter's own memory:** with 15b on the desktop, lock the session. Expected: the lock screen's process holds
   maps and tiles of its own while the desktop's process keeps its own, so both rows show them; after unlocking, the
   lock screen's are gone.
6. Remove the pack and lock the session again. Expected: the 8K maps, without a message on the screen or in the journal.

## 44. Detail tiles: NixOS

The flake output `detail-pack` puts the pack at `share/kpackage/generic/io.github.m5x.earthlive.detail`
([README](../README.md#install-on-nixos)). Headless, the wallpaper finds a pack in a directory of `XDG_DATA_DIRS`. Left to a
real NixOS desktop: that the profiles hold the folder and that plasmashell, the lock screen and System Settings find it.

1. Switch **Show the ISS** off: on a new install it is on, and then a login or restart of this section sends CelesTrak a
   request when one is due. Add the output to `environment.systemPackages`, rebuild, and log out and in. Expected:
   `ls /run/current-system/sw/share/kpackage/generic/io.github.m5x.earthlive.detail/contents/tiles-1/ | wc -l` prints 36.
2. Expected: Close-up shows the tiles on the desktop and on the lock screen, and the settings page says in both dialogs that
   the pack is installed.
3. The same with the output in Home Manager's `home.packages` instead, once with `home-manager.useUserPackages = true` and
   once without it.
4. Take the output out again and rebuild. Expected: after a restart of plasmashell close views show the 8K maps, and the page
   says that the pack is not installed.

## 45. Detail tiles: the Releases button

Without the pack, in **Desktop and Wallpaper** and then in **System Settings → Screen Locking → Configure Appearance…**,
with the Earth selected:

1. The Display section shows **Open the Releases Page** below the help of **Map detail**, and no browser opens by itself.
2. Press it with the mouse, and once from the keyboard (Tab, Space). Expected: each time the default browser opens
   `https://github.com/m5x/kde-earth-live-wallpaper/releases` once, and the dialog marks no unsaved changes.
3. Leave the dialog open, install the pack in a terminal ([README](../README.md#the-detail-pack-optional)) and click into the
   dialog again. Expected: the help says that the pack is installed, and the button is gone. The desktop shows the tiles
   after the switch has been switched off, applied, switched on and applied again.
4. Delete one file from `~/.local/share/kpackage/generic/io.github.m5x.earthlive.detail/contents/tiles-1/` and return to the
   dialog. Expected: "The detail pack is incomplete (35 of 36 files). Remove it and install it again."
5. Remove the pack in the terminal and return: the first help and the button are back.

## 46. Sharper live clouds

Views above zoom 1 show the live cloud map of 8192×4096 texels, the others the one of 4096×2048
([clouds.md](clouds.md#live-map)); with **Finest live clouds in close views** off all of them show the smaller one
([clouds.md](clouds.md#the-switch-of-the-finest-map)). Both maps are packed into a quarter of their size, and where a map is
enlarged a soft filter hides its texels ([renderer.md](renderer.md#filtering), "Packed cloud maps" and "Soft clouds"). The headless
tests check the requests, the packing, the band borders and the filter with generated maps under llvmpipe, and the cost was computed. The
look of real maps, real drivers and the real server are left for here. The set-ups and scenarios are those of
[measurement.md](measurement.md#cloud-scenarios); its script switches **Show the ISS** off, so that a restart sends CelesTrak no request.
Switch it on, or choose an ISS view, only where a step says so, and keep the 2 hours between two requests
([measurement.md](measurement.md#iss-scenarios), "Few requests").

1. **The look,** by day on the 3840×2160 and on the 2160×3840 screen, a minute after the live map has arrived (the info line then says
   "Live clouds"): Whole Earth, Far Out, Earth & Moon, Side View, Close-up, Horizon, and at the end both ISS views, ISS Chase and Above the ISS, with at most one
   request to CelesTrak for the two. Judge first with the place in the tropics, between 15° S and 15° N (for example 0° N 20° E), where the larger map has
   most extra detail, then over central Europe (50° N 14° E), where little gain is expected.
   1. In Side View, Close-up, Horizon and the ISS views compare **Finest live clouds in close views** on and off (**Apply** after each change). After
      switching it off the clouds are those of the larger map at half its size, and from the next three-hour window on those of the smaller map; both should
      look alike. Switched on again after the smaller map has been renewed, the clouds can become finer only with the larger map's next check, up to most of a window later: compare
      within one three-hour window, or wait for it. Expected with the switch on: finer edges and small clouds over the tropics. Record per view whether the difference shows.
   2. **The soft filter:** the clouds show no grid, no square facets and no steps, least of all in Horizon and the ISS views, where a texel
      covers the most pixels. Is the softness right, or are the clouds too soft? The filter costs some of the finest detail.
   3. **Where the filter begins:** it fades in where the map reaches 1 pixel per texel and has its full share from 2 pixels per texel on. That border runs
      through the middle of Close-up and Side View over central Europe, and through Whole Earth with the smaller map. Expected: no
      line, and no visible change from crisp to soft clouds along it, also while the globe turns in an orbit.
   4. Whole Earth, Far Out and Earth & Moon look the same with the switch on and off.

   Seen, GTX 1080, OpenGL ES: over 0° N 115° E by day no grid, facets or steps in Whole Earth, Side View, Close-up and Horizon. Close-up and Horizon show finer edges with the switch on; the clouds are
   soft with it on and off.

   Seen, RX Vega 64, OpenGL: over 5° N 51° W by day no grid, facets or steps in Whole Earth, Side View, Close-up and Horizon, with the switch on and off. Whether the switch makes a difference that shows is open.
2. **Graphics memory,** on an AMD GPU (the `… GPU memory MiB (AMD)` row) and on an Nvidia GPU (`… GPU memory (NVIDIA)`): scenarios 16a to 16c.
   1. Steady, per screen, for the maps and the clouds: 74.4 MB (71.0 MiB) with the switch off, 108.4 MB (103.3 MiB) with it on, in Side View as in Close-up. The
      difference is 33.9 MB (32.3 MiB) per screen, 64.7 MiB for the process with both screens ([renderer.md](renderer.md#textures)). Whole Earth has the figure of the switch off.
   2. While a new map arrives (scenario 16d, with the once-a-second loops for the GPU memory of [measurement.md](measurement.md#sun-scenarios)): for one redraw
      interval at most 45.4 MB (43.3 MiB) per screen more with the larger map and 11.5 MB (11.0 MiB) with the smaller one. With everything a view can hold that is up to 163.4 MB in Side
      View and Close-up, 198.9 MB with detail tiles and 186.6 MB in ISS Chase; [decisions.md](decisions.md#8kultra-detail) accepts these peaks above the budgets of
      125 and 155 MB.
   3. After it the memory returns to the steady figure. Memory that stays higher over later redraws means that the driver keeps freed textures: record it.
   4. Where the memory does not fit the packed map, look for a map that could not be packed:
      `journalctl --user -b -o cat | grep 'CloudLayer: the live cloud map'` ([clouds.md](clouds.md#live-map)). Record the line with its reason, or that there is none.
3. **Stalls:** scenario 16d, Close-up in an orbit at 0.4 °/s while a new larger map arrives, on one and then on both screens. The
   traffic log tells the moment: the scheduled check comes at the same offset into every three-hour window (00:00, 03:00, … 21:00 UTC), so read the time of the
   check in one window and watch the screen three hours later, from the burst of packets until about ten seconds after it. Expected: the clouds change at once and the orbit goes on without a
   visible hitch. On the development computer the longest pauses were 28 to 63 ms for each of the two steps that hand the picture over and 81 to 98 ms for the upload
   ([renderer.md](renderer.md#textures)). Record whether the camera, the panel or the pointer stands still, and for how long.
4. **OpenGL and Vulkan** ([the Vulkan switch](#the-vulkan-switch), if the desktop draws with it), on both GPUs, in Close-up and Horizon with the switch on and off: no line, step
   or colour fringe
   1. at 22.5° and at 67.5° latitude, north and south, where the packed bands meet and end: places at 22.5° N, 22.5° S, 67.5° N and 67.5° S;
   2. along the ±180° meridian: places at 0° N 180° E and 50° N 180° E;
   3. at the poles: places at 85° N and 85° S. The clouds fade there to an even grey between 76.5° and 87°.
5. **One conditional request by hand.** Does the server answer that a map is unchanged? Run both requests within a few minutes, not across the start of a three-hour
   window, and only once:

   ```sh
   dir=$(mktemp -d) && url=https://clouds.matteason.co.uk/images/4096x2048/clouds.jpg
   curl -sS --etag-save "$dir/etag" -o "$dir/first.jpg" -w '%{http_code} %{size_download}\n' "$url"
   curl -sS --etag-compare "$dir/etag" -o "$dir/second.jpg" -w '%{http_code} %{size_download}\n' "$url"
   ```

   Expected: `200` with about 1450000 bytes, then `304 0`. If the second answer is `200`, the server ignores the condition, unless a new map was published in between
   (then `cmp "$dir/first.jpg" "$dir/second.jpg"` finds a difference). With such a server every check starts to send the map, and the wallpaper has to cut the
   transfer short ([clouds.md](clouds.md#a-request)): record it.

   Seen: the real server answered `200 1438620` and then `304 0`.
6. **The lock screen** in Close-up with live clouds and the switch on: scenario 16f. Expected: the built-in clouds, no error text, no "Live clouds" in the info line, and
   no request from the greeter: no connection of `kscreenlocker_greet` in the `ss` loop.
7. **Two screens,** one in Whole Earth and one in Close-up: scenario 16e. Expected from the second three-hour window on: one download per window for both screens, of about 5 MB. Two bursts at two different
   minutes of the window mean one QML engine per screen, each with its own requests: record which.
8. **The switch:** in the set-up of scenario 16e switch **Finest live clouds in close views** off on both screens and apply. Expected: no download at once; both screens keep their clouds,
   also during the change; in the next window one download of about 1.5 MB. Switched on again on the screen in Close-up: one download of about 5 MB, at once or, when the wallpaper still holds
   the larger map, with that map's next check. The clouds stay until it is shown and never go back to an older state: a larger map still held shows at once only when it is
   not older than the clouds on screen.

Record the outcome next to each item, per screen and GPU.
