# To be confirmed on real hardware: settings page, info line, night sky, solar eclipse, Moon and planets, Earth & Moon view, other bodies, the Sun and its live image, city lights at small globe sizes, the auroras

The settings page, the info line, the "maximum quality" setting, the translations, the night sky
(its switches, the star image, the Milky Way map and the constellation labels), the solar eclipse
(the shadow's look and its notice), the Moon and the planets in the night sky (their look, the
Moon's day rate and their names), the Earth & Moon view with the lunar eclipse, the other bodies,
the Sun with its live image, the city lights at small globe sizes and the auroras are tested headless (`tools/settings-test.sh`, `tools/pacing-test.sh`,
`tools/render-test.sh`, `tools/clouds-test.sh`; [development.md](development.md)). The development host has no Plasma session
and renders with Mesa llvmpipe only, so the items below have not been exercised in Plasma's own hosts
or on a real GPU. Each item lists its steps and the expected result; record the outcome next to it.

Preparation, on a Plasma 6.8 or later Wayland session with the repository checked out:

```sh
tools/dev-install.sh
systemctl --user restart plasma-plasmashell
```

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

## 2. The page in System Settings → Screen Locking → Configure Appearance…

1. Open **System Settings → Screen Locking → Configure Appearance…** and choose Wallpaper type **Earth Live**.
2. Change several settings (a view, a quick place, **Show the info line**): **Apply** becomes
   available at once.
3. Switch **Show constellations & deep-sky objects** on, then **Night sky** off: **Apply** becomes
   available after each, and the constellations switch greys out, still ticked, when the night sky
   goes off.
4. Press **Defaults**, then **Apply**: the page shows Whole Earth, the default place line, Stay above
   your place, Live clouds, info line off, night sky on, constellations off (and available), maximum
   quality off and frame counter off, and
   `kreadconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive --group General --key View`
   prints `wholeEarth` (or nothing, which means the default); the same command with `--key NightSky`
   prints `true` and with `--key SkyLabels` prints `false` (or nothing for either).
5. Expected: the page loads without errors (`journalctl --user -b | grep -i earthlive` shows no QML
   warning from `config.qml` or `contents/ui/settings/`).

## 3. The info line on the desktop

1. Switch **Show the info line** on and apply.
2. Expected: bottom left, 32 px from the left and 28 px from the bottom edge (logical pixels), the
   line `<place>  ·  <date and time>  ·  Sun overhead at …` in the formats of **System Settings →
   Region & Language**; it changes exactly when the clock's minute changes; on the portrait screen it
   stays inside the screen and wraps upwards if it is wider than the screen.
3. With the frame counter on ([measurement.md](measurement.md#check-the-frame-counter)), a still
   camera (Whole Earth, Stay above your place) by day or with the night sky off logs `updates_pm` of
   3 on a 3840×2160 screen with the line on (2.9 with it off), see [pacing.md](pacing.md#info-line).
   While the view is dark with the night sky on, it logs about 18.6 (the night sky's 18.60 per
   minute), see [settings.md](settings.md#costs-at-a-glance).

## 4. The info line on the lock screen

1. Configure the lock screen as in [measurement.md](measurement.md#configure-the-lock-screen) and
   add the info line:

   ```sh
   kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
       --group General --key InfoLine true
   ```

2. Lock with `loginctl lock-session`.
3. Expected: the line appears as on the desktop, without "Live clouds": the greeter blocks network
   access, so the built-in clouds are shown with `Clouds` set to `live`. It changes on the minute.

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
2. Expected: the desktop's line ends with "Live clouds" once a live map has loaded; the lock screen's
   line never does, and the lock screen shows the built-in clouds.

## 8. Maximum quality

1. Switch **60 frames per second during motion** on, select Horizon and Orbit, frame counter on.
2. Expected: `updates_pm` near 3600 (60 per second) while orbiting on a 3840×2160 screen, near 1800
   with the setting off ([settings.md](settings.md#maximum-quality)); a camera flight after a view
   change runs at the display's smoothness up to 60 updates per second also on a display faster than
   60 Hz; with Stay above your place, `updates_pm` is the same with the setting on and off.

## 9. The Milky Way map

The Milky Way map is a BC1-compressed KTX texture ([renderer.md](renderer.md#milky-way)); the headless
tests load it under llvmpipe only.

1. The map loads on an AMD and on an Nvidia GPU, under the OpenGL and the Vulkan RHI:
   1. Show a view in deep night with the night sky on: a real night at the place, or `PlaceChosen`
      true with `PlaceLatitude` and `PlaceLongitude` set to a place in deep night
      ([camera.md](camera.md#configuration-entries)).
   2. Repeat under the Vulkan RHI: set `QSG_RHI_BACKEND=vulkan` in the user environment and restart
      plasmashell (to be confirmed: `systemctl --user set-environment QSG_RHI_BACKEND=vulkan` followed
      by `systemctl --user restart plasma-plasmashell`); afterwards
      `systemctl --user unset-environment QSG_RHI_BACKEND` and restart plasmashell again.
   3. Expected, on each GPU and RHI: the band of the Milky Way visible behind the stars, and no
      `MilkyWay: the Milky Way map failed to load` line in `journalctl --user`.
2. GPU memory after the map has loaded:
   1. Measure the GPU memory rows of `tools/measure.sh` ([measurement.md](measurement.md#the-table))
      with a view in deep night and the night sky on, once the band shows, and the same view with
      `NightSky` false.
   2. Expected: the difference is about 4.0 MiB plus the star table and star meshes (1.35 MiB) per
      screen; a difference near 32 MiB per screen for the map means the driver decompressed BC1 to
      RGBA8.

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
   [measurement.md](measurement.md#night-sky-scenarios)), the logged frames per minute match the
   expected figure while the Moon is in frame and fall back to 2.92 once it has left; while paused the
   log shows no frames. Record whether the Moon moves smoothly between redraws.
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

1. **The cut,** on both 4K screens with the frame counter on: select **Earth & Moon** in the settings
   page and apply, then Whole Earth again. Expected: the picture changes at once, with no camera
   flight in either direction; the Moon appears a moment after the Earth, once its map has loaded;
   the frame counter shows no burst of frames (scenario 10d of
   [measurement.md](measurement.md#earth--moon-scenarios)).
2. **Landscape and portrait:** on the landscape screen the Earth and the Moon side by side, on the
   portrait screen fitted to the width; both bodies wholly in frame with a margin, north up on both
   (the Earth's north pole towards the top of the screen, no rolled picture).
3. **The Moon's look:** its phase as on the real sky that day (seen from far out, opposite the Moon),
   the maria in their places, the dark side faintly blue-grey; its size against the Earth (about a
   quarter of the Earth's diameter); the stars, the planets and the constellation lines never showing
   through the Moon's disc.
4. **The rate:** with the frame counter on (scenarios 10a and 10b), the logged frames per minute match
   the printed figures; while paused the log shows no frames.
5. **The settings page in both hosts** (sections 1 and 2): the radio button reads "Earth & Moon" with
   its ampersand (no underlined letter, no doubled "&&"); with it selected the fine-tuning sliders and
   **Reset to View** are greyed out with the note "The Earth & Moon view places its own camera;
   fine-tuning does not apply to it.", and the Place and Motion sections show their notes; selecting
   another view brings the sliders back and hides the notes.
6. **GPU memory per screen** with the Moon map (scenario 10c): about 2.86 MB more than Whole Earth
   (the Moon map and the ring sampler's dummy texture), at most 120.9 MB per screen with the clouds,
   the Milky Way map and the constellations (121.0 MB after a switch from a view whose night-sky Moon
   was drawn), within the 125 MB budget; back in a close view, within the 155 MB budget.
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
8. **The GPU memory:** the `… GPU memory` rows hold about 4.2 MB per screen more than the drawn Sun
   while the picture is shown, and fall back when another body is selected.

## 19. City lights at small globe sizes

The night map is stored in linear light, so its mip levels average light as upstream's sRGB
texture's do ([renderer.md](renderer.md#colour)); the headless test `test_sparseLights` checks this
under llvmpipe only. Compare Earth Live with upstream side by side:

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
   with `PlaceChosen` true and `PlaceLatitude`, `PlaceLongitude` set to that place
   ([camera.md](camera.md#configuration-entries)).
3. Open
   `http://127.0.0.1:8765/index.html?motion=fixed&lat=<lat>&lon=<lon>&zoom=0.3&pitch=0&tilt=18&fov=30&clouds=off&fx=0&iss=0&issPath=0&dpr=<screen scale>`
   full screen on the 3840×2160 screen, next to the wallpaper, then on the 2160×3840 screen.
4. Repeat with View **Whole Earth** (`zoom=0.62`) and View **Horizon**
   (`zoom=4.2&pitch=66&tilt=0&fov=50`).
5. Repeat on an AMD and on an Nvidia GPU, under the OpenGL and the Vulkan RHI (the environment
   switch of section 9).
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

[renderer.md](renderer.md#textures) counts the grid picture: 361×185 RGBA8, 267140 bytes (0.25 MiB)
per screen, 534280 bytes (0.51 MiB) for up to about a minute after each new forecast; without a grid
the aurora sampler holds the Earth's 128×128 placeholder texture. It also records, from apitrace
traces under llvmpipe, that the grid passes through Qt Quick's texture atlas: one 4096×4096 RGBA8
texture, 67108864 bytes (64.00 MiB), for a window larger than 2048 pixels on a side, so on the
3840×2160 and on the 2160×3840 screen alike. The first image of the window that the atlas takes
allocates it, and it is kept until the window is destroyed: the grid with the night sky off, the star
table (`star-table.png`) with the night sky on, the view's Moon map in the Earth & Moon view. Switching
the auroras off does not free it; a restart of plasmashell does. Left to real hardware: whether a
real driver holds that texture, and whether another item of the desktop's window (the containment's
icons and widgets are drawn in the same window) has allocated the atlas already. On an AMD GPU (the
`… GPU memory MiB (AMD)` row, DRM fdinfo) and on an Nvidia GPU (the `… GPU memory (NVIDIA)` row,
`nvidia-smi`), under the OpenGL RHI and under the Vulkan RHI (the environment switch of
[section 9](#9-the-milky-way-map)):

1. Run scenario 13e of [measurement.md](measurement.md#aurora-scenarios): 13b and 13a with the night
   sky off, then `aurora-memory-sky-off` and `aurora-memory-sky` with it on, each after a restart of
   plasmashell. The process's row holds both screens, so every figure below appears twice.
2. **The grid:** `aurora-memory-sky` against `aurora-memory-sky-off` (the star table has allocated the
   atlas in both): expected 0.25 MiB per screen more with the auroras on, up to 0.51 MiB when a new
   forecast was committed in the run's last minute.
3. **The atlas the grid allocates:** 13a against 13b. Expected one of two results: about 64.25 MiB
   per screen more with the auroras on (67376004 bytes, the atlas and the grid: renderer.md's totals
   with the bundled map and the night sky off are 111.9 MB without a grid and 179.3 MB with the atlas
   the grid allocates), which means the grid allocates the atlas and it is resident; or 0.25 MiB per
   screen, which means the grid adds no atlas.
4. **The atlas the star table allocates:** `aurora-memory-sky-off` against 13b (both with the auroras
   off). Expected: the night sky's own difference of section 9 (1.35 MiB per screen, 4.0 MiB more
   once the Milky Way map has loaded, and the Moon's 2.86 MB while it has been in frame), plus
   64.00 MiB per screen if the star table allocates the atlas and it is resident.
5. Record per GPU and per RHI: "the grid allocates the atlas: resident" or "not added", and the same
   for the star table. When neither adds it, another item of the window has allocated it before.
   No decision is asked here: record the outcome next to this item.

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
   screen no auroras, also over the place in deep night, and no error text; the greeter's `frames per
   minute` 2.92 / 2.92 (Whole Earth, `fixed`, the night sky off) with no extra frame in any minute.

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
   another output and shows it again) and the other signals as to be confirmed; a covered desktop, a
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
