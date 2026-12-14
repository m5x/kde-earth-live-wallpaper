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
- `package/contents/ui/WallpaperView.qml`: reads every entry, passes them through `config.mjs` and
  binds the result to the `EarthView`. `main.qml` only hands it the wallpaper's configuration map.
- `package/contents/ui/RedrawScheduler.qml`: makes the inputs safe and flies the camera.

## Configuration entries

| Entry | Type | Default | Valid values |
|---|---|---|---|
| `View` | String | `wholeEarth` | `wholeEarth`, `closeUp`, `horizon`, `sideView`, `farOut`; anything else acts as `wholeEarth` |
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
| `Motion` | String | `fixed` | `fixed`, `orbit`, `sun`; anything else acts as `fixed` |
| `Clouds` | String | `live` | `live`, `bundled`, `off` ([clouds.md](clouds.md)) |
| `MaximumQuality` | Bool | false | `true` sets the frame-rate cap to 60 instead of 30 ([settings.md](settings.md#maximum-quality)) |
| `InfoLine` | Bool | false | `true` shows the info line ([settings.md](settings.md#info-line)) |
| `NightSky` | Bool | true | only `false` switches the night sky off; any other value keeps it on ([renderer.md](renderer.md#night-sky)) |
| `SkyLabels` | Bool | false | `true` draws the constellation figures, names and deep-sky objects while the night sky is on; any other value keeps them off ([renderer.md](renderer.md#constellations-and-deep-sky-objects)) |
| `DebugFrameCounter` | Bool | false | [pacing.md](pacing.md#frame-counter) |

The fine-tuning defaults are the Whole Earth view's values. The ranges are upstream's slider ranges
(`cameraSection` and the speed slider in `reference/earth-now/app/main.swift`); upstream's speed
slider covers 0.02 … 3 and this port adds the sign for the direction. The ranges live once, in
`config.mjs` `RANGES`; `main.xml` declares no `<min>`/`<max>`.

## View and fine-tuning

`config.mjs` `settingsFromValues(values)` turns the raw entries into
`{ view, viewId, camera, fineTuned, place, orbitSpeed, motion, maxFps, infoLine }`; every number in it
is finite.

- **View:** `View` outside the five ids (or not a string) is `wholeEarth`. `viewId`, the
  `EarthView.view` it selects, is `sideViewMirrored` for `sideView` with `SideViewLeft === true`, and
  `View` otherwise.
- **Fine-tuning off** (`FineTuned` not exactly `true`): the camera is the view's seven values exactly;
  the stored `Zoom` … `ShiftY` are ignored.
- **Fine-tuning on** (`FineTuned === true`): each parameter is its stored value clamped to its range.
  A stored value that is not a finite number or numeric string falls back to the view's value of that
  parameter only.
- **Place:** `PlaceChosen === true` with both coordinates accepted gives the chosen place (latitude
  clamped to [−90, 90], longitude wrapped). Otherwise (not chosen, or a coordinate rejected) no place
  is chosen and the default place applies.
- **Orbit speed** is clamped to [−3, 3]; a rejected value is 0.4. **Motion** outside the three modes
  is `fixed`.
- **Frame-rate cap and info line:** `maxFps` is 60 with `MaximumQuality === true` and 30 otherwise;
  `infoLine` is `InfoLine === true`.

Numbers are accepted by `toFiniteNumber`: finite numbers and trimmed, non-empty numeric strings.
`NaN`, ±Infinity, `null`, `undefined`, booleans, objects, arrays and other strings are rejected.

### The settings page's writes

These writes are the contract between the settings page and the rule above; `config.mjs` returns
each as an entry map, and the page applies them through `settingslogic.mjs` ([settings.md](settings.md#view)):

- **Select a view** (`selectViewWrites(view, sideViewLeft)`): writes `View` (and `SideViewLeft`) and
  `FineTuned = false`, as upstream's `ViewPreset.apply` overwrites the camera values.
- **Reset to the view** (`resetToViewWrites()`): writes `FineTuned = false`. The stored values stay
  and are ignored; the camera flies back to the view's values.
- **Start fine-tuning** (`startFineTuningWrites(values)`): from a non-tuned state, writes the current
  view's seven values into `Zoom` … `ShiftY`, then `FineTuned = true`, so untouched parameters keep
  the view's values and the camera does not move. From a tuned state it writes only `FineTuned = true`.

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
a default-place change, or a direct `EarthView` assignment.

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

## Tests

- `tests/node/config.test.mjs`: defaults, every view, Side View on the left, fine-tuning on and off,
  the per-parameter fallback, clamping at both ends of every range, numeric strings, hostile values
  anywhere, the place rules, orbit speed and motion, the settings-page writes, and `safeInputs`
  giving finite shader uniforms and redraw intervals for NaN, ±Infinity, 0, negative and huge inputs.
- `tests/node/flight.test.mjs`: the closed form against upstream's per-frame iteration, settling at
  `settleSeconds`, the shortest way in longitude, the two durations, retargeting continuity and a
  moving target.
- `tests/pacing/tst_flight.qml` (headless): the antipodal and the longest flight (duration, updates in
  the band, exact target, normal pacing, zero frames after settling), the shortest way, retargeting
  without a jump, no flight at start-up or on resume, and motion, orbit-speed and size changes.
- `tests/pacing/tst_wallpaperview.qml` (headless): chosen and default place, hostile configuration
  values (finite `cameraParams` and shader inputs, the view keeps rendering and updating, switching to
  them flies to finite values), fine-tuning and reset, Side View on the left, and hostile values
  assigned to `EarthView` directly.
- `tests/qml/tst_places.qml`: Qt Quick loads `config.mjs` and `flight.mjs` and gets Node's answers.
