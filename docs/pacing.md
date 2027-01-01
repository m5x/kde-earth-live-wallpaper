# Frame pacing and pause

Earth Live draws a new frame only when the picture has moved by one device pixel, at most
`maxFps` times per second and at least once per `maxIntervalMs`. While it is paused it makes no update
and requests no redraw; the pause itself and a map that arrives can still cost a frame each that repeats the picture
([Pause](#pause)). Three files implement this:

- `package/contents/ui/pacing.mjs`: pure functions and constants (motion modes, the redraw interval,
  the sky's pacing model, the solar eclipse's and the space station's pacing terms, the ISS views' rule, the pause predicate). No clock reads, no state; Node tests it directly.
- `package/contents/ui/RedrawScheduler.qml`: the scheduler. It is the only reader of the clock and
  the only source of the renderer's time and camera inputs; it also runs the camera flights
  (`package/contents/ui/flight.mjs`, [camera.md](camera.md#camera-flights)).
- `package/contents/ui/EarthView.qml`: the public API (below); the renderer
  ([renderer.md](renderer.md)) reads the scheduler's `timeMs` and `camera`.

Each `EarthView` instance (one per screen on the desktop, one per screen on the lock screen)
schedules itself from the wall clock. Their schedulers share nothing and never wake each other; the
cloud layers of one engine share the live-cloud checks ([clouds.md](clouds.md)), and a new cloud map
redraws once each view that shows it.

The rules are ported from Earth Now's loop (`reference/earth-now/web/index.html`: `desiredFps`,
`schedule`, `frame`, `targetLon`, `targetLat`), with four deliberate differences:

- **Wall-clock motion.** The camera longitude is a function of the instant, never a sum of
  per-frame steps (upstream adds `speed · dt` every frame), so the picture is right after any pause.
- **No 0.2 fps floor.** Upstream draws at least every 5 s. Here a still camera redraws when the
  terminator has moved one pixel; `maxIntervalMs` bounds how stale the picture can get.
- **Shorter side.** The globe's pixel radius is `zoom` times half of the shorter side, as the camera
  model sizes the globe (`frameGeometry` in `camera.mjs`), instead of upstream's `innerHeight`. A
  portrait and a landscape screen of the same size pace identically.
- **Default motion `fixed`** (stay above the place); upstream's default is `orbit`.

## Public API

| `EarthView` property | Default | Meaning |
|---|---|---|
| `motion` | `"fixed"` | `fixed`, `orbit` or `sun`; any other value acts as `fixed`. |
| `orbitSpeed` | 0.4 | Orbit speed, degrees of longitude per second; positive moves east. |
| `sunOffset` | −55 | `sun` mode: camera longitude relative to the sub-solar point, degrees east. |
| `maxFps` | 30 | Upper bound of the redraw rate; 60 with the "maximum quality" setting. |
| `maxIntervalMs` | 60000 | Longest time between two redraws. |
| `clockStart` | NaN | Instant (ms since the Unix epoch) the clock shows when it (re)starts; NaN = now. |
| `timeScale` | 1 | Simulated seconds per real second; 0 freezes the clock. |
| `pixelWidth`, `pixelHeight` | `width`, `height` × `Screen.devicePixelRatio` | Size in device pixels used for pacing and for choosing the [detail window](#the-detail-window). |
| `pauseRequested` | false | Explicit pause (wrapper, tests). |
| `paused`, `pauseReasons` | — | Read-only: whether the view is paused and why. |
| `debugFrameCounter` | false | Logs frames per minute to the journal. |
| `debugLogPeriodMs` | 60000 | Period of the frame-counter log line. |
| `boost(durationMs)` | — | Transition hook (below). |
| `flying`, `flightDurationMs` | — | Read-only: whether a camera flight is in progress, and the duration of the current or last flight in real ms (0 before the first) ([camera.md](camera.md#camera-flights)). |
| `cloudMode` | `"live"` | `live`, `bundled` or `off` ([clouds.md](clouds.md)). |
| `fineClouds` | true | Whether a view above zoom 1 shows the finest live cloud map; `false` keeps every view to the smaller one ([clouds.md](clouds.md#the-switch-of-the-finest-map)). A change asks for one update. The wallpaper passes its `FineClouds` entry (on by default). |
| `minuteTicks` | false | The info line's minute ticks: a redraw at least on every minute boundary of the clock ([below](#info-line)). |
| `minuteMs` | — | Read-only: the start of the minute of the instant shown (ms since the Unix epoch), written by each update while `minuteTicks` is true; NaN otherwise. |
| `nightSky` | true | The night sky ([renderer.md](renderer.md#night-sky)); while it is on and the view is dark, the stars' motion enters the redraw interval ([below](#the-schedulers-sky-term)), and while it is on and the view is not dark, the Moon's motion does while the Moon is in frame ([below](#the-moons-day-term)). Off, the view draws and redraws as without it. |
| `skyMoonMap` | `contents/textures/moon-sky.jpg` | Test input: the Moon map of the night sky ([renderer.md](renderer.md#the-moon-and-the-planets)); the wallpaper leaves it at its default. |
| `solarEclipse` | true | Test input: the solar eclipse ([renderer.md](renderer.md#solar-eclipse)); while it is on, the shadow is drawn during an eclipse and its motion enters the redraw interval while it is in frame ([below](#solar-eclipse)). Off, the view draws and redraws exactly as without the eclipse. The wallpaper leaves it on. |
| `lunarEclipse` | true | Test input: the lunar eclipse ([renderer.md](renderer.md#lunar-eclipse)); while it is on, the Moon of the night sky and of the Earth & Moon view shows the Earth's shadow during an eclipse. Off, both Moons are drawn without the eclipse term. The wallpaper leaves it on. |
| `earthMoon` | — | Read-only: `view` is `earthMoon`, the [Earth & Moon view](#the-earth--moon-view), which places its own camera and paces at its own image speed. |
| `issView` | — | Read-only: `view` when it is `issChase` or `issAbove` and the Earth is shown, else `""`: the [ISS views](#the-iss-views), which place their own cameras and pace by the ground. |
| `shownIssView` | — | Read-only: the ISS view drawn, as of the last scheduler update; `""` for none. |
| `body` | `"earth"` | The body shown: `earth` or one of `moon`, `mercury`, `venus`, `mars`, `jupiter`, `saturn`, `uranus`, `neptune`, `sun` (any other value acts as `earth`); another body's rotation and sub-solar point drive the motion and the redraw interval ([below](#other-bodies)), and its zoom is multiplied by its fit; the Sun's granulation drives its interval ([below](#the-sun)). A change is a cut ([camera.md](camera.md#when-there-is-no-flight)). |
| `sunImage`, `sunImageDisc` | `""`, radius 0 | Test inputs (the next task's): a picture of the Sun's disc and the disc in it ([renderer.md](renderer.md#the-sun)); while it is drawn the granulation's term is off. The wallpaper leaves them empty. |
| `auroras` | false | NOAA's aurora forecast ([aurora-data.md](aurora-data.md)): with the Earth shown, the grid is fetched and its picture committed by the scheduler's updates, and the globe draws the auroras from it ([renderer.md](renderer.md#auroras)). A new grid and its removal for staleness cost one update each; the forecast adds no term to the redraw interval. The wallpaper passes its `Auroras` entry (on by default). |
| `auroraUrl`, `auroraGridImage`, `auroraCheckOffsetMs`, `auroraRequestTimeoutMs` | NOAA's URL, `""`, NaN, NaN | Test inputs: the forecast's URL, a local grid picture in place of the forecast, the check offset within each window and the request time limit ([aurora-data.md](aurora-data.md#tests)); the wallpaper leaves them at their defaults. |
| `auroraGridShown`, `auroraCapBound`, `auroraObservationMs`, `auroraGridSource` | — | Read-only, changed only by the scheduler's updates: whether a grid is committed, its cap bound, its Observation Time and the committed picture's URL. |
| `iss`, `issWanted` | false, `issView !== ""` | The orbit of the ISS ([iss-data.md](iss-data.md)): with the Earth shown and either of them on, the station's elements are fetched from CelesTrak and committed by the scheduler's updates. `iss` is the station in the Earth's views: its marker with the label "ISS" ([renderer.md](renderer.md#the-space-stations-marker-label-and-path)), whose motion enters the redraw interval ([below](#the-iss-markers-term)). `issWanted` is a view that needs its orbit whatever `iss` says, by default an ISS view; alone it draws nothing and adds no term. A new set costs one update. The wallpaper passes its `Iss` entry (on by default) as `iss` and leaves `issWanted` at its default. |
| `issPath` | true | The station's path, drawn with the marker while `iss` is on, and in the view `issAbove` whatever `iss` says; never in `issChase`. It adds no term to the redraw interval. The wallpaper passes its `IssPath` entry (on by default). |
| `issUrl` | CelesTrak's URL | The elements' URL; tests point it at 127.0.0.1 (`WallpaperView.issUrl` forwards one), the wallpaper leaves it at its default. |
| `issStore` | null | Where the last orbit is kept between two starts ([iss-data.md](iss-data.md#the-record)): an object with `load()` and `save(text)`, `null` for nowhere. It is read only while the orbit is wanted and written only while the view is not paused; neither asks for an update or a frame. The wallpaper passes its `IssStore` when `WallpaperView.issStoreFile` names a file. |
| `issElementsOverride`, `issCheckOffsetMs`, `issRequestTimeoutMs` | null, NaN, NaN | Test inputs: elements used instead of a request, the offset of the request within each 12-hour window and the request time limit ([iss-data.md](iss-data.md#tests)); the wallpaper leaves them at their defaults. |
| `issElements` | — | Read-only, changed only by the scheduler's updates: the station's elements, `null` while none are held, with another body and with `iss` and `issWanted` off. |
| `issLive` | — | Read-only, changed only by the scheduler's updates: whether the ISS view drawn flies the live elements; false on the fallback orbit, while the view waits for an orbit and outside the ISS views ([camera.md](camera.md#the-iss-views)). |
| `issPass` | — | Read-only, changed only by the scheduler's updates: the station's next visible pass over the place, `{ startMs, endMs, maxElevation }` (Unix ms, degrees), or `null` when none starts within 3 days. Set only while `minuteTicks` and `iss` are on, the Earth is shown and the live elements are at most 14 days old; `null` otherwise. The search for it asks for no update ([below](#info-line)). |
| `issPassSearchCount` | — | Read-only, for tests: how many searches for a pass have run. |
| `effectiveBody`, `shownBody`, `bodySwitchPending` | — | Read-only: the body the input names (unknown → `earth`), the body drawn as of the last scheduler update, and whether a [body switch](renderer.md#other-bodies) is waiting for its frame without a globe. |
| `dayMap`, `nightMap`, `normalSpecularMap`, `bodyMapBase` | the shipped files, `contents/textures/planets/` | Test inputs: the Earth's three maps and the directory of the body maps (ending in `/`); the wallpaper leaves them at their defaults. |
| `coarseReliefMap` | the shipped small relief picture; `normalSpecularMap` when that is another file than the shipped one | Test input: the relief and water map held in place of `normalSpecularMap` beside detail tiles ([below](#the-detail-window)). A change of either URL releases both pictures and loads the one wanted. |
| `detailTiles`, `detailTileBase` | false, `""` | The detail tiles of close views ([renderer.md](renderer.md#the-detail-window)): whether they are wanted, and their folder's URL, ending in `/`. Each change asks for one update, which takes it over and tries a folder that could not be used again ([below](#the-detail-window)). The wallpaper sets them with `DetailTiles` and the folder of the installed detail pack ([settings.md](settings.md#map-detail)). |
| `detailShown`, `detailWindow` | — | Read-only, changed only by the scheduler's updates: whether a complete window is drawn, and the tiles drawn as west column, width in columns, north row and 1, or all 0. |
| `skyLabels` | false | The constellation figures, names and deep-sky objects, drawn while the night sky is on ([renderer.md](renderer.md#constellations-and-deep-sky-objects)); laid out once per scheduler update, with no update of their own beyond the switch and their line table loading. Off, nothing of them exists. |

`clockStart`, `timeScale`, the `pixelWidth`/`pixelHeight` override, `solarEclipse`, `lunarEclipse`,
`skyMoonMap`, `dayMap`, `nightMap`, `normalSpecularMap`, `bodyMapBase`, `sunImage`, `sunImageDisc`,
`auroraUrl`, `auroraGridImage`, `auroraCheckOffsetMs`, `auroraRequestTimeoutMs`, `issUrl`,
`issElementsOverride`, `issCheckOffsetMs`, `issRequestTimeoutMs` and `debugLogPeriodMs` exist
for tests; the wallpaper leaves them at their defaults. The scheduler has one test input more, `systemClockOffsetMs`
([Clock](#clock)), which `EarthView` does not pass on. The wallpaper entry point (`main.qml`) hands its
configuration (`contents/config/main.xml`, group `General`) and the file that keeps the orbit of the ISS to
`WallpaperView.qml`, which sets the
body (with `Body`), the view, the camera parameters, the place (for another body its place of
`BodyPlaces`, else its first place), `motion`, `bandAnimation` (with `BandAnimation`), `orbitSpeed`,
`cloudMode` (with `Clouds`), `fineClouds` (with `FineClouds`), `maxFps` (60 with `MaximumQuality`, otherwise 30), `minuteTicks` (with `InfoLine`),
`nightSky` (with `NightSky`), `skyLabels` (with `SkyLabels`), `sunLiveImage` and `sunCheckIntervalMin`
(with `SunLiveImage` and `SunCheckInterval`), `auroras` (with `Auroras`), `detailTiles` and `detailTileBase` (with `DetailTiles`) and `debugFrameCounter` from it
([camera.md](camera.md#configuration-entries)); the settings page writes these entries
([settings.md](settings.md)).

The scheduler's read-only state, used by the tests and the frame counter: `timeMs`, `camera`,
`minuteMs`,
`intervalMs` (last computed interval), `timerRunning`, `timerIntervalMs`, `boosting`,
`framesPerMinute`, `counterRunning`, `updateCount`, `orbitOriginMs`, `orbitBaseLon`, and for camera
flights `flying`, `flightDurationMs`, `flightStartReal` (real ms since the Unix epoch) and
`targetCamera` (the safe target camera of the last update), and for [the Moon's day
term](#the-moons-day-term) `moonPxPerSec` (the Moon's image speed as of the last update, device
pixels per simulated second; 0 when the term was not evaluated or the Moon is not in frame and
visible) and `moonTermCount` (how often the term has been evaluated), for [the ISS marker's
term](#the-iss-markers-term) `issPxPerSec` (the marker's image speed as of the last update, device pixels
per simulated second; 0 when the term was not evaluated or needed no speed, or the marker is not shown)
and `issTermCount` (how often the term has been evaluated), `earthMoonActive` (the
scheduler's `earthMoon` input as of the last update), for the [ISS views](#the-iss-views) `shownIssView` (its
`issView` input as of the last update) and `issViewTermCount` (how often the ground's speed has been
evaluated), `ownCamera` (the view places its own camera), `shownMotion` (the effective motion as of the last update),
`shownOrbitSpeed` (the safe orbit speed, whatever the motion) and `effectiveBody` (its `body` input, unknown →
`earth`).

`pacing.mjs` exports, besides the globe's functions, the minute boundaries of the [info line](#info-line)
(`MINUTE_MS`, `minuteFloor`, `msToNextMinute`, `framesPerMinuteWithMinuteTicks`, `EARLY_FIRING`,
`earlyFiringWaitMs`), the sky section (`SKY_PACING`,
`skyEntersPacing`, `skyDegPerSec`, `skyPxPerRad`, `skyIntervalMs`, `redrawIntervalWithSkyMs`), the
Moon's day term (`MOON_PACING`, `moonEntersPacing`, `moonIntervalMs` and the optional `moon` argument
of `redrawIntervalWithSkyMs`), the eclipse section (`ECLIPSE_PACING`, `eclipsePxPerSec`,
`eclipseIntervalMs`), the Earth & Moon section (`EARTH_MOON_PACING`, `skyPxPerSecBetween`,
`earthMoonPxPerSec`, `earthMoonIntervalMs`), the bodies section (`SUBSOLAR_RATE_HALF_STEP_MS`,
`subsolarLonRateDegPerSec`, `subEarthLonRateDegPerSec`, `fromEarthRates`, `BODY_MOTIONS`,
`motionsFor`, `cameraLatAt` and the optional `body` and `timeMs` arguments of `motionDegPerSec`,
`redrawIntervalMs`, `skyDegPerSec`, `skyIntervalMs` and `redrawIntervalWithSkyMs`) and the band
term (`BAND_THRESHOLD_PX`, `bandPhase`, `bandRadPerSec`, `bandIntervalMs`) and the Sun section
(`SUN_MOTIONS`, `sunGranulationPxPerSec` and the optional `featurePxPerSec` argument of
`redrawIntervalMs` and `redrawIntervalWithSkyMs`) and the ISS section (`ISS_PACING`,
`issMarkerPxPerSec`, `issMarkerTerm`, `issMarkerIntervalMs`) and the section of the ISS views
(`ISS_VIEW_PACING`, `issViewPxPerSec`, `issViewIntervalMs`). The scheduler's `issOrbit` and
`issPixelScale` inputs, set by `EarthView`, are the orbit whose marker is drawn (`null` for none) and the
device pixels per logical pixel; `issView` and `issViewOrbit` are the ISS view chosen (`""` for none) and the
orbit it flies (`null` while there is none). Its `sunGranulation` input, set by
`EarthView` while the procedural disc is drawn, switches the Sun's granulation term.

## Clock

`now() = simStart + (systemNow() − realStart) · timeScale`, in ms since the Unix epoch. The clock
starts at `clockStart` (or the real time) when the scheduler starts and whenever `clockStart`
changes. A `timeScale` change re-bases it (`simStart` becomes the instant the clock shows, `realStart`
the real one), so the shown time continues without a jump. A start and a re-basing take both instants
from one read of the system clock, so none of them loses time: with `clockStart` NaN and a `timeScale`
that has been 1 since the start, `now()` is exactly the system clock. After a time at another scale the
clock keeps the offset it gained; setting `timeScale` back to 1 does not return it to the system
clock. After either re-basing the scheduler emits `clockRebased()`; the cloud layer re-evaluates its
live-cloud schedule on it. `RedrawScheduler.qml` is the only file in the package that reads the clock;
the cloud layer takes its time from `now()`.

`systemNow()` is the one function that reads the system clock: `Date.now()` plus `systemClockOffsetMs`, a
test input of the scheduler, 0 by default. Changing it is what a system clock that is set looks like to the scheduler:
every later reading has moved, and nothing announces it, so no update is posted and no timer re-armed.
([Tests](#the-tests): `tst_clockstep.qml`. Qt's QML engine locks `Date`, so a test cannot replace `Date.now()`, and a change of
`clockStart` or `timeScale` posts an update.) What the scheduler does then is in [Scheduling](#scheduling).

## Motion modes

`cameraLonAt` in `pacing.mjs`; the camera latitude (`cameraLatAt`) is the place's latitude in every
mode but `fromEarth` (upstream's `targetLat`), and the view parameters (zoom, pitch, heading, tilt,
fov, shift) are the user's.

- **`fixed`** (default): `lon = wrap180(placeLon)`. The camera stays above the place; the picture
  changes only because the Earth turns under the sunlight.
- **`orbit`**: `lon = wrap180(orbitBaseLon + orbitSpeed · (t − orbitOriginMs) / 1000)`. The orbit
  origin is set to (now, place longitude) when the scheduler starts, when `motion` becomes `orbit`
  and when the place changes; the camera then flies to the place and continues the orbit from there
  ([camera.md](camera.md#camera-flights)). When `orbitSpeed` changes, the origin is re-based to the
  current camera longitude, so the camera continues without a jump or a flight.
- **`sun`**: `lon = wrap180(subsolarLon(t) + sunOffset)` with `subsolarOfDate` from
  `astronomy.mjs`. With the default −55° the camera stands 55° west of the sub-solar point, so the
  day side and the terminator are both in view.

With [another body](#other-bodies) the same rules hold on that body: `fixed` stays above its place
([place.md](place.md#places-on-other-bodies)), `orbit` circles it at `orbitSpeed`, and `sun` follows
the body's sub-solar longitude (`bodylook.mjs` `bodyStateForMotion(body, "sun", t).sun.lon`, the state
at the instant), upstream's `targetLon` with `bodySun`. A fourth mode applies to another body only
(`pacing.mjs` `motionsFor`; `BODY_MOTIONS`):

- **`fromEarth`** (as seen from the Earth): `lon = wrap180(subEarthLon)`, `lat = subEarthLat`, the
  body's sub-Earth point with the light-time (`bodyStateForMotion(body, "fromEarth", t).earth`,
  upstream's `cfg.motion === 'earth'`); [camera.md](camera.md#as-seen-from-the-earth). With the
  Earth the scheduler's `effectiveMotion` is `fixed`, and the pure functions throw a `RangeError` for
  `fromEarth` with the Earth.

With [the Sun](#the-sun) only `fixed` and `orbit` apply (`SUN_MOTIONS`): `fixed` stands still in front
of its single place (0, 0), `orbit` circles it at `orbitSpeed`. A stored `sun` or `fromEarth` acts as
`fixed` (`config.mjs`; the scheduler's `effectiveMotion` resolves a test input the same way), and the
pure functions throw a `RangeError` for them with the Sun.

## Redraw interval

`redrawIntervalMs` in `pacing.mjs`:

- `radius = min(zoom, 12) · min(pixelWidth, pixelHeight) / 2 · (1 + 2 · sin(pitch))` device pixels.
  `zoom · min(W, H) / 2` is the globe's silhouette radius in the camera model; the pitch factor is
  upstream's allowance for the faster apparent motion of a tilted view's nearby surface, and the zoom
  clamp is upstream's.
- `degPerSec`: `orbit` → `|orbitSpeed|`; `sun` → `360 / 86164` (one sidereal day, upstream's
  `SIDEREAL_DEG_PER_SEC`); `fixed` → `360 / 86400` (the terminator's speed over the surface, one
  solar day).
- `pxPerRealSec = degPerSec · π/180 · radius · |timeScale|`; the raw interval is
  `1000 / pxPerRealSec` ms (infinite when nothing moves).
- The interval is the raw one clamped to `[1000 / maxFps, maxIntervalMs]`.

Computed with `pacing.mjs` for the Whole Earth view (zoom 0.62, pitch 0), the defaults and a device
pixel ratio of 1, by day and without [the space station](#the-iss-markers-term) in view:

| Screen | Radius (px) | `orbit` | `fixed` | `sun` |
|---|---|---|---|---|
| 1920×1080 | 334.8 | 427.8 ms, 140.24 fpm | 41.07 s, 1.461 fpm | 40.96 s, 1.465 fpm |
| 2560×1440 | 446.4 | 320.9 ms, 186.99 fpm | 30.80 s, 1.948 fpm | 30.72 s, 1.953 fpm |
| 3840×2160 | 669.6 | 213.9 ms, 280.48 fpm | 20.54 s, 2.922 fpm | 20.48 s, 2.930 fpm |
| 2160×3840 | 669.6 | 213.9 ms, 280.48 fpm | 20.54 s, 2.922 fpm | 20.48 s, 2.930 fpm |

fpm = frames per minute. The computed rates in all tables of this document are 60000 / interval in ms. That is an
upper bound: each update adds its own duration to the period, so the real rate approaches the computed one where the
interval is long against an update of a few milliseconds ([Scheduling](#scheduling)).

Other views at 3840×2160: Close-up (zoom 2.2, pitch 20) 35.8 ms /
3436.6 ms / 3427.3 ms (orbit / fixed / sun); Horizon (zoom 4.2, pitch 66) reaches the 30 fps cap in
`orbit` and takes 1072.3 ms in `fixed`; Far Out (zoom 0.3) 442.1 ms / 42 441.3 ms / 42 325.4 ms.
No default view reaches `maxIntervalMs` at these sizes; a frozen clock (`timeScale` 0) or a still
orbit (`orbitSpeed` 0) waits exactly `maxIntervalMs`. Another body's `degPerSec`, `fromEarth`
included, is in [Other bodies](#other-bodies); with the band animation on, Jupiter and Saturn add the
[band term](#band-term); the Sun's granulation enters as a feature's image speed
([The Sun](#the-sun)): the interval is then `1000 / (max(degPerSec · π/180 · radius,
featurePxPerSec) · |timeScale|)`, clamped the same way.

## Sky motion

The sky's pacing model, in the sky section of `pacing.mjs`. A star stands over the Earth-fixed
longitude `RA − GMST` (`package/contents/ui/sky.mjs`, [development.md](development.md#sky-module)),
so the sky turns about the Earth's axis against the camera. `RedrawScheduler.qml` arms its timer
with `redrawIntervalMs` (the globe, above) while the night sky is off and with
`redrawIntervalWithSkyMs` while it is on ([below](#the-schedulers-sky-term)). With [the Sun](#the-sun)
shown the sky is never dark (`sky.mjs` `exposureAt(…, "sun")`, upstream's `cd = 1`), so its term never
enters.

### Angular speed

`skyDegPerSec({ motion, speed })` is `|d(star Earth-fixed longitude − camera longitude) / dt|`, in
degrees per second of simulated time:

| Motion | Formula | Speed | One turn |
|---|---|---|---|
| `fixed` | `GMST_DEG_PER_SEC = GMST_HOURS_PER_DAY · 15 / 86400` (the GMST rate of `astronomy.mjs`) | 0.0041781 °/s (360.9856 °/day) | 23.934 h |
| `orbit` | `abs(speed + GMST_DEG_PER_SEC)`: a positive speed moves the camera east while the stars' Earth-fixed longitude decreases | 0.4041781 °/s at the default 0.4 | 14.85 min |
| `sun` | `SUN_RA_MAX_DEG_PER_SEC = 1.111 / 86400`: the camera follows the Sun, so the sky moves at the Sun's rate in right ascension | 1.111 °/day | 324.0 days |

The `sun` value is an upper bound: under `subsolarOfDate` the Sun's rate in right ascension reaches
at most 1.1101 °/day (every hour of 2000, 2026 and 2050), and the bound is that maximum rounded up
at the fourth significant digit.

With [another body](#other-bodies) the stars keep the Earth's orientation (their Earth-fixed
longitude decreases at the GMST rate) while the camera stands on the body: `fixed` and `orbit` are as
above, and in `sun`, where the camera follows the body's sub-solar longitude, the speed is
`|GMST_DEG_PER_SEC + subsolarLonRateDegPerSec(body, t)|`, for Jupiter 0.005897 °/s (509.5 °/day) at
2026-01-15 12:00 UTC. In `fromEarth`, where the camera follows the sub-Earth longitude, it is
`|GMST_DEG_PER_SEC + subEarthLonRateDegPerSec(body, t)|`, for Jupiter 0.005899 °/s (509.7 °/day) at
that instant. The dark test that gates the term (`sky.mjs` `exposureAt(lat, lon, t, body, lightTime)`)
uses the body's Sun of the motion's state, with the light-time in `fromEarth`.

### Image speed

`skyPxPerRad({ camera, pixelWidth, pixelHeight })` is the speed, in device pixels per second, of the
fastest sky point in the frame when the sky turns at 1 rad/s about the Earth's axis. `camera` is a
`camera.mjs` parameter object (`lat`, `lon`, `zoom`, `pitch`, `heading`, `tilt`, `fov`, `shiftX`,
`shiftY`). The value is the largest analytic image velocity at nine samples: the frame's corners, the
midpoints of its edges and its centre. It depends on the camera's latitude and the view, not on the
longitude, and scales with the screen size. At the fallback place (50.09° N, 14.40° E):

| View | Focal length (px) | 3840×2160 (px/rad) | 2160×3840 (px/rad) |
|---|---|---|---|
| Whole Earth, Far Out | 4030.6 | 4251.9 | 4276.5 |
| Close-up | 4030.6 | 5022.8 | 4890.0 |
| Horizon | 2316.1 | 4067.9 | 3286.9 |
| Side View (both) | 4030.6 | 5195.6 | 4845.5 |

The Earth's occlusion is ignored, so the value is never below the fastest visible sky point; where
the fastest frame point lies behind the Earth it over-estimates. Against a dense pixel grid it
matches the fastest frame point, and exceeds the fastest visible one by up to 18.1 % at the
fallback place (Horizon, 2160×3840) and by up to 78.8 % over the latitudes 50.09°, 0° and −33.87°
(Horizon, 2160×3840, at the equator; Close-up 2160×3840 at −33.87°: 63.8 %). In Whole Earth, Far
Out and Side View the two agree at these places. The over-estimate only shortens the interval.

### Interval and rule

`skyIntervalMs` is the real time until the fastest sky point has moved `thresholdPx` device pixels:
`1000 · thresholdPx / (skyDegPerSec · π/180 · skyPxPerRad · |timeScale|)` ms, infinite when nothing
moves, clamped to `[1000 / maxFps, maxIntervalMs]` like the globe's interval.

The rule lives in one constant, `SKY_PACING = { darkAbove: 0.01, thresholdPx: 1 }`: the sky's motion
enters the one-pixel rule while `dark > darkAbove`, where `dark` is upstream's darkness at the point
under the camera (`sky.mjs` `exposure`), and a sky point then moves at most `thresholdPx` device
pixels between redraws. `skyEntersPacing(dark)` applies the gate, and
`redrawIntervalWithSkyMs({ …, camera, dark })` is the interval a scheduler arms: the globe's
`redrawIntervalMs` (from `camera.zoom` and `camera.pitch`) while the sky does not enter, otherwise
the shorter of the globe's and the sky's interval. The rule is confirmed in
[decisions.md](decisions.md) ("Night sky") and is to be confirmed by measurement on real hardware.
Its variants are expressed by `SKY_PACING` alone: `darkAbove: -Infinity` counts the sky always (the
strict rule), `darkAbove: Infinity` never (upstream, whose `desiredFps` has no sky term), and
`thresholdPx: 2` is a coarser threshold. Each function also takes an optional `rule` argument of the
same shape, for tests and the measurement.

### Rates with the sky

Computed with `pacing.mjs` without the space station in view, at the fallback place, the default orbit speed 0.4 and
sun offset −55, `maxFps` 30, `maxIntervalMs` 60000 and real time. Frames per minute by day (`dark ≤ 0.01`, the globe's
rate) and while dark, with the dark interval:

| View | Screen | `fixed` day | `fixed` dark | `orbit` day | `orbit` dark | `sun` (day and dark) |
|---|---|---|---|---|---|---|
| Whole Earth | 3840×2160 | 2.92 | 18.60 (3.225 s) | 280.48 | 1799.62 (33.34 ms) | 2.93 |
| Whole Earth | 2160×3840 | 2.92 | 18.71 (3.207 s) | 280.48 | 1800 (cap) | 2.93 |
| Close-up | 3840×2160 | 17.46 | 21.98 (2.730 s) | 1676.05 | 1800 (cap) | 17.51 |
| Close-up | 2160×3840 | 17.46 | 21.39 (2.804 s) | 1676.05 | 1800 (cap) | 17.51 |
| Horizon | 3840×2160 | 55.95 | 55.95 | 1800 (cap) | 1800 (cap) | 56.11 |
| Horizon | 2160×3840 | 55.95 | 55.95 | 1800 (cap) | 1800 (cap) | 56.11 |
| Side View (both) | 3840×2160 | 5.89 | 22.73 (2.639 s) | 565.49 | 1800 (cap) | 5.91 |
| Side View (both) | 2160×3840 | 5.89 | 21.20 (2.830 s) | 565.49 | 1800 (cap) | 5.91 |
| Far Out | 3840×2160 | 1.41 | 18.60 (3.225 s) | 135.72 | 1799.62 (33.34 ms) | 1.42 |
| Far Out | 2160×3840 | 1.41 | 18.71 (3.207 s) | 135.72 | 1800 (cap) | 1.42 |

In Horizon the globe is faster than the sky (sky interval 3.371 s and 4.172 s in `fixed`), and in
`sun` the sky's interval reaches `maxIntervalMs`, so the sky never changes those rates. At `maxFps`
60 only `orbit` rows change: Horizon reaches 3600 by day and while dark, and while dark Close-up
makes 2125.93 (3840×2160) and 2069.70 (2160×3840), Side View 2199.07 and 2050.89, Whole Earth and
Far Out at 2160×3840 1810.06; Whole Earth and Far Out at 3840×2160 stay at 1799.62.

Over whole days without the space station ([with it](#rates-with-the-marker)), with `dark` from `sky.mjs` `exposureAt`
at the camera's place every 10 s, Whole Earth at 3840×2160 averages 9.83 frames per minute in `fixed` over the UTC
days of 2026-03-20, 2026-06-21, 2026-09-23 and 2026-12-21 (6.92 on the June solstice, 9.95 and 9.96 at the equinoxes,
12.49 on the December solstice), against 2.92 without the sky; `dark > 0.01` holds for 44.1 % of those days (25.5 % to
61.0 %). In `orbit` the average is 949.98 against 280.48.

### The scheduler's sky term

`RedrawScheduler.qml` has a `nightSky` input, which `EarthView` passes through. After each update,
`computeInterval` takes the interval as follows:

- With `nightSky` false (and before the first update) it is `redrawIntervalMs`, exactly as without
  the night sky.
- With `nightSky` true it is `redrawIntervalWithSkyMs` for that update's instant and target camera:
  `dark` comes from `sky.mjs` `exposureAt` at the target camera's latitude and longitude, so the sky
  term counts only while `dark > SKY_PACING.darkAbove` (0.01) there, and the interval is then the
  shorter of the globe's and the sky's.

The scheduler remains the only clock reader; the night-sky items own no timer and change only on
its updates ([renderer.md](renderer.md#night-sky)). Because the interval is evaluated at each update,
the sky term starts at the first update after the view has become dark and stops at the first update
after it has become light, at most one interval late: in Whole Earth at 3840×2160 in `fixed` the
globe interval of 20.5 s is the longest wait before the sky term starts. A change of `nightSky`
calls `boost(0)`, so the new interval applies at once.

Measured as the pacing tests measure (`tests/pacing/tst_skypacing.qml`, at the fallback place in
deep night on 2024-12-21 23:00 UTC, the time warp making each interval 100 ms): every view in
`fixed` at 3840×2160 and 2160×3840, Whole Earth and Horizon in `orbit` and Whole Earth in `sun`
with offset 180 each made 20 updates with 19 or 20 frames in 1964 to 1970 ms on the development host, against the rule's
2000 ms; the first of them can come before a whole interval has passed. The updates therefore come at the rule's
interval, and at real time, where it is seconds long in `fixed`, the real rate is the computed one (for example
18.603 frames per minute in Whole Earth `fixed` at 3840×2160); in `orbit` at night, with 33 ms, it stays below by the
update's [own duration](#scheduling). The sky term binds in Whole Earth, Close-up, Side View and Far Out in `fixed` and in
Whole Earth in `orbit`; the globe binds in Horizon and in `sun`. By day (2024-06-20 11:00 UTC) and
with the night sky off the interval equals the globe's, and the 20 updates came at it.

### The Moon's day term

The Moon of the night sky ([renderer.md](renderer.md#the-moon-and-the-planets)) is drawn by day
too. In a dark view the sky term, which is faster than the Moon against every camera (stars 0.179 to
0.475 px/s at 3840×2160 in `fixed`, the Moon at most 0.436 px/s), covers it; by day the Moon's motion
enters the one-pixel rule while it is in frame ([decisions.md](decisions.md#planets-and-moon)).

**Rule** (`pacing.mjs`, the one place that holds it): `MOON_PACING = { thresholdPx: 1, stepMs: 60000 }`.
`moonEntersPacing({ nightSky, inFrame, visible, dark })` is true while the night sky is on, the Moon
is in frame and visible (any part of its disc not hidden by the Earth) and the view is not dark
(`skyEntersPacing(dark)` false: `dark` at most 0.01). The Moon's speed is `skybodies.mjs`
`moonImageSpeed`: the distance in device pixels between the Moon's projected centres at the instant,
seen with the camera of the instant, and `stepMs` later, seen with the camera of that later instant
(so the camera's own motion in `orbit` and `sun` counts), per simulated second. `moonIntervalMs` is
`1000 · thresholdPx / (speed · |timeScale|)`, clamped to `[1000 / maxFps, maxIntervalMs]`.
`redrawIntervalWithSkyMs` takes the optional `moon: { nightSky, inFrame, visible, pxPerSec }`: while
`moonEntersPacing` holds the interval is the shorter of the globe's and the Moon's; without `moon`, or
while it does not hold, it is exactly the interval without it.

**In the scheduler:** with `nightSky` true, after `dark` has been computed for the update's instant
and target camera, and only when the view is not dark, `computeInterval` evaluates `moonImageSpeed`
for the target camera and the target camera 60 s later and passes it as `moon` (0.14 ms per update on
the development computer). The term is combined with the [eclipse term](#the-schedulers-eclipse-term)
by the same `min()`. It starts at the first update after the Moon has entered the frame by day and
stops at the first update after it has left it or the view has become dark, at most one interval
late (the globe's 20.5 s in Whole Earth at 3840×2160 in `fixed`). While paused no update runs, so the
term is not evaluated and the Moon makes no frame; with `nightSky` false it is never evaluated.

**Rates** (`pacing.mjs` at real time, `fixed`, 3840×2160 and 2160×3840; the month of January 2026 every
10 minutes at Prague Castle, 0° N 0° E and Sydney, frames per minute while the term applies):

| View | Globe alone | With the Moon in frame by day | The Moon binds |
|---|---|---|---|
| Whole Earth | 2.92 | 13.69 to 20.15 (18.20 in portrait) | always |
| Close-up | 17.46 | 17.46 to 20.35 | at 36 % (landscape) and 50 % (portrait) of the instants |
| Horizon | 55.95 | 55.95 | never |
| Side View, mirrored | 5.89 | 15.50 to 26.15 | always |
| Far Out | 1.41 | 12.19 to 18.35 | always |

At the design's day instant (Whole Earth over 0° N 0° E, 2026-01-06 14:20 UTC) the rate is 2.92 → 15.79
frames per minute at both orientations and both frame-rate caps; in `orbit` the camera's own motion
moves the Moon's image by 26.07 px/s, so the rate rises from 280.48 to 1564.27 frames per minute while
the Moon is in frame by day, as the sky term raises it at night; `sun` was without the Moon at that
instant. Averaged over the month in Whole Earth at 3840×2160 the term adds 0.30 frames per minute at
0° N 0° E (active 2.2 % of the time) and 0.57 at Sydney (4.6 %); at Prague Castle the Moon was not in
frame by day that month.

Measured as the pacing tests measure (`tests/pacing/tst_skybodies.qml`, Whole Earth over 0° N 0° E
at 2026-01-06 15:00 UTC, the time warp making the interval 100 ms): 20 updates in 2020 to 2069 ms on the development host
at both orientations, against the rule's 2000 ms, the Moon at 0.2565 px/s, 2.922 → 15.392 frames per minute.

## Solar eclipse

While a solar eclipse is in progress, the Moon's shadow moves over the globe
([renderer.md](renderer.md#solar-eclipse)). Its motion enters the one-pixel rule only then, and only
while the shadow is in frame ([decisions.md](decisions.md#planets-and-moon)); at every other time the
redraw interval is the one without the eclipse.

**In progress** (`shadow.mjs` `solarEclipseInProgress`, [development.md](development.md#shadow-module)):
the Moon's centre lies on the Sun's side of the Earth within `1 + l1` Earth radii of the Earth–Sun
axis, `l1` the penumbra's radius in the fundamental plane. This holds from 23 to 31 s before the first
penumbral contact P1 to 24 to 28 s after the last, P4, for the eclipses of 2023-10-14, 2024-04-08 and
2026-08-12 (NASA's contacts converted to the observed ΔT, [development.md](development.md#shadow-module)).
The same rule switches the shader's flag and the info line's notice.

**Contour:** the points of the shadow that carry contrast (`shadow.mjs` `shadowContour`): the axis
(the line from the Sun's centre through the Moon's), the half-overlap line (the Sun–Moon separation
equal to the Moon's angular radius) and the umbra's edge, each in 12 directions around the axis, on
the unit sphere. The penumbra's outer edge, where the darkening fades to nothing, carries no contrast
and is left out.

**Rule** (`pacing.mjs`, the one place that holds it): `ECLIPSE_PACING = { thresholdPx: 1, stepMs:
10000 }`. `eclipsePxPerSec` projects each contour point at the instant with the camera of the instant
and at the instant plus `stepMs` with the camera of that later instant (so the camera's own motion in
`orbit` and `sun` counts), keeps the points in frame on the globe's visible side at both instants and
returns the largest image speed in device pixels per simulated second. `eclipseIntervalMs` is
`1000 · thresholdPx / (speed · |timeScale|)`, clamped to `[1000 / maxFps, maxIntervalMs]`, and
`Infinity` when no eclipse is in progress, no contour point is visible or the clock stands still.

### The scheduler's eclipse term

`RedrawScheduler.qml` has a `solarEclipse` input (off by default and then without any effect), which
`EarthView` passes through. After each update `computeInterval` takes today's interval (the globe's,
or the globe's and the [sky's](#the-schedulers-sky-term)) and, while `solarEclipse` is true, the
shorter of it and `eclipseIntervalMs` for the update's instant, its target camera and the target
camera `stepMs` later. Outside an eclipse and with the shadow out of frame the eclipse term is
`Infinity` and the interval is exactly today's. Like the sky term it is evaluated at each update, so
it starts at most one interval late (in Whole Earth at 3840×2160 in `fixed` the globe's 20.5 s). A
change of `solarEclipse` calls `boost(0)`. While paused no update runs, so the eclipse makes no frame.

Cost per update, measured in Node (v24.22.3 on an AMD Ryzen 9 5900X, median of five runs of 20 000,
on a loaded host, load average 5 on 24 threads): outside an eclipse the view's shadow geometry and
uniforms and the scheduler's term take 25.5 µs; during the 2024 eclipse with the shadow in frame
57.9 µs. Qt Quick's own JavaScript engine, which runs them in the wallpaper, takes 146 and 618 µs
(offscreen `qmltestrunner`, median of seven runs of 1000, the same load).

### Rates with the eclipse

Frames per minute at the greatest eclipse of 2024-04-08 (18:17:18.3 UTC) with the camera over its
point (in `sun` at its latitude with the default sun offset), today → with the eclipse (`pacing.mjs`
at real time):

| View | `fixed` 3840×2160 | `fixed` 2160×3840 | `orbit` 3840×2160 | `sun` 3840×2160 |
|---|---|---|---|---|
| Whole Earth | 2.92 → 5.67 | 2.92 → 5.67 | 280.48 → 320.71 | 2.93 → 7.29 |
| Close-up | 17.46 → 28.29 | 17.46 → 30.39 | 1676.05 (unchanged) | 17.51 → 21.40 |
| Horizon | 55.95 → 61.85 | 55.95 (unchanged) | 1800.00 (unchanged) | 56.11 (unchanged) |
| Side View | 5.89 → 13.28 | 5.89 → 13.28 | 565.49 → 753.50 | 5.91 → 16.44 |
| Side View mirrored | 5.89 → 13.28 | 5.89 → 13.11 | 565.49 → 753.50 | 5.91 → 16.44 |
| Far Out | 1.41 → 2.54 | 1.41 → 2.54 | 135.72 → 143.14 | 1.42 → 3.31 |

Over whole eclipses, in one-minute steps from NASA's published P1 to P4 with the camera over the
greatest-eclipse point in `fixed` at 3840×2160: the minutes the shadow is in frame, the peak and the
mean frames per minute while it is (today's rate in brackets):

| View | 2024-04-08 (total) | 2026-08-12 (total) | 2023-10-14 (annular) |
|---|---|---|---|
| Whole Earth (2.92) | 253 min, peak 64.9, mean 12.1 | 191 min, peak 113.9, mean 18.7 | 280 min, peak 87.2, mean 12.0 |
| Close-up (17.46) | 149 min, peak 29.7, mean 27.5 | 108 min, peak 378.4, mean 63.6 | 170 min, peak 42.6, mean 23.9 |
| Horizon (55.95) | 127 min, peak 117.5, mean 66.7 | 96 min, peak 107.1, mean 63.3 | 152 min, peak 86.3, mean 59.4 |
| Side View (5.89) | 251 min, peak 104.3, mean 19.5 | 191 min, peak 241.5, mean 38.8 | 268 min, peak 66.5, mean 15.1 |
| Side View mirrored (5.89) | 240 min, peak 37.1, mean 15.8 | 185 min, peak 241.5, mean 36.4 | 279 min, peak 163.7, mean 21.1 |
| Far Out (1.41) | 253 min, peak 31.8, mean 6.1 | 191 min, peak 53.1, mean 8.6 | 280 min, peak 43.2, mean 6.0 |

The peaks are brief: they come where a contour point runs along the limb. Measured as the pacing
tests measure (`tests/pacing/tst_eclipse.qml`, the time warp making each interval 100 ms), every
view in `fixed` at both sizes and Whole Earth in `orbit` and `sun` made 20 updates with 19 or 20 frames in
1969 to 1975 ms on the development host, against the rule's 2000 ms.

## The Earth & Moon view

In the [Earth & Moon view](camera.md#the-earth--moon-view) the camera moves with the Moon and the
picture changes with the Earth's rotation, the Moon's orbit and, at night, the stars; the view's own
image speed enters the one-pixel rule.

**Rule** (`pacing.mjs`, the one place that holds it): `EARTH_MOON_PACING = { thresholdPx: 1, stepMs:
60000 }`. `earthMoonPxPerSec` takes the view's camera at the instant and `stepMs` later and returns
the fastest image speed, in device pixels per simulated second, of:

- the Earth's surface point under the camera (an Earth-fixed point) projected with both cameras;
- the Moon's centre (`astronomy.mjs` `moonPositionEarthFixed` at the instant and `stepMs` later)
  projected with each;
- with `skyTerm`, the stars: `skyPxPerSecBetween` takes the sky directions of the nine frame samples
  of `skyPxPerRad` under the first camera, turns them by the sky's rotation against the Earth over
  `stepMs` and projects them with the later camera (for two equal cameras it equals
  `skyPxPerRad · skyDegPerSec`).

`earthMoonIntervalMs` is `1000 · thresholdPx / (speed · |timeScale|)`, clamped to
`[1000 / maxFps, maxIntervalMs]`, and `maxIntervalMs` with a frozen clock.

**In the scheduler** (`RedrawScheduler.qml`, input `earthMoon`): while it is true, `targetAt` returns
the view's camera (`earthmoon.mjs` `earthMoonParams` for the instant and the pixel size), and
`computeInterval` takes `earthMoonIntervalMs` for the update's instant, its target camera and the
target camera `stepMs` later, with `skyTerm` while the night sky is on and the view is dark at the
target camera (`sky.mjs` `exposureAt` at its `lat`/`lon`, `skyEntersPacing`), and the shorter of that
and the [eclipse term](#the-schedulers-eclipse-term). The globe's motion-based terms, the sky's and
the Moon's day term are not evaluated in this view; outside it the interval is exactly the one
without the view.

**Entering, leaving and ignored entries:** entering or leaving the view is a cut: one update, no
flight frames ([camera.md](camera.md#the-earth--moon-view)); entering, the Moon map's readiness costs
one more update. In the view a change of a camera parameter, the place, the motion, the orbit speed
or the sun offset posts no update (zero frames); a size change re-fits with one update. While paused
nothing runs, and the update on resume makes a pending cut.

**Rates**, frames per minute at 3840×2160 / 2160×3840 (`pacing.mjs` at real time, the default
`maxIntervalMs` of 60 s binding in portrait), without the space station in view:

| Instant | Image speed (px/s) | Night sky off, or by day | With the stars |
|---|---|---|---|
| Gibbous, 2026-01-29 18:00 UTC | 0.0203 / 0.0114 | 1.22 / 1.00 (0.68 unclamped) | the camera is not dark |
| Total lunar eclipse, 2025-03-14 06:58:41.7 UT | 0.0215 / 0.0121 | 1.29 / 1.00 (0.73 unclamped) | the camera is not dark |
| Total lunar eclipse, 2025-09-07 18:11:43 UT | 0.0223 / 0.0125 | 1.34 / 1.00 (0.75 unclamped) | the camera is not dark |
| Crescent in deep night, 2026-01-21 18:00 UTC | 0.0215 / 0.0121 | 1.29 / 1.00 | 8.01 / 4.54 (stars 0.133 / 0.076 px/s) |

Over the synodic month around 2025-03-14 (hourly) the view moves at most 0.0231 / 0.0130 px/s
(1.39 / 1.00 frames per minute); the stars enter in 307 of 711 hours (where the camera, opposite the
Moon, is over the night side), raising the rate to 7.93 to 9.61 / 4.56 to 5.42 frames per minute. At the greatest eclipses of
2025-03-14 and 2025-09-07 the camera stands over the day side, so the stars do not enter there. The
Earth's shadow moves across the view's Moon at 0.031 (2025-03-14) to 0.037 px/s (2025-09-07) at
3840×2160 and 0.017 to 0.021 px/s at 2160×3840; it is not a term of the rule, which would give 1.85 to
2.20 / 1.04 to 1.24 frames per minute during an eclipse instead of 1.29 to 1.34 / 1.00.

Measured as the pacing tests measure (`tests/pacing/tst_earthmoon.qml`, the time warp making each
interval 100 ms): at the gibbous Moon and the 2025-03-14 eclipse at both sizes and at the crescent
with the stars, 20 updates with 19 or 20 frames in 2020 to 2024 ms on the development host, against the rule's
2000 ms.

## Other bodies

With another body shown instead of the Earth (`EarthView.body`, [renderer.md](renderer.md#other-bodies)),
the one-pixel rule is the same with the body's motion, in the bodies section of `pacing.mjs`:

- `degPerSec`: `orbit` → `|orbitSpeed|`; `sun` → `|bodyRotationDegPerDay(body)| / 86400`, the body's
  rotation (upstream's `desiredFps` for another body, as the Earth's `sun` uses the sidereal day);
  `fixed` → `|subsolarLonRateDegPerSec(body, t)|`, the terminator over the body's surface.
- `subsolarLonRateDegPerSec(body, t)` is the central difference of `bodyState(body, t).sun.lon` over
  ±30 minutes (`SUBSOLAR_RATE_HALF_STEP_MS`), so it needs the update's instant. A body-fixed longitude
  sampled once a day aliases: Mars and the giant planets turn 350 to 870° a day, so a daily difference
  sees only the remainder (Mars 9.7 °/day instead of 350.3). Over an hour they turn at most about 36°.
- The radius is that of the Earth's rule with the zoom multiplied by the body's fit (Saturn 0.5).
- `RedrawScheduler.qml` passes `body` and the update's instant to `redrawIntervalMs` and
  `redrawIntervalWithSkyMs`; the [sky's term](#sky-motion) uses the body's Sun for its dark test and
  the body's sub-solar rate in `sun`. The Moon's day term and the eclipse's term do not enter (the
  night sky draws no Moon and the globe no eclipse then).

The rates at 2026-01-15 12:00 UTC (`tests/node/pacing.bodies.test.mjs`, degrees per day; the
sub-solar rate is negative for a body turning east faster than it goes round the Sun):

| Body | Rotation (`sun`) | Sub-solar rate (`fixed`) |
|---|---|---|
| Moon | 13.176 | −12.184 |
| Mercury | 6.139 | −3.245 |
| Venus | −1.481 | 3.063 |
| Mars | 350.892 | −350.322 |
| Jupiter | 870.536 | −870.453 |
| Saturn | 810.794 | −810.764 |
| Uranus | −501.160 | 501.174 |
| Neptune | 541.140 | −541.134 |

The sub-solar rate changes with the body's distance from the Sun: Mercury's is −1.808 °/day at
2025-05-15 00:00 UTC and −3.285 at 2032-07-01 00:00 UTC.

**Redraw intervals** at 3840×2160, the defaults (orbit speed 0.4, 30 fps, 60 s) and real time, at
2026-01-15 12:00 UTC; the same at 2160×3840 (the radius follows the shorter side):

| Body | Whole Earth (`fixed` / `sun` / `orbit`) | Close-up | Horizon | Side View | Far Out |
|---|---|---|---|---|---|
| Moon | 60 s / 60 s / 213.9 ms | 60 s / 60 s / 35.8 ms | 31.7 s / 29.3 s / 33.3 ms | 60 s / 60 s / 106.1 ms | 60 s / 60 s / 442.1 ms |
| Mercury, Venus | 60 s / 60 s / 213.9 ms | 60 s / 60 s / 35.8 ms | 60 s / 60 s / 33.3 ms | 60 s / 60 s / 106.1 ms | 60 s / 60 s / 442.1 ms |
| Mars | 21.1 s / 21.1 s / 213.9 ms | 3.53 s / 3.53 s / 35.8 ms | 1.10 s / 1.10 s / 33.3 ms | 10.5 s / 10.5 s / 106.1 ms | 43.6 s / 43.5 s / 442.1 ms |
| Jupiter | 8.49 s / 8.49 s / 213.9 ms | 1.42 s / 1.42 s / 35.8 ms | 443.5 ms / 443.4 ms / 33.3 ms | 4.21 s / 4.21 s / 106.1 ms | 17.6 s / 17.6 s / 442.1 ms |
| Saturn (zoom × 0.5) | 18.2 s / 18.2 s / 427.8 ms | 3.05 s / 3.05 s / 71.6 ms | 952.3 ms / 952.2 ms / 33.3 ms | 9.05 s / 9.05 s / 212.2 ms | 37.7 s / 37.7 s / 884.2 ms |
| Uranus | 14.8 s / 14.8 s / 213.9 ms | 2.47 s / 2.47 s / 35.8 ms | 770.3 ms / 770.3 ms / 33.3 ms | 7.32 s / 7.32 s / 106.1 ms | 30.5 s / 30.5 s / 442.1 ms |
| Neptune | 13.7 s / 13.7 s / 213.9 ms | 2.29 s / 2.29 s / 35.8 ms | 713.4 ms / 713.4 ms / 33.3 ms | 6.78 s / 6.78 s / 106.1 ms | 28.2 s / 28.2 s / 442.1 ms |

For the fast rotators `fixed` and `sun` nearly coincide; the slow ones (the Moon, Mercury, Venus)
wait the maximum interval except in Horizon. Jupiter in Horizon is the fastest still camera, 2.3
frames per second against the Earth's 0.9 in the same view.

**`fromEarth`.** The camera follows the sub-Earth point, so the surface passes under it at the
sub-Earth longitude rate and the terminator moves against it at the rate of `sun.lon − earth.lon`.
`fromEarthRates(body, t)` gives both from the light-time states at `t ± 30 min`
(`subEarthLonRateDegPerSec` is the first), and `degPerSec` is the larger magnitude. Upstream paces
this motion by the rotation; sampled over an hour, the sub-Earth rate is within 2 % of the rotation for
Mars to Neptune. At 2026-01-15 12:00 UTC (degrees per day; `tests/node/fromearth.test.mjs`):

| Body | Sub-Earth rate | Terminator against the camera | `degPerSec` · 86400 |
|---|---|---|---|
| Moon | −1.172 | −11.011 | 11.011 |
| Mercury | −4.510 | 1.265 | 4.510 |
| Venus | 2.739 | 0.324 | 2.739 |
| Mars | −350.163 | −0.161 | 350.163 |
| Jupiter | −870.660 | 0.216 | 870.660 |
| Saturn | −810.657 | −0.039 | 810.657 |
| Uranus | 501.103 | 0.029 | 501.103 |
| Neptune | −541.070 | −0.014 | 541.070 |

For the Moon the terminator's motion binds: its near side faces the Earth, so the sub-Earth point
barely moves. Frames per minute at 3840×2160 and real time, the defaults, at that instant (the same at
2160×3840):

| Body | Whole Earth | Close-up | Horizon | Side View | Far Out |
|---|---|---|---|---|---|
| Moon | 1.0 | 1.0 | 1.7 | 1.0 | 1.0 |
| Mercury, Venus | 1.0 | 1.0 | 1.0 | 1.0 | 1.0 |
| Mars | 2.8 | 17.0 | 54.4 | 5.7 | 1.4 |
| Jupiter | 7.1 | 42.2 | 135.3 | 14.2 | 3.4 |
| Saturn (zoom × 0.5) | 3.3 | 19.7 | 63.0 | 6.6 | 1.6 |
| Uranus | 4.1 | 24.3 | 77.9 | 8.2 | 2.0 |
| Neptune | 4.4 | 26.2 | 84.1 | 8.9 | 2.1 |

1.0 is the maximum interval of 60 s. For the fast rotators `fromEarth` costs what `fixed` costs.
Measured as the pacing tests measure (`tests/pacing/tst_bodies.qml` `test_fromEarthRate`, the time
warp making the interval 100 ms, Whole Earth at 3840×2160): 20 updates of Jupiter with 20 frames in 2023 ms, and 20 of
the Moon with 19 frames in 2030 ms, the last one still in flight.

Measured as the pacing tests measure (`tests/pacing/tst_bodies.qml`, the time warp making the
interval 100 ms): Jupiter in `sun` at 3840×2160 and 2160×3840 and Mars in `fixed` at 3840×2160,
20 updates with 19 or 20 frames in 1967 to 2016 ms on the development host, against the rule's 2000 ms.

**The switch** costs one update for the switch itself (its frame is the one without a globe) and one
per loaded map, at most: measured 2 updates for every switch of the sequence Earth → Moon → Saturn →
Mars → Earth in `tests/pacing/tst_bodies.qml` (Saturn's map and ring strip loaded in one turn), and
nothing afterwards with a frozen clock. Each update renders one frame; when a newly loaded map is
first drawn Qt Quick's texture provider asks for one frame more, so a switch to another body drew 3
frames and back to the Earth 2. While paused a change of the body costs nothing; the resume update
makes the switch.

## Band term

With the band animation on (`BandAnimation`, [settings.md](settings.md#band-animation)), the cloud
bands of Jupiter and Saturn flow ([renderer.md](renderer.md#the-band-flow)), and their motion enters
the one-pixel rule ([decisions.md](decisions.md#planets-and-moon), "Band animation"): no fixed
frame-rate floor and no timer of its own.

- `bandPhase(t)` = `((t mod 24000) + 24000) mod 24000 / 24000`, the flow's phase in [0, 1) at the
  scheduler's instant (one cycle, `bodylook.mjs` `BAND_CYCLE_MS`, is 24 s of simulated time:
  upstream's `flowTime = sec / 24`). The modulo comes first, so the phase keeps full precision at
  epoch-scale times. The phase follows the simulated clock, so `timeScale` speeds it up and a frozen
  clock stops it.
- `bandRadPerSec(body)` = `flow.maxRadPerCycle · 1000 / BAND_CYCLE_MS`: the fastest displacement of
  the flow anywhere on the map (vortex included), radians of arc per simulated second.
  `maxRadPerCycle` (`bodylook.mjs`) is the maximum of `hypot(fx · 2π, fy · π)` of the shader's flow
  vector with the amount applied, rounded up at 4 significant digits from a dense scan: Jupiter
  0.03654, Saturn 0.0132, so 0.0015225 and 0.00055 rad/s.
- `bandIntervalMs({ body, bandAnimation, zoom, pitch, pixelWidth, pixelHeight, maxFps, maxIntervalMs,
  timeScale })` = `1000 · BAND_THRESHOLD_PX / (bandRadPerSec · radius · |timeScale|)` with the globe's
  `radius` (zoom × the body's fit), clamped to `[1000 / maxFps, maxIntervalMs]`; `Infinity` unless
  `bandAnimation` is true and the body has a flow, and for a frozen clock. `BAND_THRESHOLD_PX` is 1.
- `RedrawScheduler.qml` arms its timer with the shorter of its interval and the band term. Off, the
  term is absent: the interval is the body rule's exactly, no flow uniform changes between frames, and
  the shader reads the map once per pixel. Paused, the bands stand still ([Pause](#pause)).

Frames per minute at real time, the defaults (`maxFps` 30), motion `fixed`, at 2026-01-15 12:00 UTC
(`tests/node/bands.test.mjs`; the same at 3840×2160 and 2160×3840):

| Body | Whole Globe, on (off) | Close-up, on (off) | Far Out, on (off) |
|---|---|---|---|
| Jupiter | 61.2 (7.1) | 365.5 (42.2) | 29.6 (3.4) |
| Saturn (zoom × 0.5) | 11.0 (3.3) | 66.0 (19.7) | 5.3 (1.6) |

Measured as the pacing tests measure (`tests/pacing/tst_bodies.qml` `test_bandTerm`, the time warp
making the band term 100 ms): Jupiter and Saturn in Whole Earth and Close-up at 3840×2160 and
2160×3840 made 20 updates with 19 or 20 frames in 1965 to 2022 ms on the development host, against the rule's
2000 ms; with the term off (Jupiter without the switch, Mars, the Moon and Uranus with it) the updates follow
the body rule.

## The Sun

With the Sun shown ([renderer.md](renderer.md#the-sun)) the still camera has no motion term: its disc
faces the camera from every side and does not turn (upstream's rotation of the Sun is 0), so `fixed`
gives `degPerSec` 0, and `orbit` the orbit speed as for every body. The procedural disc's granulation
moves on its own; its phase follows the scheduler's instant (`bodylook.mjs` `sunPhase`), and its
motion enters the one-pixel rule with no fixed frame-rate floor and no timer of its own:

- `sunGranulationPxPerSec({ zoom, pitch, pixelWidth, pixelHeight })` = `0.02 / 60 · radius`: the first
  noise layer shifts 0.02 cells per second (upstream's `time · 0.02`) and the disc's centre holds 60
  cells per solar radius (`· 60.0`), so the pattern moves 1/3000 of the disc's radius per second there;
  `radius` is the globe's (zoom × the Sun's fit 1, the pitch factor). This is the fastest feature: the
  second layer moves 0.015 cells per second at 2.1 times the cell density, 0.36 of the first in solar
  radii, and towards the limb `q = vP / μ · 60` holds more cells per radius, so the pattern moves
  slower on screen there.
- `redrawIntervalMs` takes it as `featurePxPerSec`: the faster of it and the motion's image speed
  sets the interval, clamped to `[1000 / maxFps, maxIntervalMs]`. A frozen clock waits `maxIntervalMs`.
- `RedrawScheduler.qml` passes it while its `sunGranulation` input is on, which `EarthView` sets while
  the procedural disc is drawn; while a picture of the disc is drawn (NASA's live image,
  [sun-image.md](sun-image.md), or a local test picture) the term is off: the Sun stands still, a
  still camera waits `maxIntervalMs`, and each new picture adds exactly one update (its `Image.Ready`
  asks for `boost(0)`, and that update commits the picture). A picture that loads while the view is
  paused is drawn by the resume's update; its arrival draws no frame, because it loads outside the
  window ([Pause](#pause)). `orbit` keeps its orbit term
  with a picture (the stars move). The sky never enters with the Sun: its exposure is always "day"
  (`sky.mjs` `exposureAt(…, "sun")` gives `dark` 0); the Moon's day term, the eclipse's term and the
  band term do not apply.

Frames per minute at real time, the defaults (`maxFps` 30), motion `fixed` (`tests/node/pacing.sun.test.mjs`;
the same at 3840×2160 and 2160×3840):

| View | 1920×1080 | 2560×1440 | 3840×2160, 2160×3840 |
|---|---|---|---|
| Whole Earth | 8960.6 ms, 6.70 fpm | 6720.4 ms, 8.93 fpm | 4480.3 ms, 13.39 fpm |
| Close-up | 1499.5 ms, 40.01 fpm | 1124.6 ms, 53.35 fpm | 749.8 ms, 80.03 fpm |
| Horizon | 467.9 ms, 128.24 fpm | 350.9 ms, 170.98 fpm | 233.9 ms, 256.47 fpm |
| Side View | 4444.4 ms, 13.50 fpm | 3333.3 ms, 18.00 fpm | 2222.2 ms, 27.00 fpm |
| Far Out | 18518.5 ms, 3.24 fpm | 13888.9 ms, 4.32 fpm | 9259.3 ms, 6.48 fpm |

In `orbit` at the default speed the orbit term is the faster in every view, so the Sun paces as the
Earth's orbit (Whole Earth: 427.8 ms, 140.24 fpm at 1920×1080; 213.9 ms, 280.48 fpm at 3840×2160).

Measured as the pacing tests measure (`tests/pacing/tst_sun.qml` `test_rate`, the time warp making the
interval with the granulation's term 100 ms): Whole Earth and Close-up at 3840×2160 and 2160×3840 in
`fixed`, and Whole Earth in `orbit`, counted 20 frames in 2000 ms against the expected 20.

## Auroras

The auroras ([renderer.md](renderer.md#auroras), [aurora-data.md](aurora-data.md)) stand still between
data updates and add no term to the redraw interval: `RedrawScheduler.qml` and `pacing.mjs` take no
aurora input. The pattern's phase `auroraTime` is the committed file's Observation Time, not the
scheduler's instant, so the picture does not move between two files.

- **One update per committed file.** A new grid picture reaching `Image.Ready` asks for `boost(0)`, and
  that update commits it (`AuroraLayer.commit()`, [Boost](#boost)): one update and one frame per file,
  also for a grid without a cell of at least 4 %, which switches the term off.
- **One update per stale-forecast removal.** The check timer fires at the grid's Forecast Time + 30 min
  (`aurora.mjs` `staleAt`); the removal asks for one update, which releases the picture, and nothing
  follows it.
- **Nothing else.** A check answered 304, a failure while no grid is shown or one that keeps the grid
  shown, and an aurora timer firing cause no update ([Boost](#boost)).
- **Pause.** Nothing is drawn while paused, with or without a grid. A picture that becomes ready while
  paused is committed by the resume's single update.

The forecast is checked once per 30-minute window aligned to UTC (`aurora.mjs` `CHECK_INTERVAL_MIN`), so
at most one new file is committed per window: at most 48 commits a day, about 0.033 updates per minute
on top of the view's own rate.

Rates with the strong synthetic grid committed (upstream's `synthOvation` for k = 7, the render tests'
`aurora-k7.bmp`) and the term on, next to the same view with `auroras` switched off, measured by
`tests/pacing/tst_aurora.qml` `test_rate` (Prague, 2026-12-22 01:30 UTC, night there; the night sky
off; the defaults; the time warp making the rule's interval 100 ms, 20 updates followed; the
development host). The computed rate is the rule's at real time without the clamps. The measured one is the 20 updates over the time
they took; the first of them can come before a whole interval has passed, so it lies up to 2 % above or below. The computed rates are the same at 3840×2160 and 2160×3840 except in the Earth & Moon view.
Every update has its frame; at the end of a run the last one can still be in flight.

| View | Motion | Computed fpm | Measured with auroras, 3840×2160 / 2160×3840 | Measured without auroras, 3840×2160 / 2160×3840 |
|---|---|---|---|---|
| Whole Earth | `orbit` | 280.481 | 277.704 / 283.744 | 284.320 / 284.608 |
| Whole Earth | `fixed` | 2.922 | 2.960 / 2.965 | 2.954 / 2.956 |
| Whole Earth | `sun` | 2.930 | 2.971 / 2.899 | 2.967 / 2.967 |
| Close-up | `orbit` | 1676.052 | 1657.816 / 1655.360 | 1653.727 / 1659.458 |
| Close-up | `fixed` | 17.459 | 17.252 / 17.252 | 17.269 / 17.243 |
| Close-up | `sun` | 17.507 | 17.728 / 17.773 | 17.737 / 17.737 |
| Horizon | `orbit` | 5371.572 | 5450.606 / 5321.023 | 5436.814 / 5445.081 |
| Horizon | `fixed` | 55.954 | 56.691 / 56.806 | 56.720 / 56.806 |
| Horizon | `sun` | 56.107 | 56.846 / 56.817 | 56.904 / 56.817 |
| Side View | `orbit` | 565.487 | 572.645 / 574.098 | 560.165 / 572.645 |
| Side View | `fixed` | 5.890 | 5.968 / 5.968 | 5.829 / 5.832 |
| Side View | `sun` | 5.907 | 5.987 / 5.990 | 5.990 / 5.854 |
| Side View mirrored | `orbit` | 565.487 | 573.225 / 573.807 | 572.355 / 560.443 |
| Side View mirrored | `fixed` | 5.890 | 5.968 / 5.829 | 5.835 / 5.974 |
| Side View mirrored | `sun` | 5.907 | 5.984 / 5.860 | 5.845 / 5.987 |
| Far Out | `orbit` | 135.717 | 134.506 / 137.504 | 137.574 / 137.644 |
| Far Out | `fixed` | 1.414 | 1.431 / 1.430 | 1.433 / 1.403 |
| Far Out | `sun` | 1.418 | 1.404 / 1.406 | 1.404 / 1.436 |
| Earth & Moon | its own camera | 1.279 / 0.719 | 1.264 / 0.711 | 1.264 / 0.711 |

The Earth & Moon view's computed rate is 1.279 fpm at 3840×2160 and 0.719 fpm at 2160×3840; at real
time `maxIntervalMs` (60 s) raises the latter to 1.00 fpm. Every update has the rule's interval and its own
frame ([Tests](#tests)) with auroras and without them alike.

## The detail window

The [detail window](renderer.md#the-detail-window) adds no term to the redraw interval. Each scheduler update asks
`detail.mjs` which window belongs to the target camera; only updates release, move and show tiles
(`DetailTiles.commit()`) and change the relief picture that the globe is drawn with (`ReliefMap.commit()`), the fine one without
tiles, the small one with them.

- **Tiles coming, three updates.** The first one takes the switch, the folder or the camera over. The folder is looked into. Only when
  it holds all files does the small relief picture load, and the second update draws it and releases the fine one. Once a frame
  synchronised after that update has been swapped, the eight tiles are requested, without an update of their own. When all are there,
  `DetailTiles` asks for `boost(0)`, and the third update shows them. The first two updates share a frame when the picture has
  loaded before it is drawn. A close view that starts with its tiles wanted asks for the small picture and the tiles at once and never
  for the fine one.
- **Tiles going, three updates.** The first one releases the tiles. Once a frame synchronised after it has been swapped, the second one
  requests the fine picture, and the third, which that picture asks for, draws it and releases the small one. The last two may share a frame.
- **The fine picture and tiles are never held together.** Whichever goes, its files are given up in an update, and the other kind is
  requested only after a frame synchronised after that update has been swapped, observed as in a
  [body switch](renderer.md#other-bodies) (`afterAnimating`, `afterSynchronizing`, `frameSwapped`): the scene graph has then given the
  textures up.
- **Replacing a window, two updates.** The update that notices the move, one that comes anyway, releases the tiles that leave and asks the
  window for a frame. The new files are requested only after that frame, so two windows are never held, and one more update shows them.
  The small relief picture stays. When the window moves by one column in its rows, the column both share stays drawn, with a
  blended edge; otherwise the 8K maps show until the new window is complete. The wait holds for every request after a
  release of drawn tiles, also when they are wanted again before that frame was drawn. A move that comes with a loaded window
  wins, and the loaded tiles are dropped. A move, another folder or the end of the tiles while the small picture loads for a first
  window gives that picture up, and what is wanted then starts from the look into the folder.
- **Orbit.** Tiles are used at up to 1 °/s in either direction. One revolution in Close-up or Horizon shows 6 windows and loads
  24 files, 139.2 MB with NASA's tile sizes, mostly from the system's file cache: 24 windows and 556.7 MB an hour at the
  default 0.4 °/s, 60 windows and 1392 MB at 1 °/s. A speed raised above the limit releases the tiles with the update of that
  change. `sun` shows 6 windows a day, and `fixed` keeps its window; both have no limit, whatever the stored orbit speed.
- **Flights.** The target camera decides from the flight's first update on, so a flight loads only the window it ends on, and one
  that ends at zoom 1.5 or below releases the tiles with its first update and brings the fine relief picture back on the way.
- **Pause.** A relief picture or tiles that arrive, the look into the folder, a failure and a change of the inputs draw nothing while
  paused. The frame of the update before the pause is still drawn, and what waits for that frame is requested in the background. The
  resume's single update takes up what has loaded: it draws the relief picture, or shows the window. What needs a further step, the
  tiles after the small picture or the fine picture after the tiles, follows with the updates above.
- **Failures.** A folder that does not exist or lacks files, or cannot be listed, is found out before anything is given up: it
  costs no update beyond the one that takes the inputs over. A tile that cannot be read or has another size is found only while the tiles load, when
  the small picture is drawn. For a first window that makes four updates until the fine picture is back: the one asked for, the one
  that draws the small picture, one that requests the fine one and one that draws it. For the next window it is four too: the one
  that notices the move, one that releases the shared column, and those two. Nothing is requested again until `detailTiles` or
  `detailTileBase` changes.
- **A relief picture that cannot be read** gives one warning, and the other one stays drawn or, where none is drawn, is loaded. It is asked for
  again when `detailTiles`, `detailTileBase` or its URL changes and on a return to the Earth. Without the small picture no tile is
  requested, because the fine one and tiles together exceed the budget of graphics memory.
- **How long it takes.** From the switch to the update that shows the window 51 to 105 ms with the detail pack's tiles in the system's file
  cache, and 0.67 to 0.72 s for the first window of a process (five processes with six windows each on the development host with
  llvmpipe, in a 960×540 window with the tiles of a 4K screen, looked at every 50 ms). The first one waits for the frame that draws the
  small relief picture, which takes llvmpipe about as long there as compiling the globe's shader does. The longest pause of the GUI thread
  was 11 to 21 ms, coming and going, once 100 ms.
- Each view has its own tiles, its own relief pictures and its own updates.

## The ISS marker's term

The marker of the space station ([renderer.md](renderer.md#the-space-stations-marker-label-and-path)) is
a small mark that moves all the time, up to 0.92 px/s in Whole Earth at 4K, so it does not follow the
one-pixel rule. It moves in steps of 4 logical pixels while it is in view, and asks for nothing while it is
not ([decisions.md](decisions.md#iss)). The path adds no term: it lies still over the turning globe but
for its ends and its brightness, which shift with the marker.

**Rule** (`pacing.mjs`, the one place that holds it): `ISS_PACING = { thresholdPx: 4, stepMs: 1000,
searchSteps: 8 }`. `issMarkerIntervalMs` takes `baseMs`, the interval of every other term, and never
returns a longer one, nor a shorter one than `1000 / maxFps`:

- **Shown:** `1000 · thresholdPx · pixelScale / (speed · |timeScale|)`. The speed (`issMarkerPxPerSec`) is
  the distance in device pixels between the marker's places at the instant and `stepMs` later, each
  projected with the camera of its instant, so the camera's own motion in `orbit` and `sun` counts.
  `pixelScale` is the device pixel ratio: at a ratio of 2 the step is 8 device pixels. Between two redraws
  the marker moves at most 4.07 logical pixels in the passes of `tests/node/pacing.iss.test.mjs`; the rest
  over 4 is the change of its speed on the way.
- **Hidden** (behind the globe, outside the frame): the marker is looked for at `baseMs · i / 8`, i = 1 to 7,
  in the clock's direction, and the first of these waits after which it is shown is the interval. The
  station therefore appears at most an eighth of a base interval late.
- **Nothing to gain:** a base interval that is `1000 / maxFps` already, a frozen clock and a marker without
  motion give `baseMs`; in the first two cases nothing is computed.

**The scheduler** applies the term last in `computeInterval`, over the interval of all other terms: the
globe's or Earth & Moon's, the sky's, the Moon's and the eclipse's. `EarthView` sets the orbit in the
update that draws it, so the first interval after the elements arrive has the term. Without an orbit
(`iss` off, `issWanted` alone, no elements or too old ones) and with another body nothing is evaluated, and
the interval is exactly the one without the station.

Cost per evaluation in Qt's JavaScript engine (mean of 200 in one run of `tests/pacing/tst_issmarker.qml`, on the
16-CPU development host at a load average of 4): 0.05 ms with the marker shown and 0.18 ms with it hidden in
Whole Earth, 0.2 and 1.2 ms in Earth & Moon, whose camera is computed for each instant. On a loaded machine the
times are longer and vary by more than the term costs.

### Rates with the marker

Redraws per minute over a day from 2026-12-22 12:00 UTC (15.5 revolutions), over 50.09° N 14.40° E, 30 fps cap,
the night sky on, at a device pixel ratio of 1 (`tests/node/pacing.iss.test.mjs`). "Without" and "with" are
means of the day, counted by stepping the rule through it, in `orbit` the mean of the rates every 20 s;
"most" is the highest rate while the marker is shown:

| View | Screen | Motion | Shown | Fastest, px/s | Without, by day / by night | Without | With | Most |
|---|---|---|---|---|---|---|---|---|
| Whole Earth | 3840×2160 | `fixed` | 61 % | 0.92 | 2.9 / 18.6 | 12.50 | 14.10 | 18.6 |
| Whole Earth | 2160×3840 | `fixed` | 61 % | 0.92 | 2.9 / 18.7 | 12.56 | 14.16 | 18.7 |
| Whole Earth | both | `orbit` | 60 % | 5.12 | 280 / 1800 | 1208 | 1208 | 1800 |
| Whole Earth | both | `sun` | 56 % | 0.96 | 2.9 / – | 2.93 | 5.62 | 14.4 |
| Close-up | 3840×2160 | `fixed` | 8 % | 2.99 | 17.5 / 22.0 | 20.22 | 21.11 | 44.8 |
| Close-up | 2160×3840 | `fixed` | 4 % | 5.53 | 17.5 / 21.4 | 19.86 | 20.84 | 82.9 |
| Close-up | 3840×2160 / 2160×3840 | `orbit` | 8 / 4 % | 11.25 / 17.68 | 1676 / 1800 | 1752 | 1752 | 1800 |
| Close-up | 3840×2160 | `sun` | 1 % | 2.89 | 17.5 / – | 17.51 | 17.68 | 43.4 |
| Close-up | 2160×3840 | `sun` | 1 % | 5.53 | 17.5 / – | 17.51 | 18.32 | 83.0 |
| Horizon | 3840×2160 | `fixed` | never | – | 56.0 / 56.0 | 55.95 | 55.95 | – |
| Horizon | 2160×3840 | `fixed` | 34 s | 54.58 | 56.0 / 56.0 | 55.95 | 56.24 | 819 |
| Horizon | both | `orbit` | never | – | 1800 / 1800 | 1800 | 1800 | – |
| Horizon | both | `sun` | never | – | 56.1 / – | 56.11 | 56.11 | – |
| Earth & Moon | 3840×2160 | its own | 64 % | 0.40 | 1.3 / – | 1.25 | 3.24 | 6.0 |
| Earth & Moon | 2160×3840 | its own | 64 % | 0.22 | 1.0 / – | 1.00 | 1.93 | 3.4 |

By night the stars redraw a still view more often than the marker needs, so there it adds nothing. The
place decides how much of the day is dark, and with it the mean.

**With the info line on** the [minute tick](#info-line) comes beside the marker's steps. Whole Earth in `fixed` with the
night sky off, both rules stepped through the same day (report lines `iss info line …`), makes at most 14 updates in a
minute of the clock and at most 15 in any 60 s, on both 4K screens, and 3 in a minute of the clock in which the marker
stays hidden. The frame counter's minute begins at any second, so one of its lines can hold 15, and the
[first line of a start](#what-a-line-holds) a few more.

Measured by `tests/pacing/tst_issmarker.qml` (`fixed`, the night sky off, the clock sped up, from 30
simulated seconds before the station enters; the development host), updates made / the rule's / without the station, and as
redraws in a real minute:

| View | Window | 3840×2160 | 2160×3840 |
|---|---|---|---|
| Whole Earth, from 2026-12-23 10:50:57 UTC | 320 s at 40× | 32 / 32 / 15; 5.9 | 32 / 32 / 15; 5.9 |
| The same with the station off | 320 s at 40× | 16 / 15 / 15; 2.9 | 16 / 15 / 15; 2.9 |
| Close-up, from 2026-12-22 14:54:34 UTC | 120 s at 20× | 58 / 58 / 35; 28.8 | 59 / 59 / 35; 29.0 |
| Horizon, from 2026-12-23 04:54:02 UTC | 64 s at 8× | 60 / 60 / 60; 55.2 | 151 / 155 / 60; 140 |

Every update made one frame (at most one swap fell outside a window). Horizon in portrait runs at the
frame-rate limit at this speed-up, where whole timer milliseconds cost 3 %.

Whether the steps of 4 logical pixels disturb on a real screen is judged in
[hardware-checklist.md section 28](hardware-checklist.md#28-iss-the-markers-steps).

## The ISS views

In the two [ISS views](camera.md#the-iss-views) the camera flies with the station, so the ground moves through
the picture all the time while the station stands still in it. The ground's fastest point in the frame enters the
one-pixel rule, with no cap and no setting of its own ([decisions.md](decisions.md#frame-pacing)).

**Rule** (`pacing.mjs`, the one place that holds it): `ISS_VIEW_PACING = { thresholdPx: 1, stepMs: 1000,
columns: 5, rows: 7, renewMs: 60000 }`. `issViewPxPerSec` sends a ray through each point of a grid of 5 × 7
points of the frame, the outer ones on its edges; where the ray meets the globe, the point of the ground is
projected with the view's camera at the instant and one second later. The fastest of these images counts, and
rays that miss the globe count for nothing. A grid of 41 × 41 points finds nothing faster in ISS Chase and at most
0.35 % more in Above the ISS (`tests/node/pacing.iss.test.mjs`). `issViewIntervalMs` is
`1000 · thresholdPx / (speed · |timeScale|)`, clamped to `[1000 / maxFps, maxIntervalMs]`, and `maxIntervalMs`
with a frozen clock.

**In the scheduler** (`issViewInterval`) this interval is the only one:

- The sky, the Moon, a solar eclipse and the marker add no term and are not evaluated
  ([decisions.md](decisions.md#iss)). The stars move at most 36 and 27 % as fast as the ground in ISS Chase and 57 and
  69 % in Above the ISS (landscape and portrait), over the day below.
- The speed is evaluated when the view is entered, when the orbit, the size, `timeScale` or a limit has changed, and
  by the first update a minute of clock time after the last evaluation; the interval is kept in between. The speed
  changes by at most 0.35 % within a minute. `issViewTermCount` counts the evaluations.
- The frame rate passed to the rule is at most 30, so "Maximum quality" (`maxFps` 60) changes nothing, on a
  small or a sped-up view either.

**Rates** over the day from 2026-12-22 12:00 UTC (`tests/node/pacing.iss.test.mjs`, its report lines `iss view …`),
and the updates of 10 s followed at real time from 2026-12-23 05:08 UTC (`tests/pacing/tst_iss.qml`):

| View | Screen | Ground, px/s | Stars, px/s, at most | Updates a second, mean | Updates a minute | Rule at 05:08 | Measured |
|---|---|---|---|---|---|---|---|
| ISS Chase | 3840×2160 | 10.16 to 10.93 | 3.70 | 10.63 | 638 | 10.93 | 10.8 |
| ISS Chase | 2160×3840 | 17.66 to 18.37 | 4.70 | 18.08 | 1085 | 18.34 | 17.9 |
| ISS Chase | 1920×1080 | 5.08 to 5.47 | 1.85 | 5.32 | 319 | – | – |
| Above the ISS | 3840×2160 | 7.03 to 7.18 | 4.01 | 7.11 | 427 | 7.16 | 7.1 |
| Above the ISS | 2160×3840 | 7.04 to 7.19 | 4.92 | 7.12 | 427 | – | – |
| Above the ISS | 1920×1080 | 3.51 to 3.59 | 2.01 | 3.56 | 213 | – | – |

The views redraw all the time; for comparison, Whole Earth in `orbit` redraws at most 280 times a minute by day and at
most 1800 times by night.

**What a steady view makes.** The timer waits whole milliseconds, rounded up, so a view that stays as it is makes at most
`60000 / ceil(interval)` updates a minute, and each update's [own duration](#scheduling) takes a few more away: the real
rate was 0.8 to 2.4 % below the rule's in the measurements above. Updates a minute over the same day (report lines
`iss steady …`), the last column with 5.5 ms for each update, the longest seen on real hardware (the wait against the
updates of a minute):

| View | Screen | By the rule | At most | With 5.5 ms an update |
|---|---|---|---|---|
| ISS Chase | 3840×2160 | 610 to 656 | 606 to 652 | 574 to 615 |
| ISS Chase | 2160×3840 | 1060 to 1102 | 1053 to 1091 | 960 to 992 |
| Above the ISS | both | 422 to 431 | 420 to 429 | 404 to 412 |

More updates in a line than "at most" mean that it is the first one after a start or a change, with the updates that bring
the view in, or that a setting was changed within it ([What a line holds](#what-a-line-holds)).

**The model's own frames.** The [station's model](renderer.md#the-space-stations-model) lies in a layer, and a
change inside a layer costs the window a second frame. Its arrays and light are therefore drawn anew only every
2700 ms (ISS Chase) or 4700 ms (Above the ISS) of clock time, or when the Sun's share has changed by more than
0.02, always inside an update: 111 updates made 113 frames in ISS Chase in landscape, 185 made 187 in portrait
and 73 made 75 in Above the ISS. A minute has 21 to 23 new poses in ISS Chase and 12 or 13 in Above the ISS, and so many
frames more than updates. Entering or leaving the Earth's shadow, the station takes 19 to 22 s to cross its soft edge,
and the poses follow its light: a minute that holds the whole edge has 56 to 60 and 45 to 52 of them, about 37 more than
the minutes beside it, without one update more (report lines `iss poses …`). Both counts on real hardware are checked in
[hardware-checklist.md section 27](hardware-checklist.md#27-iss-the-views-frame-counters).

**Entering, leaving, ignored entries, pause:** as in Earth & Moon. A cut is one update, and entering from another
view costs one more when the model's table is loaded. A change of the place, the motion, the orbit speed, the sun
offset or a camera parameter posts no update. While paused nothing runs, and the update on resume makes a pending
cut. Without an orbit the scheduler [waits](#scheduling).

## Scheduling

`update()` is the one place that sets the renderer inputs. Unless the view is paused it takes
`t = now()`, emits `aboutToUpdate(t)`, makes the inputs safe (`config.mjs` `safeInputs`, [camera.md](camera.md#validation)),
sets `timeMs = t` and the camera for `t` (during a camera flight the flight's camera, otherwise the
target camera), emits `frameRequested` (the view calls
`update()` on its `ShaderEffect` and, with the night sky on, on the night-sky items, so every
scheduler update renders exactly one frame, also when the values did not change), computes the
interval from the values just applied ([with the night sky](#the-schedulers-sky-term) and
[the eclipse](#the-schedulers-eclipse-term), and the [station's marker](#the-iss-markers-term) last),
and re-arms one
single-shot `Timer` with it. The timer is armed in whole milliseconds rounded up, so the rate never
exceeds `maxFps` on average, and shortened by how late the previous firing was (by at most half an
interval), so the timer's lateness does not add up: under the headless test setup the timer fired about
8 ms late per 33 ms interval, which without this compensation gave 24.5 instead of 30 frames per second.

**The real period.** The update's own duration is not compensated: the wait is counted from the end of the
update, when the timer is armed. The period from one update to the next is therefore, on average, the interval plus the
update's duration, plus up to 1 ms for the rounding, and the real rate stays below the computed one,
`60000 / interval`. An example, a night orbit in Whole Earth at a simulated 3840×2160, sped up so that the
interval is exactly 100 ms:

| Constellations | Interval | Update's duration | Period | Updates per minute, real / computed |
|---|---|---|---|---|
| on | 100 ms | 4.3 to 5.2 ms | 104.3 to 105.2 ms | 570 to 575 / 600 |
| off | 100 ms | 1.8 to 2.0 ms | 101.9 to 102.1 ms | 588 to 589 / 600 |

Each range covers the means of four runs of 100 updates, timed from the start of an update to its end and to the
start of the next, headless on the 16-CPU development host at a load average of about 5. The duration depends on the
machine and its load. It matters where the interval is short: at the cap of 30 frames per second, 33.3 ms, the
same 4.3 ms would take 11 % of the rate, and at an interval of seconds an update of a few milliseconds is far below the
digits given here.

A [boost](#boost) and a camera flight are not affected: their next update is due from the due instant of the
one before, not from its end, so they keep `maxFps` on average.

In `aboutToUpdate`, before anything is read for the picture, `EarthView` sets what the target camera depends on:
it latches the body, commits the ISS's elements and chooses the orbit an [ISS view](camera.md#the-iss-views)
flies. The update therefore shows the orbit it has committed.

The real instant of an update, at which a flight starts and from which its progress and the next update of a
[boost](#boost) are counted, is the read of the system clock that gives `t`.

**A system clock that is set.** The timer and the boost's animation run on Qt's monotonic clock; the
instants compared across a wait are readings of the system clock, which can be set back or forwards at any time.
Nothing tells the scheduler, and it does not look for it. The rule is that no wait grows by the length of a step:

- The wait under way ends as it was armed, and its end makes an update at the new clock: the picture, the camera and the
  info line's minute follow it. That wait is at most the regular interval, and with the info line at most the rest of
  the old minute. The one exception is a step back so small that it looks like a timer that fired early
  ([Info line](#info-line)).
- The next wait is computed from that update's instant, so the minute boundaries are those of the new clock.
- After a step back the timer's lateness comes out negative and counts as 0. After a step forwards it comes out too
  large and shortens the one following wait, by at most half.
- A boost and a flight end ([Boost](#boost)).
- In `orbit` the camera's longitude is a function of the instant, so the camera jumps with the clock.

On a real desktop plasmashell goes on through a step of 10 minutes back and forwards, with the info line on
([hardware-checklist.md](hardware-checklist.md#another-time-by-the-machines-clock)).

**Waiting.** An update that finds `issView` set and `issViewOrbit` still `null` ends after `aboutToUpdate`: it
cancels a flight and a boost, stops the single-shot timer and keeps a pending cut, but writes no output, requests no
frame and is not counted. The picture before it stays, and before the first update the view is black. The next
update comes when the orbit arrives, when its request fails or when the view's 2 s wait ends.

A QML `Timer` is a `QPauseAnimationJob` (qtdeclarative `src/qmlmeta/types/qqmltimer.cpp`). When only
pause jobs run in a thread, `QQmlAnimationTimer::restartAnimationTimer`
(`src/qml/animations/qabstractanimationjob.cpp`) and `QUnifiedTimer::localRestart` (qtbase
`src/corelib/animation/qabstractanimation.cpp`) stop the animation driver and start one system timer
for the time until the closest job finishes: precise below 2000 ms, coarse (a few per cent of
slack) from 2000 ms. A waiting scheduler therefore costs no per-frame ticks. If another animation
runs in the same thread (for example a panel animation in plasmashell), the timer is advanced by that
animation's ticks instead; that cost belongs to the other animation.

### Boost

`boost(durationMs)` is the hook for transitions. It posts one immediate update with `Qt.callLater`
(a posted event, coalesced when called several times in one event-loop turn). For
`durationMs > 0` it also stops the single-shot timer and runs a `FrameAnimation` until the
duration has passed. Each animation tick updates once the next update is due, up to 4 ms early (the
tolerance for vsync jitter). An update made when it was due (up to 4 ms early, or late by at most one
interval) makes the next one due `1000 / maxFps` ms after its own due instant; any other update (the
first of a boost, a posted redraw request, an update after a longer stall) makes the next one due
`1000 / maxFps` ms after itself. The updates therefore average `maxFps` per second at any display
refresh rate faster than that: measuring from the last update instead would round every interval up
to whole ticks (50 instead of 60 updates per second with ticks every 10 ms, 72 with ticks every
6.9 ms). When the duration has passed, the animation stops and the single-shot timer takes over from
the last update.

Callers in the package pass 0: every change of `orbitSpeed`, `maxFps`, `maxIntervalMs`,
`clockStart`, `timeScale`, `pixelWidth`, `pixelHeight` (and with them the device pixel ratio),
`minuteTicks` becoming true, the
item's `width` or `height`, each of the three textures (day map, night map, relief and water map, the fine or the small one)
reaching `Image.Ready` and all maps of the body drawn being complete (the update that shows the globe; the request
coincides with the last map's own, except with maps from Qt's pixmap cache), each new cloud map reaching `Image.Ready`, live or bundled (committed by that update, `CloudLayer.commit()`; the update
that commits the last map missing also shows the globe),
each `cloudMode` change, each `fineClouds` change, each `nightSky` change, each `solarEclipse` change, the star table reaching `Image.Ready` (once per
`NightSky` item) and the Milky Way map reaching `Image.Ready` (once per `NightSky` item, after the
first dark update requested it; [renderer.md](renderer.md#milky-way)), each `skyLabels` change and the
constellations' line table reaching `Image.Ready` (once per `SkyLabels` item;
[renderer.md](renderer.md#constellations-and-deep-sky-objects)), each aurora grid picture reaching
`Image.Ready` (committed by that update, `AuroraLayer.commit()`) and each removal of the grid for
staleness or its release ([aurora-data.md](aurora-data.md#swap-and-redraw)), and each new set of the
ISS's elements and their release (committed by that update, `IssOrbit.commit()`,
[iss-data.md](iss-data.md#commit-and-redraw)), each `iss` and `issPath` change, and in the [ISS
views](#the-iss-views) the table of the station's model reaching `Image.Ready` (once per `IssModel` item), the end of the
release of a detail window (this update requests the fine relief picture, and on entering an ISS view creates the model,
[renderer.md](renderer.md#the-space-stations-model)), a
failed orbit request while no elements are held, and the end of the wait for an orbit, each `detailTiles` and
`detailTileBase` change, a [detail window](#the-detail-window) whose tiles are all loaded, and a detail tile or folder that
cannot be used while the fine relief picture is not held. Measured on llvmpipe with the live server's saved maps, a new `4096x2048` and a new `8192x4096` cloud
map cost one update and one frame each, in a 384×216 and in a 3840×2160 window, and for each of two views that show the larger
file at its two sizes. The picture shown at its other size, full or half, costs one update too, and so does the larger picture held that a check has confirmed for a view
that [kept a newer smaller one](clouds.md#sharing-between-views). Any other live-cloud check that finds no new map, a failure, a cloud timer firing or a Milky Way map ending in `Image.Error` causes no
redraw; nor does an aurora check answered 304, an aurora failure while no grid is shown or one that
keeps the grid shown, or an aurora timer firing; nor does an ISS orbit answer with the same or an older
epoch, a failure or a refusal outside the ISS views or with elements held, a timer of `IssOrbit` firing, or the
orbit's record being read or written ([iss-data.md](iss-data.md#the-record)); nor does a
single detail tile arriving, a folder of tiles that cannot be used while the fine relief picture is held, or a relief picture that
cannot be read while the other one is drawn.

A change of the camera's target (the place, a view parameter, `motion`, `sunOffset`) on a running,
unpaused view starts a camera flight ([camera.md](camera.md#camera-flights)). It posts an update like
`boost(0)`; that update starts the flight from the camera last shown, so several changes in one
event-loop turn make one flight. The flight drives the boost: its end is the flight's settle instant,
`flightStartReal + flightDurationMs`, and a superseding flight replaces it (shorter or longer), while
an external `boost(durationMs > 0)` keeps its own "at least until" end; the animation runs until the
later of the two. Each update in between shows the flight's camera for the wall-clock time since the
flight started. When the boost ends and the last update was before the settle instant, one landing
update shows the exact target, ends the flight and re-arms the single-shot timer with the normal
interval; after that the flight causes no update and no frame. A target within the settling
thresholds of the camera shown makes no flight and redraws once. Before the scheduler's first update
and while paused a target change only redraws (the next update shows the target): no flight at
start-up or on resume.

The ends of a boost and of a flight are instants of the system clock. When an animation tick, an update or a new
`boost(durationMs > 0)` finds the system clock before the last update, the clock was
[set back](#scheduling), and it would reach those ends only after the length of the step. Both are then over: the tick's
update, or the posted one, lands the flight on its target and re-arms the single-shot timer. A boost or a flight that starts
after the step has its own end on the new clock. A clock set forwards past the ends ends them early in the usual way, with
the landing update for a flight; one set forwards by less shortens them by the step. A step back by less than the time since the
last update is not noticed and lengthens them by its own size, at most a frame's interval on a machine that keeps up.

While a `FrameAnimation` runs in a window that is the only exposed window of its render thread's
loop, Qt Quick's threaded render loop requests a new frame after every animation tick
(`QSGThreadedRenderLoop::polishAndSync`, qtdeclarative
`src/quick/scenegraph/qsgthreadedrenderloop.cpp`), so during a boost frames follow the display's
refresh rate while scheduler updates follow `maxFps`. In the headless test, a 400 ms boost at
`maxFps` 30 made 12 scheduler updates and 41 swapped frames (Xvfb has no vsync).

## Info line

The info line ([settings.md](settings.md#info-line), `package/contents/ui/InfoLine.qml`) shows the
time to the minute without a timer or clock read of its own: `WallpaperView` sets the view's
`minuteTicks` while the line is switched on, and the scheduler then

- writes `minuteMs`, the start of the minute of the instant shown (`pacing.mjs` `minuteFloor`), in
  every update; the line's text is a binding on it;
- arms the single-shot timer after each update with the shorter of the regular wait and the time
  until the clock reaches the next minute boundary (`msToNextMinute(timeMs) / timeScale`, plus 1 ms so
  that the clock has passed it). The lateness compensation shortens only the regular wait. When the
  boost ends, the same rule applies from the last update;
- when the timer armed for a boundary fires before the clock has reached it, because Qt's coarse system timer
  from 2000 ms may fire early, re-arms for the remainder without an update and without a frame. It does so only for a
  remainder of at most 5 % of the wait the timer was armed with, at least 50 ms and at most 1000 ms
  (`pacing.mjs` `EARLY_FIRING`, `earlyFiringWaitMs`), and updates at once for a longer one. Qt rounds such a timer by at
  most 5 % of its interval below 20 s and to whole seconds from 20 s (qtbase `src/corelib/kernel/qtimerinfo_unix.cpp`),
  so a longer remainder means that the system clock was set back, and waiting for it would stop the picture for the
  length of the step.

The line's place is a binding too. `main.qml` passes the area that Plasma's panels leave free
(`ContainmentItem.availableScreenRect`) to `WallpaperView.freeArea`, and Plasma signals every change of a panel or the
screen; switching a panel's floating on or off is signalled only for `availableScreenRegion`, so the binding reads that
too. A change moves the line with one frame of the scene graph and no update of the scheduler: no timer, no clock
read, no search for a pass, also while the view is paused.

After the [system clock is set](#scheduling), back or forwards, the line shows the new time with the next update, which
comes when the wait under way ends. If the new clock passes a minute within that wait, the line changes with that update
too. From then on the line changes on the minutes of the new clock. A step back that leaves a remainder within the
limit cannot be told from an early firing and delays the update by its own size.

The update at a boundary is a normal update: the globe and the text change in the same frame. During
a boost or a flight `minuteMs` follows each update. With a frozen clock (`timeScale` 0) no boundary
comes and the regular wait applies. Switching `minuteTicks` on posts one update (`boost(0)`), so the
line shows the current minute at once; switching it off clears `minuteMs` and re-arms a timer that
was waiting for a boundary with the regular wait, without an update. While the line is off,
`WallpaperView` does not load `InfoLine.qml`, the scheduler writes no `minuteMs` and arms exactly as
without the feature; while the view is paused nothing runs (below).

With the line shown, every minute boundary forces one update and the updates restart from it, so a
camera whose regular interval is `I` ms (simulated time) makes `ceil(60000 / min(I, 60000))` updates
per minute (`pacing.mjs` `framesPerMinuteWithMinuteTicks`) instead of `60000 / I`. Computed for the
Whole Earth view and the defaults, by day and without the space station in view:

| Screen | `fixed` | `sun` | `orbit` |
|---|---|---|---|
| 1920×1080 | 2 (1.461 without the line) | 2 (1.465) | 141 (140.24) |
| 2560×1440 | 2 (1.948) | 2 (1.953) | 187 (186.99) |
| 3840×2160 | 3 (2.922) | 3 (2.930) | 281 (280.48) |
| 2160×3840 | 3 (2.922) | 3 (2.930) | 281 (280.48) |

A frozen clock or a still orbit waits `maxIntervalMs` (60 000 ms) without the line and makes 1 update
per minute with it. With [the Sun](#the-sun) in Whole Earth (`fixed`, the granulation) it is 7 at
1920×1080 (6.70 without the line) and 14 at 3840×2160 and 2160×3840 (13.39); measured headless
(`tests/pacing/tst_infoline.qml`, 30 simulated seconds per real second, 3840×2160) 14 updates in each
simulated minute and one text change per minute.

Measured headless (`tests/pacing/tst_infoline.qml`, Whole Earth, `fixed`, the clock at 60 simulated
seconds per real second, 5 whole simulated minutes counted), updates and swapped frames per simulated
minute. Counting starts at the first minute boundary after the first frame drawing the decoded maps
and the frame of the update at the new clock have been swapped; the frames are those of the updates
inside the counted minutes:

| Screen (simulated) | Line on: updates | Line on: frames | Line off: updates | Line off: frames |
|---|---|---|---|---|
| 1920×1080 | 2.00 | 2.00 | 1.60 | 1.60 |
| 3840×2160 | 3.00 | 3.00 | 2.80 to 3.00 | 2.80 to 3.00 |
| 2160×3840 | 3.00 | 3.00 | 2.80 to 3.00 | 2.80 to 3.00 |

The updates match the computed rates (without the line each minute holds a whole number of updates
of a rate that is not one, for example 2,1,2,1,2 at 1.461; at 2.922 five minutes hold 14 or 15,
depending on where the counted minutes fall). The headless window swapped exactly one
frame per scheduler update, with and without the line; the frame counter on real hardware reports
both counts ([measurement.md](measurement.md)).

**Solar-eclipse notice.** While a solar eclipse is in progress anywhere on the Earth (`shadow.mjs`
`solarEclipseInProgress` at `minuteMs`), the line ends with "Solar eclipse in progress", also when
the shadow is not in frame. The notice is part of the line's binding on `minuteMs`, so it appears and
disappears on the minute ticks: at the first minute boundary at which the eclipse is in progress and
at the first one at which it is not. It adds no timer and no update; with the shadow out of frame
the updates per minute stay those of the table above.

**Lunar-eclipse notice.** From the umbra's first contact with the Moon (U1) to its last (U4)
(`shadow.mjs` `lunarEclipseInProgress` at `minuteMs`), the line ends with "Lunar eclipse in
progress", in every view, at the solar notice's place (the two never coincide). It switches on the
minute ticks in the same way, adds no timer and no update; measured through `WallpaperView` in Whole
Earth and in the Earth & Moon view with the clock warped across U1 and U4 of 2025-03-14
(`tests/pacing/tst_earthmoon.qml`), the notice appears at 05:10 UT (NASA's U1 05:09:33) and
disappears at 08:49 UT (U4 08:47:48), with 3 and 2 updates per simulated minute, the views' rates with
the minute ticks.

**Night-side note.** With another body in "As seen from the Earth", while less than 6 % of its disc is
lit as seen from the Earth (`bodylook.mjs` `litFromEarth` of the state at `minuteMs`), the line adds
"almost exactly between the Earth and the Sun – we see its night side (… % lit)" after the distance.
It switches on the minute ticks like the eclipse notices and adds no timer and no update. The raised
night side of Venus and Mercury that goes with it ([renderer.md](renderer.md#other-bodies)) follows
the scheduler's instant and motion and adds no pacing term either.

**ISS passes.** With the station on (`iss`) and the Earth shown, the line tells when the station can next be
seen from the place ([iss.md](iss.md#visible-passes)). Each scheduler update that draws asks `isspasses.mjs`
`passWatch` once, with the live orbit, the place and the update's instant, and `EarthView.issPass` holds the
answer. It searches only when

- there is no earlier search: at the start, and after the line, the station, the Earth or usable elements
  come back;
- the elements are new;
- the place has moved to another 0.01° step;
- the pass found ended a second or more ago;
- the last search found nothing and is 6 hours old;
- the clock stands before the last search.

Everything else is a comparison of a few numbers. A search never asks for an update: it runs in one that is
made anyway, at the latest on the next minute boundary, so it adds no update, no frame and no timer, and
nothing runs while the view is paused. A change of the place posts an update itself except in the Earth & Moon
view and the ISS views, where the next update picks it up. The minutes until a pass and "now" are part of the line's
binding on `minuteMs`, so they switch on the minute ticks; the text changes to the next pass with the first
update a second or more after the end of the last one. The orbit is the view's one shared object of the live
elements, never the fallback orbit.

A search takes 1.4 ms at the median and 5.4 ms at most in Qt's JavaScript engine on the development computer,
measured over 152 places every 10° of latitude and 45° of longitude at one instant (`tests/qml/tst_iss.qml` logs
both). It is slowest where it finds nothing in the 3 days. Prague with new elements every 12 hours makes 10 searches in 3
days, 3.3 a day (`tests/node/isspasses.test.mjs`). Measured through `WallpaperView` with a standing clock
(`tests/pacing/tst_infoline.qml`), each change that leads to a search makes one update and one frame, as the
same change without a search does.

**The note of the ISS views.** While an [ISS view](#the-iss-views) flies the fallback orbit (`shownIssView` not
empty and `issLive` false), the line says "ISS: not the live position". Both change only with the scheduler's
updates.

## Pause

`pauseState` in `pacing.mjs` combines the signals below; any one pauses the view and adds its
reason to `pauseReasons`. When `paused` becomes true the scheduler stops the single-shot timer and
ends any boost and any camera flight (so the `FrameAnimation` stops): nothing wakes up while paused, and an update posted
before the pause does nothing. When it becomes false the scheduler makes one synchronous update at
`now()` (so it coalesces with any frame the state change itself causes) and then schedules
normally. Settings changed while paused take effect with that update.

**The frame of the pause itself.** Stopping the last running timer of the process makes Qt Quick's render loop draw one frame. It
repeats the picture; with another view running, or any other QML timer, there is none.

**A map that arrives while paused.** Qt Quick itself draws one frame when an `Image` in the window finishes loading, also
a hidden one's. While paused that frame repeats the picture shown, without an update, because every layer takes a new map over only in
an update: the resume's update shows it. Which maps cost that frame depends
on where they load:

- **In the window, one frame each:** the Earth's day and night maps and, while neither relief picture is drawn, its relief and
  water map, another body's map and Saturn's ring
  strip, the Moon map of the Earth & Moon view and that of the night sky, the Milky Way map, the star table, the
  constellations' line table and the table of the space station's model.
- **Outside the window, no frame:** the cloud maps ([clouds.md](clouds.md#swap-and-redraw)), the auroras' grid
  ([aurora-data.md](aurora-data.md#swap-and-redraw)), the Sun's picture
  ([sun-image.md](sun-image.md)), the [detail tiles](#the-detail-window) and a relief picture that takes the place of the one drawn.
  Such an `Image` has no visual parent until an
  update commits it.

**The clouds.** Nothing about them changes on screen while paused. A bundled map that was loading at the pause, a live map whose file had
arrived by then, and the map that a change of the mode asks for are prepared meanwhile; the clouds switched off stay until the resume; and the info line's
"Live clouds" follows the picture. The resume's one update shows the change. A mode changed and changed back while paused loads nothing and changes nothing. A
paused view causes no live-cloud request and runs no cloud timer, and a transfer that no other view needs is
aborted ([clouds.md](clouds.md#pause-and-resume)).

### Signals

| Signal (QML expression) | Reason | Source | Desktop (plasmashell) | Lock screen (kscreenlocker_greet) |
|---|---|---|---|---|
| The scheduler item's effective `visible` (false when the view or an ancestor is invisible) | `item-hidden` | Qt `Item::visible` | Used; the pause is confirmed by the headless tests; whether plasmashell ever hides the wallpaper item has not been examined on real hardware | Used; not examined on real hardware |
| `Window.window === null` | `no-window` | Qt `Window` attached type: `window` | Used; whether the item is ever outside a window while it exists has not been examined on real hardware | Used; not examined on real hardware |
| `Window.visibility === Window.Hidden` | `window-hidden` | Qt `Window` attached type: "If the item is not shown in any window, the value will be Hidden" | Used; the pause is confirmed by the headless tests (xcb). plasma-workspace `shell/desktopview.cpp` `DesktopView::setScreenToFollow` hides and re-shows the layer-shell window when it moves to another output | Used. kscreenlocker `greeter/greeterapp.cpp` shows one `QQuickView` per screen and does not hide it while locked |
| `Window.visibility === Window.Minimized` | `window-minimized` | `QWindow::Visibility` | Used; a layer-shell desktop window is not minimized in normal use; not examined on real hardware | Used; not examined on real hardware |
| `Application.state === Qt.ApplicationSuspended` | `app-suspended` | `Qt::ApplicationState` | Used, but never raised: Qt's `wayland` and `xcb` platform plugins lack `QPlatformIntegration::ApplicationState` (`QWaylandIntegration::hasCapability`, `QXcbIntegration::hasCapability` in qtbase), so `QGuiApplicationPrivate::processFocusWindowEvent` reports only Active and Inactive | Same |
| `Application.state === Qt.ApplicationHidden` | `app-hidden` | same | Used, never raised (same reason) | Same |
| `pauseRequested` | `requested` | this component | Used | Used |

Not used:

- `Application.state === Qt.ApplicationInactive` and `Window.active`: they only say that no window
  of the process has keyboard focus, which is the normal state of a desktop wallpaper.
- Window exposure: `QWindow::isExposed()` and `QQuickWindow::exposeEvent()` have no QML property or
  signal (the `Window` attached type lists `active`, `activeFocusItem`, `contentItem`, `height`,
  `visibility`, `width` and `window`).
- libplasma's `WallpaperItem` exposes `pluginName`, `configuration`, `contextualActions`, `loading`
  and `accentColor` (its QML type information in the dev shell) and nothing about the screen being
  off, the session being locked or the desktop being covered.
- The greeter's `org.kde.kscreenlocker` `LockscreenState` singleton is provided by the greeter
  process (kscreenlocker `greeter/greeterapp.cpp`), not by plasmashell, so the same package cannot
  rely on it on the desktop.
- Screen off (DPMS), session locked and desktop covered have no QML signal on either host. With the session locked,
  and with the screen off, the desktop's frame counter says `paused=false` (GTX 1080, OpenGL ES, [measurement.md](measurement.md)).
  On the RX Vega 64 under OpenGL the desktop goes on with its updates in a locked session too ([below](#compositor-baseline)).

Detection of maximized or fullscreen windows (task-manager models, window lists) is not built, nor a
heuristic that pauses when frames stop being swapped; the latter is an option once measurements on
real hardware show a remaining cost.

### Compositor baseline

On Wayland, a surface that the compositor does not show (covered, locked, screens off) gets no frame
callbacks. QtWayland waits for a callback for at most 100 ms (`mFrameCallbackTimeout`,
`QT_WAYLAND_FRAME_CALLBACK_TIMEOUT`), then marks the window not exposed
(`QWaylandWindow::calculateExposure`, qtbase `src/plugins/platforms/wayland/qwaylandwindow.cpp`),
and the threaded render loop stops rendering it (`QSGThreadedRenderLoop::exposureChanged` →
`handleObscurity`). The scheduler's timer is not tied to exposure: it keeps firing at the computed
interval and runs the update's JavaScript (a few property writes and bindings) without a frame
being drawn. Nothing in pure QML reports this state.

KWin 6.8.4 does withhold the callbacks while the session is locked and while the screen is off (GTX 1080, OpenGL ES,
[measurement.md](measurement.md)): the desktop's window swaps no frame, `fpm=0.0`, and the scheduler goes on, with
`updates_pm` 18 to 19 in the dark default view and `paused=false`. On an AMD card (RX Vega 64, OpenGL) the desktop's lines in a locked session read `fpm` 0 to 4 at 2 to 3 updates. Whether it does so for a desktop covered by a maximized window has not
been examined. In a locked session with the desktop in an orbit plasmashell takes 1.22 % of one core (RX Vega 64, OpenGL,
[measurement.md](measurement.md#run-a-scenario), scenario 6). The remaining cost with a covered desktop and with the screen off
has not been measured (scenarios 3, 4 and 7).

When Earth Live is also the lock-screen wallpaper, locking starts a second set of instances in the
greeter process (one per screen), which run their own schedulers beside those of the desktop's instances.

## Timers in the package

In `RedrawScheduler.qml`, `CloudLayer.qml`, `SunImageLayer.qml`, `AuroraLayer.qml`, `IssOrbit.qml` and
`EarthView.qml`; nothing else in the package has a `Timer`,
`FrameAnimation`, `Behavior` or running animation. Camera flights add none: they run on the boost's
`FrameAnimation`. The info line adds none either: it has no timer object of its own, and the redraw
`Timer` fires on its minute boundaries (the row below); the search for the station's next visible pass runs
inside the scheduler's updates. The night-sky items (`NightSky.qml`,
`StarField.qml`, `MilkyWay.qml`, `SkyBodies.qml`, `SkyLabels.qml`) add none: they change only on the
scheduler's updates; the Moon's day term is evaluated inside the scheduler's update. The space station's
layer (`IssLayer.qml`) adds none: marker, label and path change only on the scheduler's updates, and the
marker's term is evaluated inside them. The station's model (`IssModel.qml`) adds none: `EarthView`
updates it on the scheduler's updates. The solar eclipse adds none: its shadow and its notice change only on the scheduler's updates
and its minute ticks; nor do the lunar eclipse and the Earth & Moon view, whose camera, Moon and
notice change only on the scheduler's updates and its minute ticks. `SkyLabels.qml` lays its names and symbols out once per update, flight ticks included, and
from no change handler or `Qt.callLater`. `DetailTiles.qml` and `DetailFolder.qml` add none: they wait for a frame, a folder
listing and files, never for a time. The aurora layer's `WorkerScript` has no timer: its
request ends with its reply or the layer's request `Timer`. The settings page has no
timer.

While no place is chosen, `TimeZoneSource.qml` connects a Plasma5Support `DataSource` to the time
engine with interval 0, so the engine never polls it ([place.md](place.md#time-zone-plasma5supports-time-engine)).
The engine posts one-shot, zero-interval events when it loads and when its data changes, and
otherwise waits for D-Bus time-zone change signals and clock-skew notifications (plasma5support
`src/plasma5support/dataengine.cpp`, `src/plasma5support/datacontainer.cpp`,
`src/dataengines/time/timeengine.cpp`); an unpolled source starts no periodic timer.

| Object | Interval | Runs | Why it is not polling |
|---|---|---|---|
| Redraw `Timer` (`repeat: false`) | the redraw interval, `1000 / maxFps` … `maxIntervalMs` | re-armed by every update; stopped while paused or boosting | it fires only when the picture has moved one device pixel (or the maximum interval has passed) |
| Redraw `Timer`, info-line minute boundary | at most until the next minute boundary of the clock, ≤ 60 000 ms real (at `timeScale` 1) | only while the info line is shown (`minuteTicks`) and the view is not paused; armed with the shorter of this and the redraw interval | it fires when the line's text changes, at most once per minute more often than the redraw interval alone; an early firing, by at most 5 % of the wait (50 to 1000 ms), re-arms without an update |
| Boost `FrameAnimation` | every animation tick (vsync) | only while a `boost(durationMs > 0)` or a camera flight lasts and the view is not paused | bounded by the transition's duration or the flight's settle instant |
| Debug log `Timer` (`repeat: true`) | `debugLogPeriodMs`, default 60000 ms | only while `debugFrameCounter` is true; started again by the update that shows another view, body, place or motion ([What a line holds](#what-a-line-holds)) | off by default; at most one log line per period |
| `CloudLayer` check `Timer` (`repeat: false`) | the time until the hub's next live-cloud deadline for the view's map, converted to real time (`/ timeScale`): up to one 3-hour window, or a backoff of 1 to 60 minutes | only while the view is in `live` mode, not paused and has a future deadline; not with a frozen clock (`timeScale` 0) | it fires when a check is due ([clouds.md](clouds.md)); a firing that finds nothing due only re-arms |
| `CloudLayer` request `Timer` (`repeat: false`) | 120 s (real time) | only while a live-cloud request is in flight whose limit the hub has given to this view, which is not paused | the time limit of that one request; stopped when the file has arrived; another view that is not paused takes it over |
| `SunImageLayer` check `Timer` (`repeat: false`) | the time until the agent's next deadline for the Sun's live image, converted to real time (`/ timeScale`): up to one check interval (30, 60 or 180 minutes), or a backoff of 1 to 60 minutes | only while the Sun is shown with the live image on, the view is not paused and a deadline lies ahead; not with a frozen clock | it fires when a check is due ([sun-image.md](sun-image.md)); a firing that finds nothing due only re-arms |
| `SunImageLayer` request `Timer` (`repeat: false`) | 120 s (real time) | only while a live-image request owned by the view is in flight (its GET and the readback of the picture's disc) | the time limit of that one request; stopped when it completes |
| `AuroraLayer` check `Timer` (`repeat: false`) | the time until the agent's next deadline for the aurora forecast, converted to real time (`/ timeScale`): up to one 30-minute window, a backoff of 1 to 60 minutes, or the staleness instant of the grid shown | only while the Earth is shown with `auroras` on, the view is not paused and a deadline lies ahead; not with a frozen clock | it fires when a check is due or the grid shown becomes stale ([aurora-data.md](aurora-data.md)); a firing that finds nothing due only re-arms |
| `AuroraLayer` request `Timer` (`repeat: false`) | 120 s (real time) | only while an aurora request owned by the view is in flight | the time limit of that one request; stopped when it completes |
| `IssOrbit` check `Timer` (`repeat: false`) | the time until the agent's next request for the ISS's orbit, converted to real time (`/ timeScale`): up to 24 hours (the next 12-hour window's offset, or the pause after a refusal), or a backoff of 1 to 60 minutes | only while the Earth is shown with `iss` or `issWanted` on, the view is not paused and a request lies ahead; not after two refusals in a row, not with a frozen clock | it fires when a request is due ([iss-data.md](iss-data.md)); a firing that finds nothing due only re-arms |
| `IssOrbit` request `Timer` (`repeat: false`) | 30 s (real time) | only while an orbit request owned by the view is in flight | the time limit of that one request; stopped when it completes |
| `EarthView` wait `Timer` (`issWaitTimer`, `repeat: false`) | 2 s (real time) | only while an [ISS view](camera.md#the-iss-views) waits for an orbit and the view is not paused | it ends the wait: one update shows the fallback orbit; stopped when an orbit arrives, the view is left or paused |

## Frame counter

With `debugFrameCounter` true, a `Connections` on the window's `frameSwapped` counts the frames the
window actually swapped and the scheduler counts its updates; every `debugLogPeriodMs` one line is
written with `console.info` and the counts restart. A change of the view or the body starts the period again
([What a line holds](#what-a-line-holds)):

```text
earthlive-pacing app=<Application.name> screen=<Screen.name> fpm=<frames per minute> updates_pm=<updates per minute> interval_ms=<current interval> paused=<true|false> reasons=<comma-separated reasons or ->
```

`app` tells the desktop (`plasmashell`, set by `KAboutData` in plasma-workspace `shell/main.cpp`)
from the lock screen (`kscreenlocker_greet`, `QCoreApplication::setApplicationName` in kscreenlocker
`greeter/main.cpp`), which can show an instance on the same screen name. The window counts frames,
so two instances in one window would count the same frames; each screen has its own window on both
hosts. The rates are the counts over the period's length by the system clock, taken as at least `debugLogPeriodMs`, so a
clock set back within the period does not inflate them; one set forwards makes that one line too low.
The counter keeps logging while paused (the measurement needs the zero). With the counter
off there is no connection to `frameSwapped`, no log timer and no per-period counting.

### What a line holds

Every line belongs to one view of one body. For a steady rate **read from the second line after a start or a change**: the
first one can hold a few updates more, or two settings.

- **A change of what the camera shows** starts the period again, with the update that shows it: another view or body, and
  another place, motion, sun offset or camera entry. During a camera flight every update does so, and the period
  begins with the one that lands. So no line holds two views or a flight; the first line comes a full period after the
  change or the landing at the earliest, and a view shown for less than a period gives no line. What was counted in the
  discarded period is in no line. In a view that places its own camera (Earth & Moon, the ISS views) a change of the
  place, the motion or a camera entry shows nothing new and leaves the period alone, and while an ISS view waits for its
  orbit the period of the picture before it goes on.
- **The first line after such a change** can hold a few updates more than the next ones: those that bring in what the new
  view or body loads, such as its maps, the live cloud map, the detail tiles or the station's orbit. One frame that was
  requested before the change can also be counted after it.
- **Any other setting** (the night sky, the info line, the frame-rate limit, the orbit speed, the auroras, the station, the
  clouds) leaves the period alone. The line of the change mixes the rates before and after it by their shares of
  the minute, while its `interval_ms` is that of the end.
- **The first line of a start** also holds the updates that bring the picture in, at most one for each of these causes:
  the scheduler's first; the inputs set while the view is being built (their change handlers post one together); the
  station's orbit; the day map; the night map; the relief and water map; the clouds. Requests in one turn of the event loop
  are one update, so 4 to 7 were seen headless, all before the globe is shown or with it. Such a line has 3 to 6 updates
  more than the next ones. An orbit that arrives after the globe costs its one update then.
- **With the info line** the updates begin anew at every [minute of the clock](#info-line), and the counter's minute begins
  at any second of it, so a line can hold one update more than the fullest minute of the clock.

**On the lock screen `fpm` is not the wallpaper's rate.** It is about `2 · updates_pm + 120`:

- Plasma draws the wallpaper through its `WallpaperFader` (plasma-workspace `lookandfeel/components/WallpaperFader.qml`),
  whose `ShaderEffectSource` is live, and a change inside such a source costs the window a second frame for every update.
- The rest, about two frames a second, is the greeter's own. In the first line, in which the lock screen appears, it is
  about 160 instead of 120.

With hundreds of updates a minute some of these frames fall together: headless, `orbit` in Whole Earth made 451 updates and
999 to 1007 frames. So compare `updates_pm` there ([measurement.md](measurement.md#check-the-frame-counter)).

### The counter's signal

`frameSwapped` is emitted on the scene graph's render thread (`QQuickWindow::frameSwapped`); QML
receives it on the GUI thread because `QQmlData::signalEmitted` (qtdeclarative
`src/qml/qml/qqmldata.cpp`) marshals signals emitted from another thread to the object's thread.

## Tests

### Following updates

A rate in the pacing tests is checked on a number of scheduler updates, however long they take, not on a count over a
fixed real time. A machine too busy to run the GUI thread in time makes the updates late, and a count would measure the
machine. The files that check rates each have `followUpdates` and `checkRate` (`checkOrbit` in `tst_skylabels.qml`):
after a drain they record the updates the rule makes in 2 s, 20 at the usual 100 ms, in the scheduler's `frameRequested`,
where `intervalMs` and `timerIntervalMs` are still those of the update before. Then

- every update's interval is the rule's, computed in the test from the package's modules for the instant of that update
  (a late machine's sped-up clock moves on, and with it a rule that depends on the instant);
- every timer was armed with at most that interval, rounded up, and at least half of it, rounded down: an update's
  lateness shortens the next wait by at most half ([Scheduling](#scheduling));
- every update is recorded once, and there are at most `1.1 · elapsed / shortest interval + 1` of them;
- the frames are within 2 of the updates, because one can be in flight at each end.

So too slow a timer, too fast a one and frames drawn without an update each fail, and only a hang limit of 30 s depends
on the real time. An update that changes nothing in the picture does not show in the number of frames: arming the timer
again makes Qt draw a frame all the same. `tst_pacing.qml` (per motion mode and size, and the maximum interval) and
`tst_sun.qml` count frames over 2000 ms.

**The frame a pause draws of its own.** Stopping the redraw timer makes Qt start its animation driver and stop it again,
and the threaded render loop requests a frame of every window when the driver starts. That frame has nothing changed in
it. It usually coincides with one requested anyway; when the frame of the last update is still to be drawn at the
pause, the driver is found running while that frame is prepared, and the pause's own follows as a second one. A
paused window therefore starts after two drains where the pause can come that close after an update: the first can end
with the update's frame, and the second, requested at least 50 ms after the pause, ends after the pause's own.

### The tests

- `tests/node/fromearth.test.mjs`: the `fromEarth` camera against the Horizons fixtures, its rates
  against independent ±1 min differences and the rotation (no aliasing), the max rule, the sky's
  term in `fromEarth`, and the Earth's functions unchanged. `tests/node/bands.test.mjs`: `bandPhase`
  at fixed instants, `bandIntervalMs` against an independent computation from `maxRadPerCycle` per
  body, view and orientation, `Infinity` without the term, the clamps, no clock read, and the
  exposure with the light-time.
- `tests/pacing/tst_bodies.qml`: the band term for Jupiter and Saturn and its absence otherwise
  (`test_bandTerm`, on the updates the rule makes in 2 s, checked as [described above](#following-updates); where it
  makes none, as for Mars and the Moon, the armed timer and at most the rule's frames in 2 s), zero updates and frames
  while paused and the band's rate after the resume (`test_bandPaused`), a toggle while running
  (`test_bandToggle`) and the `fromEarth` rate (`test_fromEarthRate`: 20 updates, however long they take, each with the
  rule's interval at its instant and a timer armed with at most that, no more of them than the rule allows in the time
  that passed, and a frame for each, within 2), besides the switch, the release
  order and the rates of [Other bodies](#other-bodies).
- `tests/node/pacing.sun.test.mjs`: the Sun's motions (`fixed` 0, `orbit` the orbit speed), the
  granulation's image speed and interval per view at four sizes (the report lines are the table of
  [The Sun](#the-sun)), the orbit term dominating at the default speed and equal to the Earth's orbit
  interval, no floor (a frozen clock waits `maxIntervalMs`), the term off giving `maxIntervalMs`, the
  Earth's and the other bodies' results unchanged, the input checks and no clock read; expected values
  derived in the test from upstream's constants and `camera.mjs` `VIEWS`.
- `tests/pacing/tst_sun.qml`: the Sun's rate in Whole Earth and Close-up at both 4K orientations in
  `fixed` and once in `orbit` (the time warp making the interval 100 ms, the count over 2000 ms in the
  band above), the max-interval band with a frozen clock, the phase (`sunPhase` of the scheduler's
  instant after each of three updates), zero updates and frames and a still phase while paused and one
  update and one frame on resume, the switches Earth → Sun → Earth and Saturn → Sun → Mars (cuts; the
  frame without a globe and exactly one update to the Sun; release before load; only the shown body's
  maps held; nothing afterwards), a switch while paused, the night sky with the Sun (never dark,
  the Milky Way map never requested, the interval the one without the sky), and a picture of the disc
  (the fixtures `build/pacing/fixtures/sun-picture-<n>.png`, as the live image is shown): the
  maximum interval and its band instead of the granulation's (back to the granulation's without it),
  exactly one update and one frame per new picture and none between with a frozen clock, a picture
  set while paused drawn only by the resume's single update, zero updates and frames while paused,
  and both pictures released on the Earth and loaded again on the Sun. The live image's requests are
  tested against a loopback server ([sun-image.md](sun-image.md#tests)).
- `tests/clouds/tst_aurora.qml`: against a loopback stand-in for NOAA, one update and one frame per new
  aurora grid, none for a 304, zero updates and frames while paused (a request in flight aborted), a
  grid ready while paused committed by the resume's single update, and the staleness removal as one
  update ([aurora-data.md](aurora-data.md#tests)).
- `tests/clouds/tst_iss.qml`: against a loopback stand-in for CelesTrak, one update and one frame per new
  set of the ISS's elements, none for the same or an older epoch or an unusable answer, zero updates and
  frames while paused (a request in flight aborted), and elements that arrive while paused committed by the
  resume's single update ([iss-data.md](iss-data.md#tests)).
- `tests/clouds/tst_issstore.qml`: an answer that is written to the file and brings no new set, with zero updates
  and frames; nothing is written while paused.
- `tests/pacing/tst_aurora.qml`: the rates of [Auroras](#auroras): every view of `Camera.VIEWS` in
  every motion mode and the Earth & Moon view at 3840×2160 and 2160×3840, each created with the clock
  standing still and the strong grid committed (`auroraGridImage`, the term on), drained, then warped
  so that the rule's interval is 100 ms and drained again; 20 updates are checked against the rule, which has no
  aurora input ([Following updates](#following-updates)), with the auroras on and then 20 with them switched off on the
  same view. Zero updates and frames
  while paused with a grid committed, no aurora timer running; a picture arriving during the pause,
  ready while paused, committed only by the resume's single update and frame; exactly one update, one
  frame and one commit per new picture (also the grid without a cell of at least 4 %, which switches
  the term off), the old picture released, and nothing after the last; and the stale-forecast removal
  through the loopback server that `tools/pacing-test.sh` starts for this file (a local picture is never
  stale): one update and one frame for the fetched file, a 304 two seconds before Forecast Time +
  30 min, the clock started from there, the removal as one update and one frame, then nothing and no
  further request. Every counted or zero-frame window starts after `drainFrames`. Its
  `cleanupTestCase` checks that every request of the aurora agent was a GET to the loopback server and
  that no live-cloud request was made.

- `tests/node/detail.test.mjs`: the [detail window](#the-detail-window)'s module. The window of every place in steps of 5°, the
  move rule on both sides of its limit and across ±180°, no flip back, one revolution in Close-up and Horizon in both
  directions, the centre, and when tiles are wanted.
- `tests/pacing/tst_detailtiles.qml`: the redraws, the order of releases and requests, the files of a detail window and the relief
  picture held, on generated tiles. The clock stands still; an orbit is moved by setting it, one update without a flight. In every
  recorded case, after every event: the fine relief picture is not held while a tile is, and between the release of the one and the
  request of the other lies a frame synchronised and swapped. Counted: the first
  window (three updates, two or three frames, eight files, then nothing), the tiles switched off or the orbit made too fast (three
  updates, two or three frames, the fine picture alone at the end), and six replacements (a column east, west and over ±180°, a
  jump, other rows, another folder), each with exactly two updates and two frames, no change of the relief picture, its events in the
  order release, update,
  frame synchronised, frame swapped, request, and never more than eight files held; tiles switched off and on, and a close
  view left and entered, by two updates without a frame in between; a move back while the next tiles load. The first request:
  a view that starts in Horizon asks for the small picture and tiles only, one in ISS Chase, Earth & Moon, Whole Earth or a fast orbit for the
  fine one only, also when it is created paused; so does the return from Mars. While the loopback server keeps the small picture back: a
  move, another folder, a missing one, the switch, Earth & Moon, Mars and another URL, each ending with its window or without tiles
  and with the right picture.
  In a paused view, not one frame when the small picture, the tiles or the fine picture arrive after all frames have been drawn, and the
  resume's update takes each up; a pause during the load and one right after the release; an
  input changed while the column shared with a window that failed is still drawn;
  a flight from Europe to Australia (one window) and to Whole Earth (none); a revolution in steps of 10°; the orbit limit on
  both sides, and a speed changed on a running orbit; each folder that cannot be used, with its warnings, its updates (one where files are
  missing, four where a tile is damaged or of another size), the fine picture at the end, other windows and
  the changes that try again; a small, a fine and a first relief picture that cannot be read; complete, incomplete and missing folders at
  paths with characters that mean something in a URL
  (`#`, `?`, `%`), a space and letters outside ASCII; a damaged tile in the next window; a folder deleted while its
  window is shown; two views, one with the small and one with the fine picture and then the other way round; and Mars, the Sun, Earth & Moon and
  the ISS views entered and left. With a window shown the update that
  enters an ISS view creates no station's model, and exactly one more does, after a frame synchronised after the release has been
  swapped; without one the first update does. Every counted or zero-frame window starts after
  `drainFrames`. A pause may draw one frame itself.
- `tests/node/pacing.iss.test.mjs`: [the ISS marker's term](#the-iss-markers-term). The marker's speed
  against the difference of two places projected with the camera's own basis, in `fixed`, `orbit` and
  `sun`; the interval at one and two device pixels per logical pixel, sped-up, reversed and frozen clocks
  and at both clamps; the search for a hidden marker in every eighth of the base interval; the rule
  stepped through passes in Whole Earth, Close-up, Horizon in portrait and Earth & Moon; the table of a day
  (its report lines `iss day …`), each mean, highest rate and speed within its bound; the updates with the info line's
  minute tick over a day, in a minute of the clock and in any 60 s; the intervals of five minutes within 10 ms of those a
  lock screen on real hardware logged, and the 11 to 13 updates of any 60 s within them; input checks and no
  clock read. Of the [ISS views](#the-iss-views) it tests the ground's speed against points projected in the test
  and against a grid of 41 × 41, the day's table, that the stars are slower at every minute, the updates a steady view
  makes, the new poses in any 60 s with and without an edge of the Earth's shadow (the pose rule's constants are kept in
  the test, because Node cannot load `IssModel.qml`; `tst_issmodel.qml` checks the product against the same numbers), the interval's
  clamps and time scale, an orbit that has ended, and the same checks.
- `tests/pacing/tst_issmarker.qml`: the same term in the scheduler, with the setup of
  `tst_pacing.qml`, a real element set through `issElementsOverride` and the closed port of
  `http://127.0.0.1:9` as `issUrl`. The windows of [Rates with the marker](#rates-with-the-marker):
  every update has the rule's interval at its instant and arms the timer with at most that and at least half of it, the
  updates are at most 8 % (at least 3) more than the rule stepped through the window, the frames within 2 of the updates,
  one evaluation per update. That the marker makes the redraws clearly more frequent is checked on the intervals: the
  globe's, summed over the updates' instants, is 1.4 to 1.6 times the updates' own. When no update is late that is the
  ratio of the updates with and without the station (2.0 in Whole Earth, 1.7 in Close-up, 2.6 in Horizon in portrait),
  and a late machine changes the count but not the intervals. The start of a lock screen with the minute ticks, the bundled
  clouds and the package's maps, at real time: until the globe and the marker are shown at most seven updates, one for each
  [cause](#what-a-line-holds), and after that only the timer's; an orbit that arrives after the globe costs one update and
  one frame. An update counts as posted when it comes before the timer armed by the one before it can have fired. Earth & Moon with the marker
  shown and hidden; `issPixelScale` 2 doubles the step; `iss` off, `issWanted` alone and unusable elements
  give the globe's interval exactly, without an evaluation; new elements, `issPath` and `iss` cost one
  update and one frame each; paused with the marker in view nothing happens for 2 s nor for changed inputs,
  and the resume makes one update; with Mars and the Sun there is no layer, no evaluation and the body's
  own interval. Updates of the layer keep the marker shown or hidden, and the interval with the station is
  never longer than without it; the costs given above are logged, not compared. No orbit was requested.
- `tests/pacing/tst_isspathcost.qml`: the cost of the first frame with the station's path
  ([renderer.md](renderer.md#the-space-stations-marker-label-and-path)), whose shader llvmpipe compiles on the CPU
  while the frame waits. The CPU time of the process from switching `issPath` on to the swap of a frame with the
  path is less than that of the view's start with the globe and the marker, each measured up to the end of
  `drainFrames`. It is CPU time, not the frame's duration, so the host's load does not decide it. No orbit was
  requested.
- `tests/pacing/tst_globecost.qml`: the cost of the first frame with the globe
  ([renderer.md](renderer.md#shader-variants)), most of it llvmpipe's compilation of `shaders/earth.frag`. In each
  of 21 rounds, a row each, a new window shows a view of Mars and then one of the Earth, each measured from its creation to
  the end of `drainFrames`. The median of the rounds' ratios of the Earth's CPU time to that of Mars is less than 2.35.
  Mars's shader is compiled on the same host in the same seconds, so the host's speed does not decide the result, and other
  work on the host, whose use of the CPU's caches lengthens single measurements by up to half, disturbs single rounds and not
  the median. Measured 1.97 to 2.08, the median 2.04, in 5 runs on the development host at load averages
  between 7 and 23; 2.41 to 2.48 with `composite()`
  and `auroraFlat()` called at two places each and all eight detail tiles looked at in every tap. One of these two faults
  alone can stay below the limit: 2.32 to 2.41 the first, 2.14 to 2.15 the second. No orbit and no
  cloud map was requested.
- `tests/pacing/tst_issmodel.qml`: the station's model ([renderer.md](renderer.md#the-space-stations-model)) over an
  `EarthView` that updates about 10 times a second. Over 10 s of the clock and more than 50 updates, however long
  they take, in each view and through the edge of the Earth's shadow, the poses are those of the pose rule replayed
  over the recorded updates, and the frames are at most updates + poses + 2; an update between two poses changes no uniform and draws one frame; paused nothing
  happens for 2 s nor for a changed orbit, view and instant, and the resume draws the new state in one update; a table
  loaded while paused shows with the resume; a clock set back by a minute draws a new pose; a new size and a frozen
  clock draw none. It logs what an update costs.
- `tests/pacing/tst_iss.qml`: the [ISS views](#the-iss-views), on elements of `issElementsOverride`, on ones served by
  the loopback server or without any:
  - **Rate:** the clock at real time for the updates the rule makes in 10 s, however long they take, ISS Chase at
    3840×2160 and 2160×3840 and Above the ISS at 3840×2160: every update has the interval `issViewIntervalMs` of the
    instant at which the speed was evaluated and arms the timer with at most that and at least half of it, the updates
    are at most 5 % faster than the rule, the frames at least updates − 2 and at most updates + poses + 2.
  - **Frame counter:** a change from ISS Chase to Above the ISS within a period of 4 s: the next line comes a full period
    (less the 5 % by which Qt may fire early) after the update that shows Above the ISS and counts the frames since then,
    none of ISS Chase. It and the line after it have at most the updates `60000 / ceil(interval)` allows and one, half an
    interval of lateness granted, and at most updates + poses + 2 frames. A change from Whole Earth to ISS Chase whose
    orbit takes 1.5 s to arrive: a line with Whole Earth's frames is written meanwhile, and the first line of ISS Chase
    comes a full period after the update that shows it.
  - **Evaluation:** `issViewTermCount` rises on entering, for a new size and a new orbit and by the first update a
    minute of the clock after the last, at 40 times real time, and never between; `maxFps` 60, the night sky by night, the
    Moon by day and the solar eclipse of 2026-08-12 leave the interval as it is, and no other term is evaluated.
  - **Cut and ignored entries:** from Close-up, during a flight, between the two views, from and to Earth & Moon and
    back to Whole Earth, also with the zoom changed in the same event-loop turn in both orders: the first update
    shows the target, no flight. A change of the place, the motion, the orbit speed, the sun offset and the
    seven camera parameters: no update and no frame; back in Whole Earth all of them apply.
  - **Pause:** no update, frame or running timer in 2 s; a view chosen meanwhile is shown by the resume's one update.
  - **Drawn:** the model, the path only in `issAbove`, no marker, label or taken box; leaving destroys the model.
    After 60 changes between the ISS views, Whole Earth and Close-up every view's picture equals its first.
  - **Orbit:** the fallback orbit within 2 s with a closed port and after 2 s without an answer, nothing drawn before
    and the picture unchanged (black at start-up); a late answer: one update and `issLive`; elements more than 14 days
    old: at once; a pause restarts the wait.
  - **Another body:** Mars and the Sun as in Whole Earth, without a request or a model; back on the Earth no frame
    shows it from the other body's camera.
  - The cloud map: [clouds.md](clouds.md#tests). Every request of the file went to 127.0.0.1.
- `tests/node/pacing.test.mjs`: the one-pixel rule for each motion mode at the four sizes above,
  equal pacing of landscape and portrait frames (also at a non-zero pitch), the 30 and 60 fps caps,
  the maximum interval, the pitch factor and zoom clamp, time warp, the wall-clock motion modes,
  the minute boundaries, when a timer that fires before one waits again and when it updates
  (`earlyFiringWaitMs`: both sides of its limit for waits of 1 ms to 60 s, a clock set back by minutes and days),
  the pause predicate and input validation. Expected values are derived in the test.
- `tests/pacing/tst_clockstep.qml`: a [system clock that is set](#scheduling) while an `EarthView` (`fixed`, 3840×2160, 10
  simulated seconds per real second) runs, by a change of the scheduler's `systemClockOffsetMs` in the event-loop turn
  after an update. Steps are in real time.
  - **The wait for a minute:** with the minute ticks on and the timer armed for the boundary, steps back of 1 s, 5 s,
    1 min, 10 min and 3 days, forwards of 5 s, 10 min and 3 days, and 10 min back and then right again. The updates go on, each at
    the new clock's instant with its minute; no wait is longer than the regular interval, and the one under way ends with an
    update. A firing 60 ms before the boundary makes no update before it and one at it. The minute ticks switched off
    right after a step leave a wait of at most the regular interval.
  - **Boost and flight:** a 3 s boost, with and without the minute ticks, and a flight of 90° of longitude, set back and
    forwards by 10 min after three updates: both end within one update, the flight on its target, also with an update posted in
    the same turn, and the timer goes on. A boost and a flight started right after a step back run to their own ends.
  - **Frame counter:** the rate logged for a period with a step back of 10 min is that of the frames counted over at
    least the period's length.
- `tests/node/pacing.sky.test.mjs`: the sky section. The angular speeds against numerical
  differentiation of `sky.mjs` star directions and `cameraLonAt` camera longitudes (and the `sun`
  bound at every hour of 2000, 2026 and 2050), `skyPxPerRad` against finite differences over a dense
  16-px grid for every view, both orientations and the latitudes 50.09°, 0° and −33.87°, the clamped
  sky interval, the rule (`dark` 0.01 excludes the sky, 0.0101 includes it, the strict and upstream
  variants, invalid `dark`), the interval per view, motion mode, orientation and `maxFps`, and that no
  function reads the clock. The Moon's day term at fixed instants, its expected values derived in the
  test from `astronomy.mjs` and `camera.mjs` (the Moon's centre projected at ±5 s, or over the 60 s
  step where the camera moves): Whole Earth over 0° N 0° E by day at both orientations (the Moon
  binds, 2.92 → 15.79 frames per minute), Horizon over Prague by day (the globe binds), dark views
  (unchanged), the Moon out of frame, behind the Earth or with the night sky off (today's interval),
  `orbit` and `sun`, the gate (`dark` 0.01 is not dark, 0.0101 is) and the term's input checks.
  `tests/qml/tst_sky.qml` checks that Qt Quick evaluates `redrawIntervalWithSkyMs`, also with the
  Moon, to the Node value.
- `tests/node/pacing.eclipse.test.mjs`: the eclipse section. The term is `Infinity` at instants
  without an eclipse (every view, both 4K orientations) and during an eclipse with the camera over
  the shadow's antipode; at the greatest eclipse of 2024-04-08 in Whole Earth over its point the
  shadow's speed (0.0945 px/s at 3840×2160) is at least that of NASA's published central line between
  18:16 and 18:18 UT projected with `camera.mjs` (0.0870 px/s), and the interval is its one-pixel
  time; the clamps, the time scale (also negative) and a frozen clock; in `orbit` and `sun` the
  camera's motion enters the speed, which is never below the axis point's computed in the test with
  the same two cameras; invalid inputs throw; no clock read.
- `tests/qml/tst_clock.qml` (gate step (g)): the scheduler's [clock](#clock) against reads of the system
  clock around it, without a tolerance. After 100 000 changes of `timeScale` at an effective scale of 1 the
  clock is the system clock, and a clock set by `clockStart` has advanced by exactly the real time;
  `clockRebased()` came once per change. After each of 100 000 returns of `clockStart` to NaN the clock is
  the system clock. Each of 40 000 updates that start a flight shows the instant at which the flight starts.
- `tests/pacing/tst_pacing.qml` (run by `tools/pacing-test.sh` on Xvfb with Mesa llvmpipe in a
  192×108 window, every view with the cloud mode `off`, the night sky off and the `solarEclipse`
  input off, so that the cases at the real clock count the globe alone also during an eclipse) counts frames the
  window actually swapped. A view counts as shown once its maps are loaded and every frame requested so far has
  been swapped (`drainFrames`: request a frame, wait for a swap after a synchronisation made after the request),
  because the first frame compiles the globe's shader, which takes more than 10 s on a loaded host. The other files wait
  for a view's first frame in the same way, and their views of the Earth have the small
  [fixture maps](development.md#pacing-tests) instead of the shipped ones, unless the maps or the wallpaper as configured
  are the subject:
  - **Per motion mode and size:** the four sizes are simulated with `pixelWidth`/`pixelHeight`, and
    `timeScale` is chosen so that the computed interval is 100 ms (neither clamp binds); 2000 ms are
    counted. The count must lie within `[expected · 0.8 − 1, expected · 1.1 + 1]` of the expected
    20 frames. In the runs made for this document every case counted 19 to 21 frames, i.e. a
    measured rate (normalised to the simulated clock) within 5 % of the computed frames per minute
    in the table above.
  - **Caps:** orbit at 3 °/s with `maxFps` 30 and at 6 °/s with `maxFps` 60 at 3840×2160, followed for
    `2 · maxFps` scheduler updates, however long they take: every update has the interval `1000 / maxFps` and
    was armed with at most that (rounded up) and at least half of it (rounded down), the updates do not exceed
    `maxFps` over the time that passed by more than one, and the frames are within 2 of the updates. Measured
    60 updates in 2074 ms and 120 in 2124 ms on an idle host, 60 to 61 in 2020 to 2119 ms and 120 to 123 in
    2180 to 2781 ms on an [overloaded one](development.md#continuous-integration); Qt Quick draws a frame for
    every update there too.
  - **Maximum interval:** a frozen clock and Far Out arm the timer with `maxIntervalMs`; with
    `maxIntervalMs` 300 the count over 2000 ms is in the band (measured 6).
  - **Pause:** zero frames in 2000 ms with `pauseRequested`, with the item hidden, and with the view
    in a hidden window; the timer stopped, no boost, the time input unchanged. On Xvfb without a
    window manager `showMinimized()` reports `Minimized` and pauses the view as well. The windows
    after `pauseRequested` and after hiding the item start only once every frame requested so far
    has been swapped (`drainFrames`): the frame of the last update before the pause, or the frame
    removing the hidden view from the scene, can take longer than any fixed wait on a loaded host.
    The `pacing: paused (requested): drained <n> frames in <ms> ms` and `pacing: hidden item:
    drained …` log lines give the frames swapped while draining and how long the drain took.
  - **Resume:** exactly one update and one frame within 1.5 s, at the instant of the resume, for
    `pauseRequested` and for the item's visibility. The paused view is drained the same way before
    the resume, so no frame requested before the pause is counted in the resume's window; logged as
    `pacing: resume (<row>): drained <n> frames in <ms> ms after the pause`.
  - **Picture time after a pause:** a place on the equator at local solar noon (grey fixture day
    map, black night map, flat relief and water map without water) is lit; after a 2 s pause at 21 600× time warp the first
    update shows the clock's instant at the resume (about 12 h later) and the place is dark. The clock stands still
    (`timeScale` 0) while the view is shown and while each picture is read, and runs only from the turn of the pause
    to the turn of the resume, because a frame can take hours of that time on a loaded host.
  - **Orbit after a pause:** the camera longitude equals `cameraLonAt` at the resume instant.
  - **Boost, default motion, frame counter:** `boost(0)` renders one frame and re-arms the timer;
    `boost(400)` makes at most `0.4 · maxFps + 2` scheduler updates and hands over to the timer;
    a frame-rate limit or size change renders one frame; the default motion is `fixed`; the frame counter's
    frames per minute equals the frames a test-side `Connections` on the window's `frameSwapped`
    counted in the counter's 1000 ms period, normalised by that period as the test measured it,
    within 60. The `Connections` is connected before the counter is switched on, reset in the same
    JavaScript turn and read when the counter logs, so both receive the same frames.
  - **Texture load:** in a settled `fixed` real-time view, swapping the night map's source for an ordinary
    picture or for another [packed pyramid](renderer.md#textures), or the day map's from a picture to a pyramid, each
    loading asynchronously, makes exactly one scheduler update once the map is `Image.Ready` and none before, and
    exactly one frame is synchronised and swapped for it, however long that takes, with no further update or frame in
    1000 ms. The test requests no frame itself, because that frame would stand in for a missing one. Qt Quick asks
    for a frame of its own for the changed `Image`; synchronised before the update, it is not counted. The update's
    frame took 0.6 s to 0.7 s on an idle host in the row from a pyramid to a picture, because llvmpipe compiles the
    shader again for the other kind of map, and 20 to 30 ms in the other rows; 10 to 14 s and up to 0.5 s on an
    overloaded one.
  - **Pause during a map's load:** a view paused while its day map, or its night map, loads for the first time makes
    no update and does not show the globe when the maps arrive; once the frames requested up to then have been
    drained, no frame in 1000 ms. The resume makes one update, which shows the globe. The rows load
    `build/pacing/fixtures/day-pause.ktx` and `night-pause.ktx`, copies of the shipped maps.
  - **Second view:** a view created next to one with the same maps finds the day and the night map in Qt's pixmap cache, loads
    its own relief picture and shows its globe.
- `tests/pacing/tst_flight.qml` ([camera.md](camera.md#tests)): camera flights with a frozen clock:
  duration, scheduler updates within `[0.8 · expected − 1, 1.15 · expected + 2]` of
  `duration · maxFps`, the exact target at the end, the timer re-armed with `maxIntervalMs` and zero
  frames in the 2000 ms after settling; the shortest way across the antimeridian; retargeting without
  a jump (the second flight's first update shows the camera the first flight showed last, and every later one a camera
  of its path for an instant between the update before it and its own, so a late update is no jump); no flight at start-up or on resume; an `orbitSpeed` change makes no flight and a size change
  one frame. The zero frames in 1000 ms after the resume are counted only once every frame requested
  so far, the resume's own frame among them, has been swapped (`drainFrames`), logged as
  `flight: resume drained <n> frames in <ms> ms`. The [frame counter](#what-a-line-holds) with a period of 1900 ms: no line
  during the flight from Whole Earth to Close-up, also with a second change under way or the counter switched on during it,
  and the first line a full period after the landing with that update alone and at most two frames; a cut to the Sun, also
  during a flight, a target too near for a flight, a change while paused and a pause during a flight start the period again
  with the update that shows them, and no earlier frame is counted; a change of `maxFps` does not; after a restart
  switching the counter off stops the log timer, and switching it on counts anew.
- `tests/pacing/tst_wallpaperview.qml` ([camera.md](camera.md#tests), [place.md](place.md#tests)):
  the configured view with plain JavaScript objects as configuration, among them the `Body` entry
  (another body over its first place without a flight, `earthMoon` acting as `wholeEarth` with
  another body, a wrongly cased body acting as the Earth, the info line with the body's items (Venus
  in `fromEarth` at its inferior conjunction of 2026-10-24 14:00 UTC with the night-side note), the
  last place per body across switches, `fromEarth` acting as `fixed` with the Earth,
  `BandAnimation` per body, `SunLiveImage` and `SunCheckInterval` reaching the view, an invalid
  interval acting as 30 minutes, with the image URL on a closed loopback port, and the `Auroras`
  entry: only `false` is off, the default is on with NOAA's URL, the shown Earth with the auroras on
  makes exactly one request to a closed loopback port, the entry switched off and another body make
  none; every other case pins `Auroras: false`), and the `Iss` and `IssPath` entries: only
  `false` is off, the default configuration has the station and its path on, the default URL is CelesTrak's, the shown
  Earth with the station on makes exactly one request for its orbit to a closed loopback port and none with the entry
  off or with Mars, and each ISS view makes one with `Iss` off and is entered by a cut; every other case but the auroras' default pins `Iss: false`; and the `DetailTiles` entry
  without a detail pack: only `false` is off, and Close-up is given no folder, requests no tile and logs nothing.
- `tests/pack/tst_packwallpaper.qml` (gate step (l), [development.md](development.md#the-detail-pack)): the wallpaper with a
  detail pack installed, incomplete, of another format, missing, and removed while it is shown.
- `tests/node/pacing.bodies.test.mjs`: the [bodies section](#other-bodies). The sub-solar rate of
  every body at 2026-01-15 12:00, 2032-07-01 00:00 and 2025-05-15 00:00 UTC against an independent
  ±1 min difference of `bodyState` (within 0.5 %), within 1 % of the rotation for Mars and the giant
  planets, and the solar-day rates of the Moon, Mercury and Venus; the one-pixel rule per body, view
  and motion at 3840×2160 and 2160×3840 (the report lines are the table above); the Earth's results
  unchanged without `body` or with `"earth"`; the sky's `sun` term against a numerical derivative of
  the stars' Earth-fixed longitude minus the camera's; `exposureAt` with the body's Sun; input checks
  and no clock read.
- `tests/pacing/tst_bodies.qml`, with the map sets `build/pacing/fixtures/set-<n>/` that
  `tools/pacing-test.sh` writes (each loaded by one case only, so its maps are not in the pixmap
  cache):
  - **Switch sequence** Earth → Moon → Saturn → Mars → Earth: no flight and the flight duration
    unchanged; the updates between 1 and 1 + the maps loaded; the frames at least 1 and at most one
    more than the updates; after the drain no update and no frame in 1000 ms; only the shown body's
    `Image`s hold a source.
  - **Release order**, Earth → Mars and Mars → Earth with the cloud mode `bundled`, with the Earth's
    maps cold and warm in the pixmap cache (a second view showing the Earth): one timeline of every map
    `Image`'s source and status changes and the window's `afterSynchronizing` and `frameSwapped`
    (through a `Connections` connected before the view's own) shows every old source cleared, then a
    synchronised and a swapped frame, then the first new source, and never an old and a new source at
    once.
  - **Paused:** a body change while paused (after 300 ms) makes no update, no frame and no source
    change in 1000 ms; the resume makes the switch.
  - **Rates:** above, for each body the 20 updates of the rule in 2 s ([Following updates](#following-updates)).
  - **Earth-only parts:** with the night sky on the night sky's `SkyBodies` item exists for the Earth
    and is unloaded for Mars while the stars stay; at the greatest solar eclipse of 2024-04-08 in
    Close-up at 3840×2160, Mars's interval equals the body rule's (3532.3 ms) while the Earth's view
    over the shadow is shorter than the globe's rule (2198.2 ms against 3436.6 ms).
- `tests/pacing/tst_infoline.qml` (time zone UTC, C locale): the info line through `WallpaperView`:
  - **Content:** at 2026-03-20 14:05:30 UTC above Prague the line reads
    `Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.0° N, 29.4° W` (the sub-solar latitude
    −0.0097° shows as 0.0° N), with `  ·  Live clouds` while a live map is shown, `Prague Castle`
    for the fallback place and `20.03.26 14:05` with decimal commas under `de_DE`.
  - **On the minute:** a still camera at 3840×2160 with one simulated minute per 2 s: over five
    boundaries the text changes exactly once each, at most 150 ms (real) after the boundary, and the
    updates per simulated minute equal `framesPerMinuteWithMinuteTicks` (3); in `orbit` the text still
    changes once per boundary while the orbit sets the rate; the Sun as the body changes the same
    way. The five boundaries are recorded from a clock frozen 20 simulated seconds before the first
    one, set running only once every frame requested so far has been swapped (`drainFrames`): on a
    loaded host the first frame drawing the decoded maps can hold the render thread for longer than
    the 667 ms to the first boundary, and any update meanwhile keeps the GUI thread blocked in its
    next sync behind it, so the boundary's timer cannot fire. Its `infoline-change-diag` log line
    gives, per row, the frames swapped while draining and how long the drain took, when the first
    frame after starting the clock was swapped and how many frames were swapped before the first
    boundary, and per boundary the change's lateness (real ms), the
    real ms since starting the clock of the boundary's update and of the update before it, the timer
    interval armed before the boundary's update and the real ms between the two updates.
  - **Zero cost off:** no `InfoLine` object, `minuteMs` NaN, every timer arming the regular interval
    and the update count of the rate without the line.
  - **Zero cost paused:** no timer, no frame, no update and no text change over 3 simulated minutes;
    on resume exactly one update, showing the current minute.
  - **Frames per minute:** the measured table [above](#info-line). The updates of five whole
    simulated minutes must lie within `[expected · 0.8 − 1, expected · 1.1 + 1]` of the computed
    rate. The test waits until the first frame after the view became ready and the frame of the
    update at the new clock have been swapped, and counts from the next simulated minute boundary:
    on a loaded host the first frame drawing the decoded maps can keep the render thread busy, and
    the GUI thread waiting for its next sync, for seconds while the warped clock runs on and no timer
    fires. Its `infoline-fpm-diag` log line shows how long that first frame took to be swapped and
    lists every update since the clock was set with its real time, the timer interval armed before it
    and the real time since the previous update.
  - **Place:** for a wallpaper of 1280×720 and the area left by a panel at the bottom, the left, both, the right and the
    top, or an area that is unset, empty, the whole wallpaper, larger than it or outside it: the line's left edge, its distance to
    the bottom and its width, while the globe keeps filling the wallpaper. One live line follows a sequence of such areas,
    is switched off and on, and follows a turned screen; in portrait a text wider than the free area wraps upwards inside
    it. With a standing clock a changed area makes no update, no search and one frame, also while paused; the same area
    again makes none.
  - **Screenshots:** the line over the Close-up view in a 1280×720 and a 720×1280 window
    (`build/screenshots/wallpaper-infoline-landscape.png`, `…-portrait.png`), 32 px from the left
    and 28 px above the bottom; narrower than the text, it wraps upwards and keeps its margins. The same
    with a pass of the ISS in the line (`wallpaper-infoline-iss-landscape.png`, `…-iss-portrait.png`).
    `grabToImage` asks for a frame and draws the whole wallpaper once more inside it, which on a loaded host can take
    longer than any fixed wait. The case therefore drains the first frame with the maps, requests the picture without
    asking for a frame itself, waits for the swap of the picture's frame, and only then gives the file 10 s.
  - **ISS passes:** the text over Prague before, during and after a pass, for a place without a name and with no pass
    within 3 days. With a standing clock the updates, frames and searches of one change each: a pass ended, 6
    hours without a result, the clock moved back, new elements, each next to a change of the same kind that
    needs no search; a new place in the Earth & Moon view (nothing until the next update) and in Whole Earth
    (one search in the whole flight); a pause (nothing, then one update with one search). With a clock at 60 simulated
    seconds per real second across a pass, in the landscape Horizon view, where the station is never in view: the updates
    stay those of the globe with the minute ticks, and one search runs, inside an update. No search with the
    station or the line off, on Mars, on the Sun and with elements more than 14 days old.
  - **Minutes of a pass:** at every screen width from 1400 down to 240 px the number and "min" stand on one visual
    line, for 1, 5 and 59 minutes, a long place name and no place name.
  - **ISS views:** both show the note on the fallback orbit and the pass on the live one.
- `tests/pacing/tst_maxquality.qml`: the "maximum quality" setting through `WallpaperView` (the
  view's `solarEclipse` input off, as the still camera runs at the real clock): `maxFps`
  60 when on, 30 when off, absent or not a boolean; an orbit at 3°/s at a simulated 11520×6480 (raw
  interval 9.5 ms), followed for 120 updates when on and 60 when off however long they take, arms every update's timer
  with at most the cap's interval rounded up, makes no more updates than the cap allows in the time that passed, and
  swaps as many frames as it makes updates, within 2 (on the development host 121 updates in 2126 ms when on, 61 in
  2074 ms when off); an antipodal flight
  (5691 ms) made 343 updates when on (341.4 at 60 per second) and 172 when off (170.7 at 30); a still
  camera has the same interval (20 536.1 ms at 3840×2160) and no frame in 2000 ms either way;
  switching it makes no flight. The still camera's 2000 ms start only once every frame requested so
  far has been swapped (`drainFrames`): on a loaded host the first frame drawing the decoded maps
  can keep the render thread busy, and the GUI thread blocked in its next sync, for longer than a
  quiet period, so that frame and the one queued behind it would otherwise be swapped inside the
  counted window. Its `maxquality: still camera drained` log line gives, per switch state, the frames
  swapped while draining (1 when nothing was in flight) and how long the drain took. The antipodal
  flight's place change likewise waits for `drainFrames`: the flight runs on wall-clock time, so a
  frame in flight at the place change would keep the GUI thread blocked in its sync, without
  scheduler updates, through the flight's start, and the flight would get too few updates.
  A flight updates on animation ticks ([Boost](#boost)), and an overloaded machine delivers fewer of them than the cap
  needs. The case therefore records the ticks delivered during the flight with a `FrameAnimation` of its own, steps the
  boost's rule over them, and expects 0.8 times the updates due then, less one, to 1.15 times, plus two. The upper side
  also stays bound to the cap over the flight's duration. On a machine that delivers every tick the updates due are the
  cap's (343 against 341.4, 172 against 170.7). Its
  `maxquality: antipodal flight` log line gives the updates made, due and at the cap, the ticks, and `drained <n>
  frames in <ms> ms`.
- `tests/pacing/tst_skypacing.qml`: the [scheduler's sky term](#the-schedulers-sky-term), with the
  setup of `tst_pacing.qml`, at the fallback place:
  - **Per motion mode and view:** with the night sky on in deep night, 20 updates have the interval
    `redrawIntervalWithSkyMs` of their instants ([Following updates](#following-updates)), in both 4K
    orientations; the sky term binds where the globe's interval at the same time warp exceeds
    105 ms.
  - **No extra updates:** by day with the night sky on, and in deep night with it off, 20 updates have
    the globe's interval; with it off no `NightSky` item exists.
  - **Switching on:** with a frozen clock on the day side, switching the night sky on makes exactly
    two scheduler updates (the switch, the star table ready) and no frame afterwards.
  - **Pause:** with the night sky on, zero frames, no update, no timer and no boost while paused;
    switching it off while paused draws nothing and keeps the item; on resume exactly one update and
    one frame, after which the item is gone and the interval is the globe's. The paused window starts
    after two more drains: the first waits for the frame of the last update before the pause, which
    on a loaded host can take longer than any fixed wait, the second for [the frame a pause draws of its
    own](#following-updates). Its `skypacing: paused with the night sky` log line gives the drain when shown and the two
    after the pause together.
  - **Window start:** each view counts only once every frame requested so far has been swapped
    (`drainFrames`): the first swap after the view is shown can be that of an earlier frame while
    the first frame drawing the globe and the stars is still in flight, and on a loaded host
    that frame holds the render thread for seconds while the GUI thread's next sync blocks behind it,
    so a window started then counts too few updates and frames. The `skypacing` log lines of the
    first two cases end with the drain, `drained <n> frames in <ms> ms`: the frames swapped while
    draining and its real duration.
- `tests/pacing/tst_milkyway.qml`: the [Milky Way](renderer.md#milky-way) map's load, with the setup
  of `tst_pacing.qml`, a frozen clock and Whole Earth over the sub-solar point of 2024-03-20 12:00
  (`dark` 0); 12 hours later the view is in deep night (`deep` 1). A `clockStart` change costs one
  update; each count is read after the view has settled:
  - **Day side:** no update and no frame in 3000 ms, the map's source empty and its status
    `Image.Null`; a clock change that stays on the day side costs exactly one update and loads nothing.
  - **First dark:** the jump into deep night requests the map in its update; once the map is ready
    the update count has risen by exactly 2 (the clock change, the map ready), a frame is rendered
    after the map is ready and the effect is drawn. The test waits, up to 30 s, until the frame of the
    map's update has been swapped: a swap after a synchronisation delivered after that update, armed
    by a queued call from the update so that a synchronisation made earlier and delivered late does
    not count, and without requesting a frame itself. The first frame drawing the map can take longer
    than any fixed wait on a loaded host, and the frame of the clock change's update can be swapped
    after the map is ready, so a frame swapped by then shows nothing about the map's frame.
  - **Kept:** back to the day side and into deep night again cost one update each; the map's status
    does not change and its source stays the same.
  - **Night sky off:** a view created with the night sky off in deep night has no Milky Way item and
    a clock change costs one update; switching the night sky off releases the item and its map at the
    next update; switched on again on the day side nothing is requested, and the next jump into deep
    night costs exactly 2 updates and loads the map again. (Switched on in deep night, the star table
    and the map would become ready after the same switch, and one update may serve both requests.)
  - **Paused during the load:** with a map no other view loads (`build/pacing/fixtures/
    milkyway-pause.ktx`, so it is not in Qt's pixmap cache), the view is paused right after the dark
    update has requested the map, while it loads; after the map is ready, no frame and no update in
    1000 ms and the effect not drawn; on resume exactly one update, after which the effect is drawn.
    The paused window starts after two drains that follow the map's arrival, because until then the frame of the clock
    change's update, [the one a pause draws of its own](#following-updates) and [the one Qt Quick draws for the loaded
    `Image`](#pause) may still come; logged as `milkyway: paused during the load: drained <n> frames in <ms> ms`.
  - **Error:** a missing map and a truncated one (the shipped map's first 100 bytes) end in
    `Image.Error` with exactly one `MilkyWay: the Milky Way map failed to load` warning and one update
    for the clock change; day and night again cost one update each, without a further warning or a
    status change.
- `tests/pacing/tst_skylabels.qml`: the [constellations](renderer.md#constellations-and-deep-sky-objects),
  with the setup of `tst_skypacing.qml`, at Prague Castle in deep night (2024-12-21 23:00 UTC):
  - **One layout per update:** a night Whole Earth orbit (0.4°/s) warped to a 100 ms interval with
    the constellations on is followed for 20 scheduler updates, however long they take: each one has the
    night sky's interval, was armed with at most that and at least half of it, and lays out exactly once,
    with no layout between two updates or after the last. The updates are not faster than the interval over
    the time that passed (the upper side of the band), and the frames are within 2 of them. Measured 2.1 s
    for the 20 updates on an idle host and 2.7 to 3.2 s on an [overloaded one](development.md#continuous-integration),
    where the GUI thread is late.
  - **Settled:** with a frozen clock no frame, no update and no layout in 2000 ms.
  - **Switching on:** with a frozen clock, switching the constellations on makes one or two scheduler
    updates (the switch, the line table ready; 2 measured), after which they are ready and no frame
    follows.
  - **Pause:** in a night orbit with the constellations on, zero frames, updates and layouts while
    paused; switching them off while paused draws nothing and keeps the item; on resume exactly one
    update, after which the item is gone. A settled view paused, switched off and resumed makes
    exactly one update and one frame.
  - **Off:** with the constellations off, no `SkyLabels`, `SkyNames` or line table object exists and
    the 20 updates followed in the night orbit have the night sky's interval, each with its frame; with the night sky off and the
    constellations on, none exists either and the interval is the globe's.
  - **Window start:** as in `tst_skypacing.qml`, each view counts only once every frame requested
    so far has been swapped (`drainFrames`); the first frame also draws the constellations' names,
    whose text pipelines add to it. A paused window, the settled view's among them, starts after two more
    drains: the first waits for the frame of the last update before the pause, which on a loaded host can
    take longer than any fixed wait, and the second for [the frame a pause draws of its own](#following-updates), swapped 20
    to 40 ms after it on an idle host, which the first can leave in flight. The `skylabels pacing` log
    lines end with the drains (`drained <n> frames in <ms> ms`, for the pause also the two after it
    together, and `settled resume: drained … after the pause`).
- `tests/pacing/tst_skybodies.qml`: the [Moon and the planets](renderer.md#the-moon-and-the-planets)
  and [the Moon's day term](#the-moons-day-term), with the setup of `tst_pacing.qml`, Whole Earth
  over 0° N 0° E on 2026-01-06 by day, the Moon in frame at 15:00 UTC and out of frame at 12:00 UTC
  at both orientations; each load case uses its own copy of the shipped map
  (`build/pacing/fixtures/moon-load-<n>.jpg`, not in Qt's pixmap cache):
  - **Loading** (a frozen clock): with the Moon out of frame the map is not requested; moving the
    clock to the Moon in frame costs exactly 2 updates (the clock change, the map ready) and draws the
    Moon; out of frame and back cost one update each without a reload; a map that becomes ready while
    the view is paused makes no update and shows no Moon until the one update on resume, which draws the
    Moon; a missing map ends in `Image.Error` with one `SkyBodies: the Moon map failed to load`
    warning, no extra update, no Moon and no retry; with the night sky off there is no `SkyBodies`,
    `skyMoon`, `skyMoonImage` or `skyPlanet:*` object and `moonTermCount` stays 0; switching it off
    releases them at the next update.
  - **Day term** (time warp making the interval 100 ms, 20 updates followed after draining in-flight
    frames, [Following updates](#following-updates)): with the Moon in frame by day at 3840×2160 and 2160×3840
    `moonPxPerSec` is positive, the interval is the Moon's (shorter than the globe's); without the Moon it is the
    globe's; in both `moonTermCount` rises by exactly one with each update; in a dark view with the Moon in frame (2026-01-23 02:45 UTC) the interval is the
    sky's and the term is never evaluated; zero frames, updates and evaluations in 2000 ms while
    paused, and exactly one update on resume; with the night sky off the interval is the globe's and
    the term is never evaluated.
- `tests/pacing/tst_eclipse.qml`: the [scheduler's eclipse term](#the-schedulers-eclipse-term), with
  the setup of `tst_pacing.qml`, the clock starting at the greatest eclipse of 2024-04-08 and the
  camera over its point:
  - **Per view, size and motion:** every view in `fixed` at 3840×2160 and 2160×3840 and Whole Earth in
    `orbit` and `sun` at 3840×2160: 20 updates have the shorter of `redrawIntervalMs`
    and `eclipseIntervalMs` computed in the test for their instants ([Following updates](#following-updates)); in Whole
    Earth the eclipse sets the interval.
  - **Today's rate:** before P1 on the same day and at the greatest eclipse with `solarEclipse` off,
    20 updates have the interval `redrawIntervalMs`.
  - **Out of frame:** with the camera over the shadow's antipode the interval is the globe's.
  - **Pause:** zero frames and no update in 2000 ms, the timer stopped, no boost.
  - **Notice:** through `WallpaperView` with the info line on, above Prague in `fixed` at 3840×2160,
    the shadow out of frame, one simulated minute per 2 s across P1 and across P4: the notice appears
    at 15:42:00 and disappears at 20:53:00 UTC (the first minute boundaries at which the eclipse is and
    is no longer in progress, at most 150 ms real late), with one text change per boundary and 3
    updates per simulated minute, `framesPerMinuteWithMinuteTicks` of the globe's interval.
- `tests/node/pacing.earthmoon.test.mjs`: the [Earth & Moon section](#the-earth--moon-view). The
  interval at the gibbous instant and at the 2025-03-14 greatest eclipse at both orientations equals
  the one recomputed in the test from `earthMoonCamera` projections (a path separate from the
  parameters); the fastest image speed over the month stays within the measured bound; the stars'
  term raises the rate in deep night and the scheduler's gate leaves it off by day;
  `skyPxPerSecBetween` of two equal cameras equals `skyPxPerRad · skyDegPerSec`; a frozen clock gives
  `maxIntervalMs`, the time scale scales, the clamps hold, invalid inputs throw; no clock read. It
  prints the design's figures next to the measured ones.
- `tests/pacing/tst_earthmoon.qml`: the [Earth & Moon view](#the-earth--moon-view), with the setup of
  `tst_pacing.qml` and fixture copies of the Moon map written by `tools/pacing-test.sh`
  (`build/pacing/fixtures/moon-view-<n>.jpg`, each loaded by one case, so the map loads
  asynchronously where a case counts its update):
  - **Rate:** the gibbous Moon and the 2025-03-14 eclipse at 3840×2160 and 2160×3840, and the
    crescent in deep night with the night sky on: 20 updates have the interval `earthMoonIntervalMs`
    computed in the test for their instants ([Following updates](#following-updates)).
  - **Cut:** entering from Whole Earth at a frozen clock makes one update showing the view's camera,
    no flight, one more update when the Moon map is ready, then zero frames in 2000 ms; leaving to
    Whole Earth and to Close-up makes one update showing the target, no flight, the Moon item hidden
    and its map's source cleared; a camera entry and the view changed in one event-loop turn, in both
    orders and both directions, give the same.
  - **Ignored entries:** in the view, a change of `zoom`, `pitch`, `heading`, `tilt`, `fov`, `shiftX`,
    `shiftY`, `lat`, `lon`, `motion` (to `orbit` and to `sun`), `orbitSpeed` or `sunOffset` gives zero
    frames and updates in 2000 ms, no flight and an unchanged camera; swapping `pixelWidth` and
    `pixelHeight` gives one update, no flight and the portrait fit.
  - **Pause:** zero frames in 2000 ms, the timer stopped, no boost; leaving and entering the view
    while paused make one update on resume and no flight; a Moon map that becomes ready while paused
    is not shown until the update on resume; a missing map logs one warning and costs no update.
  - **Notice:** through `WallpaperView` with the info line on (Prague, `fixed`, 3840×2160) in Whole
    Earth and in the Earth & Moon view, one simulated minute per 2 s across U1 and U4 of 2025-03-14:
    the lunar-eclipse notice appears at 05:10:00 and disappears at 08:49:00 UT, at most 150 ms real
    late, and the updates per simulated minute are `framesPerMinuteWithMinuteTicks` of the view's
    interval (3 in Whole Earth, 2 in the Earth & Moon view).
- `tests/clouds/tst_liveclouds.qml` ([clouds.md](clouds.md#tests)) checks the cloud layer's share:
  a live-cloud check that finds the same map makes no scheduler update and no frame, a new map exactly one of each, and a
  paused view runs neither cloud timer. A live map whose file has arrived or whose picture is ready at the pause, the bundled map as the first
  one of a view, and every change of the mode while paused: no update, no frame and an identical grabbed picture until the
  resume, whose one update shows the change; a mode changed back while paused touches no image. In an orbit with 20 updates a second a new picture is taken
  from the worker and given to its image after a frame each.
