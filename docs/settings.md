# Settings

What each setting of Earth Live does, its default and what it costs. The same settings page appears
in two places:

- on the desktop: right-click the desktop → **Desktop and Wallpaper** → Wallpaper type **Earth
  Live**; changes take effect with **Apply** or **OK**;
- on the lock screen: **System Settings → Screen Locking → Configure Appearance…** → Wallpaper
  type **Earth Live**; changes are kept when you press **Apply**, and **Defaults** restores the
  defaults below.

Desktop and lock screen keep separate settings. The page itself makes no network request.

Files: `package/contents/ui/config.qml` (the page), `package/contents/ui/settings/*.qml` (one file
per section), `package/contents/ui/settingslogic.mjs` (what each control writes),
`package/contents/config/main.xml` (the configuration entries).

## Costs at a glance

Earth Live redraws only when the picture has moved by one pixel, and draws nothing while the
wallpaper is covered or paused ([pacing.md](pacing.md)). Redraws per minute for each view, motion and
screen are computed in [pacing.md](pacing.md#redraw-interval); for the default (Whole Earth, stay
above your place) they are 1.46 on a 1920×1080 screen and 2.92 on a 3840×2160 screen by day. While
the view is dark the night sky's stars set the pace in most views: 9.30 on 1920×1080 and 18.60 on
3840×2160 ([pacing.md](pacing.md#the-schedulers-sky-term)). Settings that change the cost:

| Setting | Effect on the cost |
|---|---|
| View | Closer views move faster across the screen and redraw more often (Close-up on 3840×2160: 17.46 per minute standing still, Horizon 55.95). |
| Motion | Orbit redraws far more often than the other two (Whole Earth on 3840×2160: 280.48 per minute). |
| Orbit speed | Proportional to the speed until the frame-rate cap is reached. |
| Clouds | Live clouds make a few small requests a day ([clouds.md](clouds.md#requests-and-bytes-per-day)); no redraw unless a new map arrives. |
| Info line | At most one extra redraw per minute ([below](#info-line)). |
| Maximum quality | Raises the cap from 30 to 60 redraws per second during camera flights and fast motion; a still camera is unaffected ([below](#maximum-quality)). |

Changing a view, a fine-tuning value, the place or the motion makes the camera fly to the new
position; during the flight the wallpaper redraws at up to 30 frames per second (60 with maximum
quality) for a few seconds ([camera.md](camera.md#camera-flights)).

## View

| Control | Entry | Default |
|---|---|---|
| View: Whole Earth, Close-up, Horizon, Side View, Far Out | `View` | Whole Earth |
| Earth position: Left, Right (Side View only) | `SideViewLeft` | Right |
| Fine-tuning sliders: Zoom, Pitch, Heading, Rotation, Field of view, Horizontal, Vertical | `Zoom`, `Pitch`, `Heading`, `Tilt`, `Fov`, `ShiftX`, `ShiftY` | the view's own values |
| Reset to View | `FineTuned` | — |

The five views and their camera values are described in [renderer.md](renderer.md#camera). The
sliders always show the camera the wallpaper uses. Moving one fine-tunes the selected view: the first
move copies the view's seven values and switches fine-tuning on (`FineTuned`), so the other sliders
keep their positions; **Reset to View** switches it off again, and selecting a view does too. The
zoom slider is logarithmic (0.15× to 8×); the ranges are those of [camera.md](camera.md#configuration-entries).

## Place

| Control | Entry | Default |
|---|---|---|
| Active place | — | shows the place in use |
| Use the Default Place | `PlaceChosen` | — |
| Search | `PlaceChosen`, `PlaceName`, `PlaceLatitude`, `PlaceLongitude` | — |
| Quick places | the same | — |
| Latitude, Longitude, Use These Coordinates | the same | — |

With no place chosen (the default), the place is derived from the system without network or location
service: the most populous city of the system's time zone, else of its region, else Prague Castle
([place.md](place.md#default-place)). The active-place line says which source applies. Choosing a
place (by search, quick place or coordinates) sets it; **Use the Default Place** returns to the
derived one.

- **Search** finds cities of the bundled city list (27 610 cities, GeoNames) as you type, ignoring
  case and accents; at most eight results with country and coordinates. **Down** moves into the
  results, **Up**/**Down** move between them, **Return** chooses, **Escape** clears the search.
- **Quick places** are the eight regions of [decisions.md](decisions.md#your-place).
- **Latitude** and **Longitude** take numbers in your number format (decimal comma or point as your
  system uses); latitude −90 to 90 (north positive), longitude −180 to 180 (east positive). The
  button is available only when both are valid; otherwise a message names the invalid field.

The city list (`package/contents/data/cities.mjs`, 961 593 bytes) is imported only by the Place
section, so it is loaded only when the page opens, never by the wallpaper. The search index is built
on the first query and released with the page. The parsed module itself stays in the engine of the
process that showed the page (plasmashell or System Settings) after the page closes: Qt keeps every
loaded ES module in the engine's compilation-unit table and removes units nothing else references
only in `QQmlEngine::trimComponentCache()` or `clearComponentCache()`, or with the engine
(qtdeclarative `src/qml/jsruntime/qv4engine.cpp`: `ExecutionEngine::moduleForUrl`,
`trimCompilationUnits`; `src/qml/qml/qqmlengine.cpp`: `QQmlEngine::trimComponentCache`).

## Motion

| Control | Entry | Default |
|---|---|---|
| Camera: Stay above your place, Orbit, Follow the Sun | `Motion` | Stay above your place |
| Speed (Orbit only) | `OrbitSpeed` | 0.4° per second (15 min per orbit) |
| Direction: Eastward, Westward (Orbit only) | `OrbitSpeed` (its sign) | Eastward |

- **Stay above your place:** the camera stays above your place – watch day turn into night there,
  live. The cheapest mode.
- **Orbit:** the camera slowly circles the Earth – day and night stay true to the real time. The
  speed slider is logarithmic from 0.02° to 3° per second and shows minutes per orbit.
- **Follow the Sun:** the line between day and night stays in view while the Earth turns beneath it
  in real time. Costs about the same as staying above your place.

## Clouds

| Control | Entry | Default |
|---|---|---|
| Clouds: Live, Built-in, Off | `Clouds` | Live |

- **Live:** today's clouds from [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps)
  (CC0 1.0), made from EUMETSAT satellite data. Live clouds contact `clouds.matteason.co.uk` a few
  times a day to check for a new cloud map and download it; requests, bytes and the back-off are in
  [clouds.md](clouds.md). The built-in map is shown until a live map has loaded.
- **Built-in:** a fixed cloud map shipped with the wallpaper; no network.
- **Off:** no clouds.

The section always shows the notice the live maps require, **Contains modified EUMETSAT data**, with
their source credit, whichever mode is selected. The lock screen blocks network access for the
wallpaper (kscreenlocker's greeter refuses every network request), so there the live mode shows the
built-in clouds.

## Display

### Info line

| Control | Entry | Default |
|---|---|---|
| Show the info line | `InfoLine` | off |

A line of text at the bottom left of the wallpaper, as in Earth Now: your place, the date and time to
the minute, where the Sun is overhead, and "Live clouds" while a live cloud map is shown, for example
`Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.0° N, 29.4° W`. Dates and numbers follow your
system's formats. On a narrow screen the line wraps upwards instead of being cut off.

Cost: the line changes once a minute, on the minute, in the same frame as a redraw of the globe, so
a still camera redraws at least once a minute and at every minute boundary: 2 instead of 1.46
redraws per minute on a 1920×1080 screen, 3 instead of 2.92 on a 3840×2160 screen
([pacing.md](pacing.md#info-line)). While the line is off, or the wallpaper is covered or paused, it
costs nothing: no timer runs for it and it is not even loaded.

### Maximum quality

| Control | Entry | Default |
|---|---|---|
| 60 frames per second during motion | `MaximumQuality` | off |

Up to 60 frames per second instead of 30 while the camera flies to a new view or place, or moves
faster than 30 one-pixel steps per second (a fast orbit, or an orbit in a close view: Horizon orbiting
at the default speed on a 3840×2160 screen draws 3600 instead of 1800 frames per minute). Uses more
power while that motion lasts. A still camera and slow motion are not affected.

## About

The credits (Earth Now by Henning Sobota, NASA imagery, three.js textures, GeoNames), the "not
affiliated" statement and the licence, as in [`CREDITS.md`](../CREDITS.md), with links that open in
the browser when clicked.

| Control | Entry | Default |
|---|---|---|
| Frame counter: Log frames per minute to the system journal | `DebugFrameCounter` | off |

The frame counter writes one line per minute to the journal for measuring the cost
([pacing.md](pacing.md#frame-counter), [measurement.md](measurement.md)); it costs nothing while off.

## Entries without a control of their own

- `FineTuned` is written by the fine-tuning sliders (on), **Reset to View** and the view buttons (off).
- `PlaceChosen` is written by the search, the quick places and the coordinates (on) and by **Use the
  Default Place** (off); `PlaceName`, `PlaceLatitude` and `PlaceLongitude` are written together with
  it.
- `NightSky` (the stars and the Milky Way around the Earth, on by default,
  [renderer.md](renderer.md#night-sky)) has no control yet: the page keeps its value, and **Defaults**
  sets it back to on. It can be switched off through the configuration
  ([camera.md](camera.md#configuration-entries)); off, the wallpaper draws and redraws as without the
  night sky.
- `SkyLabels` (the constellation figures with their names, and the nebulae, star clusters and galaxies
  marked with their symbols and names, off by default,
  [renderer.md](renderer.md#constellations-and-deep-sky-objects)) has no control yet: the page keeps
  its value, and **Defaults** sets it back to off. It can be switched on through the configuration;
  it shows only while the night sky is on, and while it is off nothing of it is loaded, drawn or
  computed.

Every entry of `main.xml` has a property on the page, and the page offers nothing the wallpaper does
not read.

## Languages

The page, the info line and the night sky's names are in English (the constellation names in Latin);
every text is translatable without code changes, the constellation names and the deep-sky objects'
common names included; designations such as M57 stay as they are
([development.md](development.md#translations)).
