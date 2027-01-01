# Views, fine-tuning and camera flights

How the wallpaper's configuration becomes the camera, and how the camera moves when that
configuration changes. The camera model itself (parameters, built-in views, basis, orientation rule)
is in [renderer.md](renderer.md#camera); the redraw scheduler that runs the flights is in
[pacing.md](pacing.md); the place and the default place are in [place.md](place.md).

Files:

- `package/contents/config/main.xml`: the configuration entries (group `General`).
- `package/contents/ui/config.mjs`: the configuration-to-camera rule, the ranges, the writes of the
  settings page, and the renderer-safety limits. Pure; Node tests it.
- `package/contents/ui/flight.mjs`: the flight mathematics. Pure; Node tests it.
- `package/contents/ui/earthmoon.mjs`: the camera of the [Earth & Moon view](#the-earth--moon-view).
  Pure; Node tests it.
- `package/contents/ui/iss.mjs`: the cameras of [the ISS views](#the-iss-views). Pure; Node tests it.
- `package/contents/ui/WallpaperView.qml`: reads every entry, passes them through `config.mjs` and
  binds the result to the `EarthView`. `main.qml` hands it the wallpaper's configuration map and the file
  that keeps the orbit of the ISS ([iss-data.md](iss-data.md#the-record)), nothing else.
- `package/contents/ui/RedrawScheduler.qml`: makes the inputs safe and flies the camera.

## Configuration entries

| Entry | Type | Default | Valid values |
|---|---|---|---|
| `Body` | String | `earth` | `earth`, `moon`, `mercury`, `venus`, `mars`, `jupiter`, `saturn`, `uranus`, `neptune`, `sun`, exactly as written; anything else acts as `earth` ([Views for another body](#views-for-another-body), [Views for the Sun](#views-for-the-sun)) |
| `View` | String | `wholeEarth` | `wholeEarth`, `closeUp`, `horizon`, `sideView`, `farOut`, `issChase`, `issAbove`, `earthMoon`; anything else acts as `wholeEarth`, and so do the last three with another body than the Earth |
| `SideViewLeft` | Bool | false | with `sideView`, `true` selects `sideViewMirrored` (the globe on the left); no effect on other views |
| `FineTuned` | Bool | false | `true` uses the seven values below; anything else uses the view's values |
| `Zoom` | Double | 0.62 | 0.15 … 8 |
| `Pitch` | Double | 0 | 0 … 85 degrees |
| `Heading` | Double | 0 | −180 … 180 degrees |
| `Tilt` | Double | 18 | −60 … 60 degrees |
| `Fov` | Double | 30 | 12 … 75 degrees |
| `ShiftX` | Double | 0 | −1.5 … 1.5 (horizontal framing) |
| `ShiftY` | Double | 0 | −1.5 … 1.5 (vertical framing) |
| `PlaceChosen` | Bool | false | `true` uses the place below; otherwise the [default place](place.md#default-place) |
| `PlaceName` | String | `Prague Castle` | any string |
| `PlaceLatitude` | Double | 50.09 | −90 … 90 degrees north |
| `PlaceLongitude` | Double | 14.40 | any finite number, wrapped into [−180, 180) degrees east |
| `OrbitSpeed` | Double | 0.4 | −3 … 3 degrees per second; the sign is the direction (positive moves east) |
| `Motion` | String | `fixed` | `fixed`, `orbit`, `sun`, and with another body `fromEarth` ([As seen from the Earth](#as-seen-from-the-earth)); with the Sun only `fixed` and `orbit`; anything else acts as `fixed`, also `fromEarth` with the Earth and `sun` or `fromEarth` with the Sun |
| `BodyPlaces` | String | empty | the last place per body other than the Earth, as JSON ([place.md](place.md#places-on-other-bodies)); written by the settings page |
| `BandAnimation` | Bool | false | `true` lets the cloud bands of Jupiter and Saturn flow ([settings.md](settings.md#band-animation)); no effect with any other body |
| `Clouds` | String | `live` | `live`, `bundled`, `off` ([clouds.md](clouds.md)) |
| `FineClouds` | Bool | true | only `false` keeps every view to the smaller live cloud map (4096×2048); any other value lets the views above zoom 1 load the larger one; read whatever the body and the cloud mode, acts only with live clouds on the Earth ([settings.md](settings.md#clouds)) |
| `MaximumQuality` | Bool | false | `true` sets the frame-rate cap to 60 instead of 30 ([settings.md](settings.md#maximum-quality)) |
| `InfoLine` | Bool | false | `true` shows the info line ([settings.md](settings.md#info-line)) |
| `NightSky` | Bool | true | only `false` switches the night sky off; any other value keeps it on ([renderer.md](renderer.md#night-sky)) |
| `SkyLabels` | Bool | false | `true` draws the constellation figures, names and deep-sky objects while the night sky is on; any other value keeps them off ([renderer.md](renderer.md#constellations-and-deep-sky-objects)) |
| `SunLiveImage` | Bool | true | only `false` switches NASA's live image of the Sun off; any other value keeps it on; acts only while the Sun is shown ([sun-image.md](sun-image.md#the-setting)) |
| `SunCheckInterval` | Int | 30 | `30`, `60` or `180` minutes between checks for a new image of the Sun; anything else acts as 30; acts only while the Sun is shown with `SunLiveImage` on ([sun-image.md](sun-image.md#the-setting)) |
| `Auroras` | Bool | true | only `false` switches the auroras off; any other value keeps them on; read whatever the body, acts only while the Earth is shown ([aurora-data.md](aurora-data.md#the-setting)) |
| `Iss` | Bool | true | only `false` switches the space station's marker, label and path off; any other value keeps them on; read whatever the body, acts only while the Earth is shown ([iss-data.md](iss-data.md#the-setting)) |
| `IssPath` | Bool | true | only `false` switches the station's path off, drawn with the marker and in `issAbove`; any other value keeps it on; acts only while the Earth is shown ([settings.md](settings.md#space-station)) |
| `DetailTiles` | Bool | true | only `false` switches the full-resolution maps of the detail pack off; any other value keeps them on; read whatever the body, acts only in close views of the Earth and with the pack installed ([settings.md](settings.md#map-detail)) |
| `DebugFrameCounter` | Bool | false | [pacing.md](pacing.md#frame-counter) |

The fine-tuning defaults are the Whole Earth view's values. The ranges are upstream's slider ranges
(`cameraSection` and the speed slider in `reference/earth-now/app/main.swift`); upstream's speed
slider covers 0.02 … 3 and this port adds the sign for the direction. The ranges live once, in
`config.mjs` `RANGES`; `main.xml` declares no `<min>`/`<max>`.

## View and fine-tuning

`config.mjs` `settingsFromValues(values)` turns the raw entries into
`{ body, bodyPlace, view, viewId, camera, fineTuned, place, orbitSpeed, motion, maxFps, infoLine,
nightSky, skyLabels, bandAnimation, sunLiveImage, sunCheckIntervalMin, auroras, iss, issPath }`; every
number in it is finite.

- **Body:** `Body` is the body when it is one of `config.mjs` `CONFIG_BODIES` exactly (case-sensitive:
  `Earth`, `MARS` and `Sun` are not bodies), and `earth` otherwise, also for numbers and `null`.
- **View:** `View` outside the eight ids of `CONFIG_VIEWS` (or not a string) is `wholeEarth`. `viewId`, the
  `EarthView.view` it selects, is `sideViewMirrored` for `sideView` with `SideViewLeft === true`,
  `wholeEarth` for `issChase`, `issAbove` and `earthMoon` with a body other than the Earth, and `View`
  otherwise. `view` keeps the stored value, so the view returns with the Earth.
- **Views that place their own camera** (`camera.mjs` `placesOwnCamera`: `issChase`, `issAbove`,
  `earthMoon`): `fineTuned` is false whatever `FineTuned` says, and `camera` holds the Whole Earth
  values. These values only keep the scheduler's camera inputs defined; the stored `Zoom` … `ShiftY` and `FineTuned`
  stay and apply again when another view is selected.
- **Fine-tuning off** (`FineTuned` not exactly `true`): the camera is the view's seven values exactly;
  the stored `Zoom` … `ShiftY` are ignored.
- **Fine-tuning on** (`FineTuned === true`): each parameter is its stored value clamped to its range.
  A stored value that is not a finite number or numeric string falls back to the view's value of that
  parameter only.
- **Place:** `PlaceChosen === true` with both coordinates accepted gives the chosen place (latitude
  clamped to [−90, 90], longitude wrapped). Otherwise (not chosen, or a coordinate rejected) no place
  is chosen and the default place applies.
- **Body place** (`bodyPlace`): `null` for the Earth; for another body its entry of `BodyPlaces`, or
  its first place ([place.md](place.md#places-on-other-bodies)); for the Sun its single place (0, 0)
  with id `""`, `BodyPlaces` not read.
- **Orbit speed** is clamped to [−3, 3]; a rejected value is 0.4. **Motion** outside the body's
  motions (`pacing.mjs` `motionsFor`: `orbit`, `fixed`, `sun` for the Earth, `fromEarth` too for
  another body, and only `orbit` and `fixed` for the Sun) is `fixed`. A stored `fromEarth` therefore
  acts as `fixed` while the Earth or the Sun is shown, a stored `sun` while the Sun is shown, and each
  stays stored, so it applies again with a body it applies to.
- **Band animation** (`bandAnimation`): `BandAnimation === true` for a body with a band flow
  (Jupiter, Saturn: `bodylook.mjs` `flow`), false otherwise.
- **Frame-rate cap and info line:** `maxFps` is 60 with `MaximumQuality === true` and 30 otherwise;
  `infoLine` is `InfoLine === true`.
- **The space station:** `iss` and `issPath` are false only for `Iss === false` and `IssPath === false`,
  each for itself and whatever the body and the view. An ISS view requests the orbit whatever `iss` says.
- **The finest live clouds:** `fineClouds` is false only for `FineClouds === false`, whatever the body and the cloud mode.
- **The detail tiles:** `detailTiles` is false only for `DetailTiles === false`, whatever the body and the view.

Numbers are accepted by `toFiniteNumber`: finite numbers and trimmed, non-empty numeric strings.
`NaN`, ±Infinity, `null`, `undefined`, booleans, objects, arrays and other strings are rejected.

### The settings page's writes

These writes are the contract between the settings page and the rule above; `config.mjs` returns
each as an entry map, and the page applies them through `settingslogic.mjs` ([settings.md](settings.md#view)):

- **Select a view** (`selectViewWrites(view, sideViewLeft)`): writes `View` (and `SideViewLeft`) and
  `FineTuned = false`, as upstream's `ViewPreset.apply` overwrites the camera values; also for
  the views that place their own camera.
- **Reset to the view** (`resetToViewWrites()`): writes `FineTuned = false`. The stored values stay
  and are ignored; the camera flies back to the view's values.
- **Start fine-tuning** (`startFineTuningWrites(values)`): from a non-tuned state, writes the current
  view's seven values into `Zoom` … `ShiftY`, then `FineTuned = true`, so untouched parameters keep
  the view's values and the camera does not move. From a tuned state it writes only `FineTuned = true`.
  With another body and a stored `issChase`, `issAbove` or `earthMoon`, which acts as Whole Earth there, the first move also
  writes `View = wholeEarth` (`settingslogic.mjs` `fineTune`).
- **Select a body** (`settingslogic.mjs` `selectBody(id)`): writes `Body` only. The Earth's place,
  `BodyPlaces`, the motion and every other entry stay.
- **Choose a body's place or coordinates** (`chooseBodyPlace`, `useBodyCoordinates`): writes
  `BodyPlaces` only, with the shown body's entry replaced and the other bodies' valid entries kept
  (`config.mjs` `bodyPlacesWith`).

## Validation

Two layers keep the camera finite:

- **Configuration ranges** (`settingsFromValues`): the user ranges above, the per-parameter fallback
  and the rejected-place rule. `WallpaperView` applies them to every configuration value.
- **Renderer safety** (`config.mjs` `safeInputs`, `SAFE_LIMITS`): the scheduler passes its raw
  inputs through it before every use, also for values assigned to `EarthView` directly. Non-finite
  numbers become the Whole Earth value of the parameter, 0 for the place, and the defaults for the
  orbit speed, the sun offset, `maxFps` and `maxIntervalMs`. Finite values are kept within the camera
  maths' domain: `zoom` 0.01 … 10000 (0 puts the camera at infinity), `fov` 1 … 179 degrees,
  `shiftX`/`shiftY` −10 … 10, latitude −90 … 90, orbit speed −360 … 360 degrees per second;
  `pitch`, `heading`, `tilt` and `sunOffset` beyond ±360 degrees and every longitude are wrapped into
  [−180, 180), which shows the same picture. These limits are wider than the user ranges, so
  `EarthView` keeps accepting any value inside them; the redraw interval is computed from the same
  safe values, so a hostile input can neither throw in an update nor stop the scheduler.

## Camera flights

When the camera's target changes, the camera glides to it instead of jumping. A target change is a
change of the place (`lat`, `lon`), of a view parameter (`zoom`, `pitch`, `heading`, `tilt`, `fov`,
`shiftX`, `shiftY`, and with them `view`), of `motion` or of `sunOffset`: through the configuration,
a default-place change, or a direct `EarthView` assignment. Entering and leaving the
[Earth & Moon view](#the-earth--moon-view) or an [ISS view](#the-iss-views) is a cut instead, and inside these
views these changes do nothing.

The model is upstream's camera smoothing (`updateCamera` and `settling` in
`reference/earth-now/web/index.html`), ported in `flight.mjs`:

- **Rate:** `RATE_PER_SECOND` = 1.6. Upstream applies `cam += (target − cam) · (1 − exp(−dt · 1.6))`
  every frame.
- **Offsets:** the flight starts from the camera last shown; `offset = shown − target` per key.
  Longitude takes the shortest way, `wrap180(shown.lon − target.lon)` (upstream's `lonErr`), so a
  flight from 170° to −170° crosses the antimeridian over 20°, and an antipodal change has an offset
  of 180°. Every other key is linear, heading included (−170° → 170° turns 340°, as upstream).
- **Camera at time t:** `target + offset · exp(−1.6 · t)` per key, longitude wrapped, where t is the
  wall-clock time since the flight started (real milliseconds, independent of `timeScale`).
- **Settled:** every `|offset · exp(−1.6 · t)|` within its threshold, upstream's `settling`
  thresholds: 0.002 for `zoom`, 0.02 for every other key (degrees, or frame units for the shift).
  The flight lasts `settleSeconds = max over keys of ln(|offset| / threshold) / 1.6`; offsets already
  within their thresholds make no flight. At the settle instant the camera shows the exact target.

**Deviation from upstream.** For a constant target the closed form equals upstream's per-frame
iteration at the same summed time (Node checks this at 30 and 60 frames per second), so a flight
depends only on the clock, not on how many frames were drawn. For a moving target (`orbit`, `sun`)
the offset decays while the target keeps its own wall-clock motion: there is no steady orbit lag, so
upstream's orbit threshold `|speed| / 1.6 + 0.5` is not needed and the longitude settles at 0.02° in
every motion mode.

**Retargeting.** A target change during a flight starts a new flight from the camera last shown, so
there is no jump; several changes in one event-loop turn (for example latitude and longitude of one
configuration change) make one flight to the final target.

**A system clock that is set.** A flight that is under way when the system clock is set back lands on its target with the
next update ([pacing.md](pacing.md#boost)); a clock set forwards brings the end nearer by the step.

### Durations

| Flight | Largest offset / threshold | Duration | Frames at 30 fps |
|---|---|---|---|
| Antipodal place change (longitude 0° → 180°) | 180 / 0.02 | ln(9000) / 1.6 = 5690.6 ms | 170.7 |
| Longest over the validated ranges (heading −180° → 180°) | 360 / 0.02 | ln(18000) / 1.6 = 6123.8 ms | 183.7 |

The longest flight is the largest range-to-threshold ratio over `config.mjs` `RANGES` (heading
360 / 0.02; latitude pole to pole and the antipodal longitude 180 / 0.02; zoom 7.85 / 0.002); moving
every parameter across its whole range at once takes no longer. Both durations are computed in
`tests/node/flight.test.mjs` and measured headless in `tests/pacing/tst_flight.qml`, which checks the
scheduler's flight duration against the formula within 1 ms.

During a flight the boost's `FrameAnimation` drives the scheduler's updates at `maxFps`
([pacing.md](pacing.md#boost)). In the headless runs made for this document (Xvfb, Mesa llvmpipe,
`maxFps` 30, frozen clock, `fixed` motion) the antipodal place change made 181 to 187 scheduler
updates and swapped 561 to 563 frames, the longest flight 197 to 201 updates and 603 to 607 frames,
and the 20° antimeridian flight (4317.3 ms) 137 to 143 updates. The update count exceeds
`duration · maxFps` because an animation tick may update up to 4 ms early, which allows at most
`1000 / (1000 / 30 − 4)` ≈ 34.1 updates per second; the test's band is
`[0.8 · expected − 1, 1.15 · expected + 2]` with `expected = duration · maxFps / 1000`. The frames
follow the render loop's animation ticks (Xvfb has no vsync), as for every boost. After the settle
instant one landing update shows the exact target, the timer takes over with the normal interval, and
no frame follows: zero frames in the 2000 ms after settling.

### When there is no flight

- **Start-up:** the first update shows the target. Changes before the scheduler's first update start
  no flight, and `WallpaperView` creates the `EarthView` only once the place is known, so resolving
  the default place makes no flight.
- **Pause and resume:** pausing cancels a flight and its boost; changes while paused start none; the
  synchronous update on resume shows the target.
- **`orbitSpeed`:** the orbit is re-based at the current camera longitude and continues without a
  jump.
- **Clock, frame-rate and size changes** (`clockStart`, `timeScale`, `maxFps`, `maxIntervalMs`,
  `pixelWidth`, `pixelHeight`, `width`, `height`) redraw once; a flight in progress continues.
- **The Earth & Moon view:** entering and leaving it is a cut, which cancels a flight in progress or
  requested in the same event-loop turn; inside it the camera entries, the place and the motion make
  no flight and no redraw, and a size change re-fits the view's camera with one redraw.
- **[The ISS views](#the-iss-views):** the same for entering, leaving and changing between them, and for
  the change from the fallback orbit to the live one.
- **A change of the body:** a cut with the next update, also when Saturn's fit changes the zoom and
  the camera moves to the new body's place: the place, zoom and motion changes of the same
  event-loop turn start no flight, and a flight in progress ends. The orbit starts again from the
  place. While paused, the resume update makes the cut. The maps follow in two phases with one frame
  without a globe between them ([renderer.md](renderer.md#other-bodies)).

## Views for another body

With `Body` naming the Moon or a planet, `EarthView.body` shows that body instead of the Earth
([renderer.md](renderer.md#other-bodies)); the settings page's Body section selects it
([settings.md](settings.md#body)).

- **Views:** every built-in view applies to the body, in its radii, with the zoom multiplied by the
  body's fit (`bodylook.mjs` `fit`, upstream's `BODIES[...].fit` and `bodyFit()`): 0.5 for Saturn, so
  that its rings fit, and 1 for every other body. A fine-tuned zoom is multiplied too. The stored
  `earthMoon` acts as Whole Earth, since the Earth & Moon view shows the Earth.
- **Place:** the camera stands over the body's place: its entry of `BodyPlaces`, else its first place
  in upstream's `Planet.places` ([place.md](place.md#places-on-other-bodies)). The Earth's place
  entries (`PlaceChosen` …) stay stored and apply again with the Earth; no default place is derived
  while another body is shown.
- **Motions:** `fixed` stays above that place, `orbit` circles the body at `OrbitSpeed`, `sun`
  keeps the camera 55° west of the body's sub-solar point (`astronomy.mjs` `bodyState`), and
  `fromEarth` shows the body as seen from the Earth ([below](#as-seen-from-the-earth)); the redraw
  interval follows the body's rotation, sub-solar and sub-Earth rates ([pacing.md](pacing.md#other-bodies)).
  The light-time enters only `fromEarth`; the other motions show the body's state at the instant
  ([decisions.md](decisions.md#planets-and-moon)).
- **Switching** the body is a cut ([When there is no flight](#when-there-is-no-flight)).

### As seen from the Earth

`Motion` `fromEarth`, offered for every body but the Earth, shows the body as it looks from the Earth
now, with its real phase (upstream's motion `earth`, `targetLon`/`targetLat` in
`reference/earth-now/web/index.html`). The camera stands over the body's sub-Earth point:

- the state is `bodylook.mjs` `bodyStateForMotion(body, "fromEarth", t)`, which is
  `astronomy.mjs` `bodyState(body, t, { lightTime: true })`: the body as its light now reaching the
  Earth left it. The same helper gives the scheduler's camera, the body's Sun in the shader, the night
  sky's exposure and the info line, so all four agree. From it `bodylook.mjs` `litFromEarth` gives the
  share of the disc lit as seen from the Earth; below 6 % the night side of every body but the Moon is
  raised slightly ([renderer.md](renderer.md#other-bodies)) and the info line adds its night-side note
  ([settings.md](settings.md#info-line)), as in Earth Now;
- longitude `pacing.mjs` `cameraLonAt({ motion: "fromEarth", subEarthLon })`, the sub-Earth longitude
  wrapped; latitude `cameraLatAt({ motion: "fromEarth", subEarthLat })`, the sub-Earth latitude (every
  other motion keeps the place's latitude);
- the place's coordinates do not move the camera in this motion; they apply again in `fixed`, `orbit`
  and `sun`;
- a change into or out of `fromEarth` flies like any motion change, except in the turn of a body
  change, which is a cut.

Through the camera, the sub-Earth point agrees with the JPL Horizons fixtures of
`tests/node/fixtures/horizons/` (`tests/node/fromearth.test.mjs`) within the bounds of
`astronomy.horizons.test.mjs` in longitude and within these latitude bounds, the measured maxima
rounded up: Moon 0.01°, Mercury 0.01°, Venus 0.01°, Mars 1.57°, Jupiter 0.01°, Saturn 0.08°, Uranus
0.03°, Neptune 0.51°. The geometric state (`fixed`) misses the Horizons longitude by 30.08° for
Jupiter, 49.28° for Saturn, 60.01° for Uranus and 96.60° for Neptune: the light-time turns the giant
planets by their rotation over the travel time.

## Views for the Sun

With `Body` `sun`, `EarthView.body` shows the Sun instead of the Earth
([renderer.md](renderer.md#the-sun)); the settings page's Body section selects it
([settings.md](settings.md#body)).

- **Views:** every built-in view applies, in solar radii, with the fit 1 (upstream's
  `BODIES.sun.fit`). The stored `earthMoon` acts as Whole Earth.
- **Place:** the camera stands over the Sun's single place (0, 0), upstream's `Planet.places` for the
  Sun (`bodylook.mjs` `firstPlace("sun")`). The Sun has no named places and no coordinates;
  `BodyPlaces` keeps every other body's entry and none for the Sun.
- **Motions:** `fixed` stands still in front of the Sun (the disc faces the camera from every side,
  so nothing turns; only the granulation moves), and `orbit` circles it at `OrbitSpeed`. There is no
  `sun` (no sub-solar point to follow) and no `fromEarth`; a stored one acts as `fixed`, where upstream
  falls back to `orbit` (`setBody` in `reference/earth-now/app/main.swift`). The redraw interval follows
  the granulation and the orbit ([pacing.md](pacing.md#the-sun)).
- **Switching** to or from the Sun is a cut ([When there is no flight](#when-there-is-no-flight)).

## The Earth & Moon view

The view `earthMoon` shows the Earth and the Moon side by side from far out, both as they are at the
shown instant. It is a built-in view that places its own camera (`package/contents/ui/earthmoon.mjs`);
the decisions behind it are in [decisions.md](decisions.md) ("Planets and Moon").

**The camera rule** follows upstream's `updateEarthMoonCamera` (`reference/earth-now/web/index.html`,
1331–1345):

- the camera stands `DISTANCE` = 160 Earth radii from the Earth's centre, opposite the Moon and turned
  `SIDE_ANGLE_DEG` = 8° sideways: position = 160 · (−cos 8° · m̂ + sin 8° · side), with m̂ the Moon's
  direction (`astronomy.mjs` `moonPositionEarthFixed`);
- it looks at the Earth–Moon midpoint, with the Earth's north as world up: `right` is horizontal, so
  the picture is never rolled;
- the frame's half-angle is the larger of the angles from the look direction to the Earth's far edge
  (radius 1) and to the Moon's far edge, times `FIT_MARGIN` = 1.35;
- landscape (width ≥ height): that half-angle spans the half width, with a vertical field of view of
  at most `MAX_FOV_DEG` = 40° (upstream's cap; at 160 Earth radii it never binds);
- portrait: the half-angle spans the half width, the shorter side, so the view is fitted with north
  up instead of a rolled camera.

**The side direction** is `unit(n × m̂)`, with n the J2000 ecliptic north pole turned to the
Earth-fixed frame of the instant (`sky.mjs` `skyMatrix`): the ecliptic direction perpendicular to the
Moon, towards its motion. It is defined at every instant, full and new Moon included. Upstream's side
direction, the Sun's direction perpendicular to the Moon's, vanishes at full and new Moon, where its
camera swings round: at the 2025 syzygies of the Node test it turns up to 1.92° per minute, the view's
camera at most 0.0105° per minute among the stars.

**Before the size is known** (a width or height not positive and finite), the camera is fitted to a
1920 × 1080 landscape frame; the size change that follows re-fits it.

**Entering the renderer:** `earthMoonParams(time, width, height)` is `camera.mjs`
`paramsFromBasis(earthMoonCamera(time, width, height))`, the inverse of `cameraBasis` and
`frameGeometry`: the camera becomes ordinary camera parameters (`lat`, `lon`, `zoom`, `pitch`,
`heading`, `tilt`, `fov`, shift 0) that reproduce its basis and focal length to 1e-9. The globe, the
night sky, the view's Moon and every pacing term then work in this view through `camera.mjs`
unchanged. A basis whose look direction points at the Earth's centre has no heading: there
`paramsFromBasis` takes heading 0 and the roll goes into `tilt`.

**What the entries do in it:** `RedrawScheduler.qml` `targetAt` returns `earthMoonParams` for the
instant and the pixel size while `earthMoon` is true. `Zoom`, `Pitch`, `Heading`, `Tilt`, `Fov`,
`ShiftX`, `ShiftY`, `FineTuned`, the place, `Motion`, `OrbitSpeed` and the sun offset do not move
its camera: a change of any of them makes no flight and no redraw (the orbit's bookkeeping is still
re-based). The place still names the info line's place, and all of them apply again when another view
is selected. The settings page disables the fine-tuning controls in this view and notes in Place and
Motion that the view places its own camera ([settings.md](settings.md#view)).

**The cut:** a change of the `earthMoon` input (once the scheduler has started) marks a cut and posts
one update. That update handles the cut before a pending flight: it cancels any flight in progress or
requested, and shows the new target directly, whichever change handler of the same event-loop turn
ran first. Entering or leaving the view therefore costs one update and no flight frames; while paused,
the update on resume makes the cut. Entering, the Moon appears with one more update once its map has
loaded ([renderer.md](renderer.md#the-earth--moon-views-moon)). A size or orientation change in the
view re-targets with one update, which is a cut by construction.

## The ISS views

`EarthView` has two views that fly with the International Space Station, `issChase` (ISS Chase) and
`issAbove` (Above the ISS), chosen with the entry `View` ([settings.md](settings.md#view)). Like Earth & Moon they
place their own cameras; `camera.mjs` `placesOwnCamera(view)` is true for these three views, and `viewPreset` gives
Whole Earth's parameters for them. The decisions are in [decisions.md](decisions.md#iss).

**The cameras** (`iss.mjs` `ISS_VIEWS`, upstream's numbers; the table with the look directions is in
[iss.md](iss.md#cameras)):

- **ISS Chase** flies 1150 km behind, 900 km above and 160 km to the right of the station and looks past it
  to the horizon, with a field of view of 50° across the shorter side of the frame.
- **Above the ISS** floats 2500 km above and 300 km behind the station and looks down on it, the flight
  direction up in the picture, with a field of view of 40°.

The station stands still in both pictures while the ground moves through them. In ISS Chase the horizon is
always in the frame.

**The station** is drawn as a [3D model](iss.md#the-model) 4300 times its true size in ISS Chase and 3800
times in Above the ISS. It is not true to life: at its true size it would be a fraction of a pixel. Its
place, its light and its arrays are the real ones of the instant. Neither view shows the marker or the label
"ISS"; Above the ISS shows the station's path behind the model while `issPath` is on, whatever `iss` says,
ISS Chase never does.

**In the scheduler** `targetAt` returns `issViewParams` for the station at the instant (`stationShown`) and
the pixel size while `issView` is set.

**What has no effect there:** the place, the motion, the orbit speed, the sun offset and the seven camera
parameters. A change of any of them makes no flight and no redraw, and all of them apply again when another
view is selected. The settings page disables the fine-tuning and the motion controls in these views and says in
Place that the place does not move the camera. A size or orientation change re-fits the camera with one update.

**The cut:** entering, leaving and changing between the two views, also from and to Earth & Moon, is a cut
with one update, which cancels a flight in progress or requested in the same event-loop turn; while paused, the
update on resume makes it. Entering from another view costs one more update when the model's table is loaded, and from a view up to
zoom 1 one when the larger cloud map has arrived. From a close view with a [detail window](renderer.md#the-detail-window) the first
update shows the view without the station, one more creates it as soon as a frame has given the tiles up, and another one draws the
[fine relief picture](pacing.md#the-detail-window) that comes back with it. The clouds stay through every change.

**Which orbit.** Both views need the station's orbit, also with `iss` off: `issWanted` is on while one of them
is chosen, and the elements are read from the [record](iss-data.md#the-record) and fetched when a request is due
([iss-data.md](iss-data.md)); with a record a start shows the live orbit in its first picture, on the lock screen too.
The update that shows the view takes, by
`iss.mjs` `viewOrbit`:

- the **live orbit** while there are elements at most 14 days from the instant. `EarthView.issLive` is true;
- otherwise the [**fallback orbit**](iss.md#fallback-orbit), a typical orbit and not the station's position, at
  once after a failed or refused request and with elements that are too old. `issLive` is false;
- while a request may still be answered, nothing for at most 2 s of real time: the scheduler
  [waits](pacing.md#scheduling), the picture before stays, and at start-up the view is black. Then the fallback
  orbit. A pause starts the 2 s again.

Live elements that arrive while the fallback orbit is flown change the picture with one update, a cut.

**With another body** or the Sun shown, `issView` is `""`: the view acts as Whole Earth and asks for no orbit.
Back on the Earth with an ISS view chosen, the globe stays hidden while the view waits, so that no frame shows
the Earth from the camera of the other body.

The redraw interval is in [pacing.md](pacing.md#the-iss-views), the cloud map in
[clouds.md](clouds.md#the-iss-views), the picture's order and the memory in
[renderer.md](renderer.md#single-pass).

## Tests

- `tests/node/schema.test.mjs`: the entries of `main.xml` with their types and defaults, the settings
  page's `cfg_` properties against them, and the table
  [Configuration entries](#configuration-entries) against them (one row per entry, its type and
  default).
- `tests/node/config.test.mjs`: defaults, every view, Side View on the left, fine-tuning on and off,
  the per-parameter fallback, clamping at both ends of every range, numeric strings, hostile values
  anywhere, the place rules, orbit speed and motion, the settings-page writes, and `safeInputs`
  giving finite shader uniforms and redraw intervals for NaN, ±Infinity, 0, negative and huge inputs;
  `Body`: the default, the ten values, rejected values (wrong case such as `Sun` and `SUN`, numbers,
  `null`), `earthMoon` and the ISS views acting as Whole Earth with another body and the Sun, and every other field
  unchanged by it; the ISS views never fine-tuned; `Iss` and `IssPath` off only for `false`, for every body and view;
  `DetailTiles` off only for `false`, for every body; `FineClouds` off only for `false`, for every body and cloud mode; `fromEarth` per body and with the Earth, `sun` and `fromEarth`
  acting as `fixed` with the Sun, the Sun's place (0, 0), `BandAnimation` per body, every `BodyPlaces` state and
  `bodyPlacesWith`.
- `tests/node/bodylook.test.mjs`: each body's look against upstream's `planets.js` `BODIES`, the
  places against `main.swift` `Planet.places`, the band flow against `STORMS`, the vortex at the Great
  Red Spot, `bodyStateForMotion`, the bound radii and fits, the Sun's fit against upstream, bound
  radius 3.2, place (0, 0) and `sunPhase`, and unknown ids.
- `tests/node/fromearth.test.mjs`: the sub-Earth point through the `fromEarth` camera against the JPL
  Horizons fixtures for every body, the geometric state missing them for the giant planets, and the
  `fromEarth` rates.
- `tests/node/flight.test.mjs`: the closed form against upstream's per-frame iteration, settling at
  `settleSeconds`, the shortest way in longitude, the two durations, retargeting continuity and a
  moving target.
- `tests/pacing/tst_flight.qml` (headless): the antipodal and the longest flight (duration, updates in
  the band, exact target, normal pacing, zero frames after settling), the shortest way, retargeting
  without a jump (the cameras of the second flight against its path), no flight at start-up or on resume, motion, orbit-speed and size changes,
  and the frame counter's period, which a flight, a cut and a resume with a changed view start again ([pacing.md](pacing.md#what-a-line-holds)).
- `tests/pacing/tst_wallpaperview.qml` (headless): chosen and default place, hostile configuration
  values (finite `cameraParams` and shader inputs, the view keeps rendering and updating, switching to
  them flies to finite values), fine-tuning and reset, Side View on the left, hostile values
  assigned to `EarthView` directly, and the `Body` entry (Mars over its first place without a flight,
  `earthMoon` as Whole Earth for the Moon, `Venus` acting as the Earth), the last place per body
  across switches, `fromEarth` acting as `fixed` with the Earth, and `BandAnimation` per body; the Sun
  over (0, 0) in Whole Earth without a flight, a stored `sun` or `fromEarth` acting as `fixed`,
  `earthMoon` as Whole Earth, and Mars's place surviving a switch to the Sun and back.
- `tests/pacing/tst_bodies.qml` (headless): a body switch is a cut (no flight, the flight duration
  unchanged), also with Saturn's fit ([pacing.md](pacing.md#tests)); `tests/pacing/tst_sun.qml` the
  same for switches to and from the Sun.
- `tests/qml/tst_places.qml`: Qt Quick loads `config.mjs` and `flight.mjs` and gets Node's answers.
- `tests/node/earthmoon.test.mjs`: the Earth & Moon camera keeps the Earth's atmosphere and the Moon
  in frame (margin > 0 px, the globe rect not clipped) at every hour of a synodic month and every
  minute within 3 hours of the 2025-03-14 and 2025-09-07 lunar eclipses, at 3840×2160 and 2160×3840;
  the side vector is finite, unit and perpendicular to the Moon at full and new Moon, and the camera
  does not flip there; `paramsFromBasis` round-trips the view's camera and every built-in view to
  1e-9; north up (no roll); the Moon's orientation; no configuration input and no clock read.
- `tests/node/camera.test.mjs`: `EARTH_MOON_VIEW` and `paramsFromBasis`, its invalid bases.
- `tests/qml/tst_earthmoon.qml`: Qt Quick evaluates `earthMoonParams` to Node's values.
- `tests/pacing/tst_earthmoon.qml` (headless): the cut entering and leaving the view (one update, no
  flight, the target shown), a camera entry and the view changed in one event-loop turn in both orders,
  the ignored entries (zero frames, no flight), the orientation re-fit, the cut while paused.
- `tests/node/iss.test.mjs`: the ISS cameras over a day, `viewOrbit`; `tests/node/camera.test.mjs`:
  `ISS_VIEW_IDS` and `placesOwnCamera`.
- `tests/pacing/tst_iss.qml` (headless): the cuts into, out of and between the ISS views (the first update
  shows the target, no flight), a camera entry and the view changed in one event-loop turn in both orders, the
  ignored entries, the orbit states, another body and the way back ([pacing.md](pacing.md#tests)).
- `tests/render/tst_issviews.qml` (headless): the station at its place in both pictures
  ([renderer.md](renderer.md#render-tests)).
- `tests/pacing/tst_wallpaperview.qml` (without a detail pack) and `tests/pack/tst_packwallpaper.qml` (with one): the
  `DetailTiles` entry ([settings.md](settings.md#map-detail)).
- `tests/pacing/tst_wallpaperview.qml` also checks `View: "earthMoon"` with stored fine-tuning and
  hostile values, and the cut through a configuration change.
