# To be confirmed on real hardware: settings page, info line and Milky Way map

The settings page, the info line, the "maximum quality" setting, the translations and the night
sky's Milky Way map are tested headless (`tools/settings-test.sh`, `tools/pacing-test.sh`,
`tools/render-test.sh`; [development.md](development.md)). The development host has no Plasma session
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

## 2. The page in System Settings → Screen Locking → Configure Appearance…

1. Open **System Settings → Screen Locking → Configure Appearance…** and choose Wallpaper type **Earth Live**.
2. Change several settings (a view, a quick place, **Show the info line**): **Apply** becomes
   available at once.
3. Press **Defaults**, then **Apply**: the page shows Whole Earth, the default place line, Stay above
   your place, Live clouds, info line off, maximum quality off and frame counter off, and
   `kreadconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive --group General --key View`
   prints `wholeEarth` (or nothing, which means the default).
4. Expected: the page loads without errors (`journalctl --user -b | grep -i earthlive` shows no QML
   warning from `config.qml` or `contents/ui/settings/`).

## 3. The info line on the desktop

1. Switch **Show the info line** on and apply.
2. Expected: bottom left, 32 px from the left and 28 px from the bottom edge (logical pixels), the
   line `<place>  ·  <date and time>  ·  Sun overhead at …` in the formats of **System Settings →
   Region & Language**; it changes exactly when the clock's minute changes; on the portrait screen it
   stays inside the screen and wraps upwards if it is wider than the screen.
3. With the frame counter on ([measurement.md](measurement.md#check-the-frame-counter)), a still
   camera (Whole Earth, Stay above your place) logs `updates_pm` of 3 on a 3840×2160 screen with the
   line on (2.9 with it off), see [pacing.md](pacing.md#info-line).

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
   wrapped in `⟦ ⟧`.
3. Remove the copy in `~/.local/share/locale` and repeat step 2: expected the same, because
   plasmashell registers the package's `contents/locale/` (if the page opened before the wallpaper was
   loaded shows English texts, note it).
4. Lock screen and System Settings with only the package copy, then with the user copy: start
   `LANGUAGE=de systemsettings kcm_screenlocker` and lock the session after
   `systemctl --user set-environment LANGUAGE=de`. Expected: with the user copy both show `⟦ ⟧`
   texts; record whether they do with only the package copy.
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
