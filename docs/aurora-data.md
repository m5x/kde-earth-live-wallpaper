# The aurora forecast

The Earth's auroras ([decisions.md](decisions.md#auroras)) are drawn from NOAA's OVATION aurora
forecast. This document covers the file, the policy by which it is fetched, how it becomes the picture
the globe's shader samples, when a forecast stops being shown, and what it costs. The policy is part
of the product: the file comes from NOAA's Space Weather Prediction Center (SWPC), the package's third
network host next to the live cloud server ([clouds.md](clouds.md)) and SDO ([sun-image.md](sun-image.md)),
and every install must stay polite to it.

Three files implement it:

- `package/contents/ui/aurora.mjs`: the file's URL, the fetch policy (built from `sunimage.mjs`'s
  window, offset, due-time and conditional-header functions), the parsing of NOAA's file into a
  complete grid, upstream's quantisation and ridge, the cap bound, the picture as a BMP `data:` URL,
  the staleness rule, and the agent, a state machine that decides every request for all views of one
  QML engine (`sharedAgent`). It reads no clock and does no I/O.
- `package/contents/ui/aurora-worker.mjs`: the `WorkerScript` module that performs the request the
  agent decided on, parses the file and encodes the picture, so that none of that work runs on the
  GUI thread.
- `package/contents/ui/AuroraLayer.qml`: the view's side, a child of `EarthView`: it reports what the
  view wants to the agent, runs the worker and the agent's timers, and holds the grid picture in a
  double buffer that the scheduler's updates commit ([Swap and redraw](#swap-and-redraw)).

The wallpaper passes its `Auroras` entry (on by default, [The setting](#the-setting)) to
`EarthView`'s `auroras`; a bare `EarthView` has it off. The globe's shader draws the auroras from the
committed grid ([renderer.md](renderer.md#auroras)); the picture's GPU memory is counted in
[renderer.md](renderer.md#textures).

## The setting

| Entry | Type | Default | Settings page |
|---|---|---|---|
| `Auroras` | Bool | `true` | Display, "Auroras:" switch ("Show auroras (live from NOAA)"), shown only for the Earth, in both the desktop's and the lock screen's settings |

`config.mjs` reads `Auroras` as off only for `false`; any other value, a missing one included, keeps
the auroras on ([settings.md](settings.md#auroras)). It is read whatever the body and kept while
another body is shown. `WallpaperView.qml` passes it to `EarthView.auroras`, and forwards a non-empty
`WallpaperView.auroraUrl` (a test input, default `""`) to `EarthView.auroraUrl`, whose default is
NOAA's URL ([The file](#the-file)). With the auroras off or another body shown no view joins the agent: nothing is requested
and no forecast is held.

## The file

`https://services.swpc.noaa.gov/json/ovation_aurora_latest.json`. Measured for the milestone's design
(three requests; no test, gate step or tool of this repository contacts NOAA):

- A JSON object with `Observation Time` and `Forecast Time` (ISO 8601 UTC, for example
  `2026-12-22T01:28:00Z`), `Data Format` `"[Longitude, Latitude, Aurora]"`, `coordinates` and `type`
  `"MultiPoint"`. `coordinates` holds 65160 triples `[lon, lat, %]`, one per cell of the 360×181 grid
  (longitude 0 … 359, latitude −90 … 90), each cell exactly once, ordered longitude-major
  (`[0, -90, …], [0, -89, …], …, [1, -90, …]`), with integer percentages.
- 152857 bytes on the wire (gzip), 919710 decoded.
- A new file about every 4 to 4.5 minutes. The Forecast Time is the Observation Time plus 77 minutes;
  `Last-Modified` follows the Observation Time by about 7 minutes.
- Apache behind CloudFront: `Content-Encoding: gzip`, a weak `ETag`, `Last-Modified`,
  `Cache-Control: max-age=60`, chunked without `Content-Length`. A GET with `If-None-Match` and
  `If-Modified-Since` of the current file is answered **304 Not Modified** without a body (641 bytes of
  response headers, against 761 for the 200).

**Terms.** SWPC is part of the National Weather Service, whose disclaimer (weather.gov/disclaimer) puts
its information in the public domain, usable for any lawful purpose as long as one does not claim it
as one's own, imply an endorsement by or affiliation with NOAA/NWS, or modify it and present it as
official government material. Its guidelines ask for request cycles that match the data's update
interval and, when a service is unavailable, for retries no more often than once a minute. SWPC's
product page describes OVATION as "a 30 to 90 minute forecast of the location and intensity of the
aurora" and notes that "the aurora is not visible during daylight hours".

## The grid picture

**Parsing** (`parseOvation`). A triple `[lon, lat, v]` belongs to the cell
`lo = ((round(lon) % 360) + 360) % 360`, `la = round(lat) + 90`, upstream's mapping; its value is
clamped to 0 … 100, as upstream's `setOvation` does. The file is accepted only as a complete grid; each
of these is a failure:

- text `JSON.parse` rejects, or a root that is not an object;
- `coordinates` that is not an array of exactly 65160 entries;
- an entry that is not an array of three finite numbers;
- a latitude outside −90 … 90;
- a cell given twice or never;
- an `Observation Time` or `Forecast Time` that is missing, not a string, or not a date `Date.parse`
  reads.

`Data Format` and `type` are not checked.

**Quantisation** (`quantise`): each cell becomes one byte, upstream's `round(v · 2.55)`.

**Ridge** (`ridge`, upstream's `computeRidge`): for the north and the south oval, around the
geomagnetic poles 80.8° N 72.6° W and 80.8° S 107.4° E (upstream's), and for each of 256 magnetic
longitudes φ = (i + 0.5) / 256 · 2π, the grid is sampled bilinearly along the magnetic meridian at the
colatitudes 4° … 50° in steps of 0.5° and weighted by v²: the mid colatitude is the weighted mean (22°
when every sample is 0), the width the weighted standard deviation (3° when empty), the peak the
largest sample. The three are then smoothed along the oval over ±8 columns with the weights
exp(−j² / 24) · (peak + 1) (the peak with exp(−j² / 24) alone); the width is limited to 10° and the
peak, divided by 100, to 1.

**Cap bound** (`capCos`): the cosine of the largest angular distance from the nearer geomagnetic pole of
any cell of at least 4 %, plus 1.5° (one cell diagonal, which bilinear filtering spreads), the angle
capped at 180°. A point farther from both poles has nothing to draw. Without any cell of at least 4 %
it is −2: nothing to draw anywhere. For upstream's synthetic oval with Kp 7 the bound is 37.954°.
`capCosOfGrid` computes the same bound from the quantised grid (`gridOfPicture` reads it back from a
local picture): a cell counts from the byte `SPOT_MIN_BYTE` = round(4 · 2.55) = 10 on. For
integer percentages, as NOAA sends them, that is the percentage grid's own bound: 3 % quantises to 8
and 4 % to 10, while 10 / 2.55 = 3.92 would fall below 4 %.

**The picture** (`combinedRgba`, `bmp24`): one 4096×19 opaque 24-bit BMP (BITMAPINFOHEADER, bottom-up
BGR rows, 233526 bytes), as a `data:image/bmp;base64,…` URL of 311390 characters:

| Columns | Rows | Content |
|---|---|---|
| 0 … 3609 | 0 … 18 | The grid, R = G = B, in ten blocks of 361 columns side by side. Row j of block b is the grid's row y = 18 b + j, latitude 90° − y; its column x is longitude x° E, and column 360 repeats column 0, so that linear filtering across 0°/360° needs no wrap mode (an `Image` texture clamps). The last row of a block is the first of the next one. |
| 3610 … 3867 | 0, 1 | The ridge of the north and the south oval: the second to the 257th of these columns hold the magnetic longitudes 0 … 255, the first holds 255 and the last holds 0 (their wrapped neighbours). The mid colatitude is 16 bits over 0 … 60° in R (high byte) and G (low byte), the width 8 bits over 0 … 12° in B. |
| 3610 … 3867 | 2, 3 | The smoothed peak of the north and the south oval, round(peak · 255) in R = G = B, in the same columns. |

Every other pixel is black.

The width keeps the picture out of Qt Quick's texture atlas ([renderer.md](renderer.md#textures)). The
blocks keep the grid's bilinear filtering in one fetch: the four texels around any point of the grid lie
in one block. Opaque 24-bit pixels reach the GPU unchanged (no premultiplication). How the shader
samples the picture is described in [renderer.md](renderer.md#auroras).

`textureFromText` runs the whole path and returns `{ url, observationMs, forecastMs, capCos, max }`,
a small plain object a `WorkerScript` message carries; `max` is the largest cell value.

## Fetch policy

All times except the request time limit are on the view's scheduler clock (`RedrawScheduler.now()`,
[pacing.md](pacing.md#clock)), the real time in the wallpaper. The policy against NOAA's real server is
checked on real hardware in
[hardware-checklist.md section 24](hardware-checklist.md#24-auroras-the-check-against-noaas-real-server).

### Windows and offset

Time is divided into windows of 30 minutes (`CHECK_INTERVAL_MIN`), aligned to UTC. Each process draws
one fraction f uniform in [0, 1) (`Math.random()`) when the forecast is first wanted; the check
offset is ⌊f · 30 min⌋, so the installs are spread evenly over each window. The interval is fixed;
there is no setting for it.

### When a check is due

For the file's URL, while at least one active view wants it (a view joins while the Earth is shown
with the auroras on, and is active while joined and not paused), the due rules of `sunimage.mjs`
`dueTime`:

1. after `n > 0` consecutive failures: at the failure time plus min(60, 2^(n−1)) minutes;
2. otherwise, while nothing is held (no forecast and no validators: at start-up, after the last view
   left): at once, an unconditional GET;
3. otherwise: at the offset into the window after the last checked one (the window of the last
   successful check). A window the clock has moved back into counts as unchecked.

### A check

One **GET**, never a HEAD, sent by the worker's `XMLHttpRequest`: with the validators of the forecast
held, `If-None-Match` (its `ETag`) and `If-Modified-Since` (its `Last-Modified`), each only when the
server sent it. The worker parses the answer and encodes the picture and replies
`{ seq, status, etag, lastModified, texture }` (`texture` null unless a 200 parsed).

- **304** while a forecast is held: a successful check; nothing shown changes.
- **200 with a forecast:** the one GET is both the check and the download, and nothing is written to
  disk. Its validators are kept, and the forecast becomes the version every joined view is shown while
  it is fresh ([Staleness](#staleness)).
- **Failure:** any other status, a refused or failed connection (status 0), the time limit, a 200
  that does not parse into a complete grid, and a 304 while nothing is held. The failure count rises by
  one and rule 1 schedules the retry: 1, 2, 4, 8, 16, 32, 60, 60 … minutes. The forecast held and its
  validators are kept, so it stays shown until it is stale, and the retry is conditional.

### Requests in flight, pause and abort

- At most one request is in flight per agent; every dispatch carries a sequence id, and an answer or
  a time-out with a stale id is ignored.
- The time limit is 120 s of real time (`REQUEST_TIMEOUT_MS`, the live clouds' GET limit), from the
  dispatch to the worker's reply; the owning view runs the timer.
- While every view that wants the forecast is paused, no request is sent and no timer runs. A
  request nobody active wants any more (pause, auroras off, another body, destruction) is aborted
  (the message `{ abort: seq }`; the worker aborts its `XMLHttpRequest` and sends no reply); an aborted
  attempt is neither a check nor a failure.
- When the owner pauses or leaves while another active view wants the forecast, the GET is aborted
  and sent again for that view at once.
- On resume, a check happens only when one is due.
- The layer sends the GET to its worker (`{ seq, url, headers }`) and ignores a reply whose `seq` is
  not its current request's, a reply from a worker it has released, and every reply after the view's
  destruction. A pause, a leave (`auroras` off, another body, the frame without a globe of a body
  change) and the view's destruction each abort the view's own request (`{ abort: seq }`); the
  agent then hands the request to another active view that wants it, or drops it.

### Release and return

When the last joined view leaves, the forecast and its validators are released, and each view that
left releases its picture with its next scheduler update. The failure count, the retry time and the
last check stay. Joining again costs one unconditional GET at once (rule 2), or waits for the retry
time while a backoff runs. A paused view stays joined and keeps the forecast and its picture.

A view joins while `EarthView`'s maps are those of the Earth (also in the Earth & Moon view), its
`auroras` is on, no local picture (`auroraGridImage`) is set and its worker is ready. The layer
creates its `WorkerScript` when the forecast becomes wanted and destroys it after the agent has been
told that the view left, so a view that does not want the forecast holds no worker; a joining view's
first request waits for its worker to be ready.

### Sharing between views

One agent per QML engine (`sharedAgent`): all views of the engine share one check per window and one
forecast, and a view that joins while a forecast is held is shown it at once, with no request. The
views share the `data:` URL string held by the agent; each loads it into its own `Image`s, without Qt
Quick's pixmap cache (`cache: false`), and so decodes its own copy of the picture. Whether plasmashell
gives several screens one QML engine (and so one agent) is to be checked on hardware with more than
one screen; otherwise each engine checks on its own. The check is
[hardware-checklist.md section 22](hardware-checklist.md#22-auroras-two-screens-one-engine-one-request).

### Swap and redraw

The layer holds the picture in two hidden `Image`s used as a double buffer, outside the window (no
visual parent): a hidden `Image` inside the window still asks the window for a frame when its picture
arrives. A new version loads into the image not shown; when it reaches `Image.Ready` the layer emits
`shownChanged()` and the view calls `scheduler.boost(0)`. The update that follows calls
`AuroraLayer.commit()` in `onFrameRequested`, right after the Sun's picture: the new picture becomes
the committed one (and is moved into the layer), the old one is released (`source` cleared, out of
the window). A removal for staleness, a release on leaving and a released local picture likewise ask
for one update, which commits the release. So a new grid costs exactly one update and one frame, and
its removal one update; a 304, a failure (which keeps the grid shown) or a timer firing costs none.
While the view is paused nothing is drawn: a picture that becomes ready then is committed by the
update of the resume. The pacing tests measure these costs and the rates with and without the
auroras ([pacing.md](pacing.md#auroras)). `EarthView`'s read-only `auroraGridShown`, `auroraCapBound`,
`auroraObservationMs` and `auroraGridSource` follow the committed picture, so they change only with
the scheduler's updates. The globe's shader samples the committed picture
([renderer.md](renderer.md#auroras)); a released picture is freed at once, and its texture with the
window's next frame after the commit's ([renderer.md](renderer.md#textures)).

### The lock screen and no network

A `WorkerScript`'s `XMLHttpRequest` uses the network access manager factory of the engine that
created it (qtdeclarative `src/qmlworkerscript/qquickworkerscript.cpp`), so the lock screen greeter's
refusal of non-local requests applies to it as well: there, as without a network, every GET ends
with status 0 and backs off silently, no grid is shown, and nothing is written to disk. That no
request leaves the lock screen is checked on real hardware in
[hardware-checklist.md section 23](hardware-checklist.md#23-auroras-on-the-lock-screen).

### No disk cache

Nothing is written to disk. A plasmashell restart starts with one unconditional GET.

### Clock rules

- A window counts as checked only if it is the current one, so after the clock moves back into an
  earlier window that window counts as unchecked.
- A retry time more than 60 minutes ahead (after the clock moved back) is reset to now plus the
  current backoff.
- Every firing of the check timer re-evaluates against the scheduler's clock.

## Staleness

A forecast is shown only while the scheduler's clock is at most 30 minutes past the file's Forecast
Time (`fresh`, `STALE_AFTER_FORECAST_MS`). The file's own time is used, not the time of the last
check, because a stalled NOAA pipeline would answer 304 for ever. In the design's measurement the
Forecast Time lay about 69 minutes after the fetch, so a forecast is shown for about 1 h 39 min after
its fetch: that rides out the failed checks of three windows with backoff, and a forecast is never
shown more than half an hour past the instant it forecasts.

While a view is shown a forecast, its check timer is armed for the earlier of the next due check and
1 ms after the staleness instant; that evaluation removes the forecast, one `show(null)`. A stale
forecast stays held with its validators, so the next check is conditional, but it is not shown again;
a 200 with a fresh Forecast Time is shown. A forecast that is already stale when it arrives is held
and never shown. The rule is evaluated against the scheduler's clock at each evaluation, so a clock
moved back before the staleness instant shows a held forecast again.

## Requests and bytes per day

Per process and day, against NOAA's cadence (each check finds a new file), with NOAA's sizes above and
the request headers as Qt 6.12's `XMLHttpRequest` sends them over HTTP/1.1 (193 bytes, 283 with
NOAA-length validators; measured against a loopback server with NOAA's host name substituted):

| | GETs a day | Downloads a day | Bytes a day |
|---|---|---|---|
| Typical | 48 | 48 | 7387158 (7.39 MB) |

A check that finds the file unchanged is a 304: 924 bytes of HTTP headers (283 request, 641 response),
plus the TLS connection; TLS bytes and HTTP/2 header compression are not measured here.

**Worst case.** Attempts follow each other at the backoff delays until one succeeds, and a success
marks its window as checked, so a window holds at most the attempts at the backoff offsets 0, 1, 3, 7
and 15 minutes: **5**. A 24-hour span touches at most 24 h / 30 min + 1 = 49 windows, so at most
**245** GETs a day, plus at most 5 per return to the Earth. `tests/node/aurora.test.mjs` simulates 24
hours against servers that always send a new file, always answer 304, always fail (status 0 and 503),
always send an unparsable file, and fail k times per window before succeeding, at three start times,
two latencies, one and two views, with and without a return every 13 minutes, and checks every count
against that bound. Without returns the largest simulated total was 240 GETs and the most bytes
7542191 (7.54 MB, from a server that fails four times per window); two views make the same 48 GETs as
one; a return every 13 minutes (110 returns) gave 115 GETs.

## Costs

Measured on the development machine (AMD Ryzen 9 5900X, Qt 6.12.0, QML V4, `offscreen` platform),
seven runs each, with synthetic files in NOAA's format served gzip-compressed from 127.0.0.1: a weak
grid (upstream's synthetic oval for Kp 1, largest value 20 %) and a strong one (Kp 7, 100 %). Medians,
with the range:

| Step (ms) | Kp 1 | Kp 7 |
|---|---|---|
| `parseOvation` (`JSON.parse` and the grid) | 79 (74–95) | 77 (72–96) |
| `quantise` | 5 (5–8) | 5 (5–6) |
| `ridge` | 40 (40–51) | 40 (39–69) |
| BMP and base64 | 20 (20–65) | 20 (20–21) |
| `textureFromText` | 152 (143–211) | 152 (138–153) |
| Worker round trip (request, parse, encode, reply) | 186 (147–216) | 173 (149–186) |
| GUI event loop's largest gap, idle | 11 (11–11) | 11 (11–11) |
| … with `textureFromText` on the GUI thread | 152 (147–219) | 163 (153–202) |
| … with the work in the worker | 11 (10–11) | 11 (10–11) |

The gap is that of a 1-ms `Timer`, whose granularity there is 11 ms. On the GUI thread the work would
stall the event loop by about 150 ms per new file; in the worker the loop's largest gap stays that of
idle. So the request, the parsing and the encoding run in the worker, and the GUI thread receives only
the reply.

Through the layer, in an `EarthView` on Xvfb (xcb, the OpenGL RHI, Mesa llvmpipe, the same machine),
seven runs against the loopback server of the tests with the Kp 7 file: the worker round trip, from
the dispatch to the agent's report of the reply, 203 ms (193–213); the decode of the `data:` URL to
`Image.Ready` 11 ms (11–12), in each view; the GUI event loop's largest gap while the request is in
flight 12 ms (11–13), against 11 ms idle (the reply, a 311390-character string, is converted and handled
on the GUI thread).

**Memory:** the `data:` URL is 311390 characters (622780 bytes as UTF-16), held by the agent while a
forecast is held. The decoded picture is 4096 × 19 × 4 = 311296 bytes per view, and as much again while
a new one is loaded and not yet committed. The parsed JSON exists only inside the worker, while it
parses.

## Tests

- `tests/node/aurora.test.mjs` (gate step (f)): parsing complete synthetic files and the failures,
  the quantisation, the picture's layout read back by a BMP decoder in the test, the ridge against the
  analytic oval, the cap bound against the spherical law of cosines and from a quantised grid,
  staleness, the agent with fake
  views on a simulated clock, and the requests and bytes per day above.
- `tests/node/aurora-worker.test.mjs` (gate step (f)): the worker's message protocol, with a fake
  `WorkerScript` and a fake `XMLHttpRequest`.
- `tests/qml/tst_aurora.qml` (gate step (g)): Qt Quick evaluates the module to Node's answers, the
  picture's URL decodes in an `Image` to 4096×19, and the worker loads in a `WorkerScript` and answers a
  request to a refused loopback port.
- `tests/clouds/tst_aurora.qml` (gate step (i), run by `tools/clouds-test.sh` against a loopback
  stand-in for NOAA with NOAA's headers, [development.md](development.md#live-aurora-tests)): the
  conditional headers (the weak `ETag` verbatim), gzip, one view and two views sharing one GET, a
  request handed over when its owner is destroyed, a 304 without a frame, exactly one update and one
  frame per new file, a released picture not held in Qt Quick's pixmap cache, the backoff, a hung
  request ended by its time limit as one failure, a refused connection committing nothing, a pause
  aborting the request in flight with zero frames and updates while paused and one check and one
  commit after the resume, a local picture ready while paused committed by the resume's update, the
  staleness removal as one update, no request with another body, with the auroras off, while paused or
  with a local picture, and the release and return; every request goes to 127.0.0.1.
- `tests/pacing/tst_aurora.qml` (gate step (h), run by `tools/pacing-test.sh`, which starts the same
  loopback server for it, [development.md](development.md#pacing-tests)): the redraw rate of every
  view and motion mode with a strong grid committed equal to the rate without the auroras, zero frames
  while paused, a picture ready while paused committed by the resume's single update, one update per
  committed file and one update for the stale-forecast removal, with nothing after it
  ([pacing.md](pacing.md#auroras)).
- `EarthView`'s test inputs: `auroraUrl` (the file's URL), `auroraCheckOffsetMs` (the check offset
  within each window, NaN for the random one), `auroraRequestTimeoutMs` (the request's time limit,
  NaN for 120 s) and `auroraGridImage` (a local grid picture in place of the forecast: its cap bound
  read back from its grid rows with `capCosOfGrid`, no Observation or Forecast Time, never stale, no
  request); the read-only `auroraGridShown`, `auroraCapBound` (NaN while no grid is committed),
  `auroraObservationMs` and `auroraGridSource`. `auroras` is off for a bare `EarthView`; the
  wallpaper passes its `Auroras` entry, and `WallpaperView.auroraUrl` (default `""`) forwards a
  non-empty URL.
- `tests/pacing/tst_wallpaperview.qml` (gate step (h)): the `Auroras` entry reaches the view (only
  `false` is off), the shown Earth with the auroras on makes exactly one request to a closed loopback
  port, the entry switched off and another body make none, and the default is on with NOAA's URL.
- `tests/clouds/tst_aurorawallpaper.qml` (gate step (i)): the assembled `WallpaperView` against the
  loopback stand-in: with `Auroras` at its default, nothing while paused, then exactly one GET and the
  grid committed with the shader's term on; with the auroras off, another body (Mars, the Sun, the
  Moon) or paused, no request; switched on or back to the Earth, exactly one GET; switched off, the
  grid released.
- `tests/settings/tst_settingspage.qml` (gate step (j)): the switch for the Earth only in both
  settings hosts, its writes, Defaults and the keyboard, and the wallpaper's view honouring it.
- `tests/node/aurora-fixtures.mjs`: the synthetic files in NOAA's format (upstream's `synthOvation`,
  any per-cell function, and broken variants), imported by all three.

No test and no gate step contacts `services.swpc.noaa.gov`: a bare `EarthView` has the auroras off;
the agent tests use 127.0.0.1 URLs and answer them themselves, the worker test fakes
`XMLHttpRequest`, the QML test asks only `127.0.0.1:9`, where nothing listens, and the layer's tests
set `auroraUrl` to the loopback server or to `127.0.0.1:9`, or use `auroraGridImage`; every test that
creates a `WallpaperView` pins `Auroras: false` or points `WallpaperView.auroraUrl` at 127.0.0.1
([development.md](development.md#pacing-tests)). `tests/clouds/tst_aurora.qml`,
`tests/clouds/tst_aurorawallpaper.qml`, `tests/pacing/tst_wallpaperview.qml` and
`tests/settings/tst_settingspage.qml` check that every request of the agent went to 127.0.0.1, and the
other test files that create a `WallpaperView` check that the agent made none.
