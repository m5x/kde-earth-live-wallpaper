# The Sun's live image

With the Sun shown ([renderer.md](renderer.md#the-sun)) and the live image on, Earth Live shows NASA's
latest picture of the Sun's disc from the Solar Dynamics Observatory (SDO) instead of the drawn,
procedural disc; the corona stays drawn. This document covers where the picture comes from, the policy
by which it is fetched, and how the disc is found in it. The policy is part of the product: the
picture comes from NASA's server, the package's second network host next to the live cloud server
([clouds.md](clouds.md)), and every install must stay polite to it.

Three files implement it:

- `package/contents/ui/sunimage.mjs`: the image URL, the check intervals, the fetch policy as pure
  functions, upstream's limb rule, the caption limit, base64, and the agent, a state machine that
  decides every request for all views of one QML engine (`sharedAgent`). It reads no clock and does
  no I/O.
- `package/contents/ui/SunImageLayer.qml`: one per view. It performs the requests the agent decides
  on, reads the disc of a new picture with a hidden `Canvas`, and holds the picture in two `Image`s.
- `package/contents/ui/EarthView.qml`: the public properties below; `sunEffect` samples the layer's
  shown image.

## The image

`https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg`: SDO's HMI continuum
("quick-look") picture of the visible disc, a 1024×1024 JPEG. Measured for the milestone's design
(two requests): 203245 bytes; the server sends `ETag`, `Last-Modified` and `Cache-Control: no-cache,
no-store, must-revalidate`, and answers a GET with `If-None-Match` and `If-Modified-Since` of the
current picture with **304 Not Modified** and no body (response headers 411 bytes, against 451 for the
200). SDO publishes a new picture every 30 minutes (the directory listing's file times); the picture
shows the Sun about 25 minutes before its file time. A caption ("SDO/HMI Quick-Look Continuum: …") is
burned into rows 995–1005 (x 4–321), below the disc, which spans x and y 29–994.

Terms (SDO's rules page, recorded in the design): not copyrighted unless noted; the requested credit
is "Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams.", given in [`CREDITS.md`](../CREDITS.md),
the README and the settings page's About section; browse products are not for science.

## The setting

| Entry | Type | Default | Settings page |
|---|---|---|---|
| `SunLiveImage` | Bool | `true` | Display, "Live image:" switch, shown only for the Sun |
| `SunCheckInterval` | Int, minutes | `30` | Display, "Check for a new picture:" (every 30 minutes, every hour, every 3 hours), usable while the switch is on |

`config.mjs` reads `SunLiveImage` as off only for `false`, and `SunCheckInterval` as 30, 60 or 180;
any other value acts as 30 ([settings.md](settings.md#display)). The wallpaper passes both to
`EarthView.sunLiveImage` and `sunCheckIntervalMin`; a bare `EarthView` has `sunLiveImage` false.

## Fetch policy

All times except the request time limit are on the view's scheduler clock (`RedrawScheduler.now()`,
[pacing.md](pacing.md#clock)), the real time in the wallpaper.

### Windows and offset

Time is divided into windows of the check interval I (30, 60 or 180 minutes), aligned to UTC multiples
of I. Each process draws one fraction f uniform in [0, 1) (`Math.random()`) when the image is first
wanted; the check offset is ⌊f · I⌋, so a changed interval keeps the offset's relative place, and the
installs are spread evenly over each window. With views of different intervals in one process the
shortest interval of the active views applies.

### When a check is due

For the image URL, while at least one active view wants it (a view joins while the Sun is shown with
the live image on and no local test picture is set, and is active while joined and not paused):

1. after `n > 0` consecutive failures: at the failure time plus min(60, 2^(n−1)) minutes;
2. otherwise, while nothing is held (no picture, no validators and no answer without a disc: at
   start-up, after a failure, after the last view left): at once, an unconditional GET;
3. otherwise: at the offset into the window after the last checked one (the window of the last
   successful check). A window the clock has moved back into counts as unchecked.

### A check

One **GET** with `XMLHttpRequest` (`responseType` `arraybuffer`), never a HEAD: with the validators
of the picture held, `If-None-Match` (its `ETag`) and `If-Modified-Since` (its `Last-Modified`), each
only when the server sent it.

- **304:** a successful check; nothing shown changes, no redraw.
- **200 with a body:** the bytes become a `data:image/jpeg;base64,…` URL, so the one GET is both the
  check and the download and nothing is written to disk. The view that owns the request reads the
  picture's disc ([The disc](#the-disc)). A plausible disc: the validators of this answer are kept and
  every joined view shows the picture. No plausible disc: a successful check that shows the procedural
  Sun; the validators are kept, so the next check is conditional, and nothing is retried before the
  next window.
- **Failure:** any other status, a refused or failed connection (status 0), the time limit, an empty
  body, a body shorter than its `Content-Length` or a picture that does not decode. The failure count
  rises by one and rule 1 schedules the retry: 1, 2, 4, 8, 16, 32, 60, 60 … minutes. The picture and its
  validators are released, so the procedural Sun is shown and the next successful GET is unconditional.

  A connection cut in the middle ends with status 0 as a rule, but at times Qt passes on what has arrived
  as a complete 200. The two lengths are therefore compared before the picture is decoded; an answer
  without `Content-Length` is not checked.

Nothing is logged for a failure, a time-out or a picture without a disc.

### Release and return

When the last joined view leaves (another body shown, the live image switched off, the view
destroyed), the picture and its validators are released: no picture data stays in memory. The
failure count, the retry time and the last check stay. Showing the Sun again costs one unconditional
GET at once (rule 2), or waits for the retry time while a backoff runs. A paused view stays joined and
keeps its picture.

### Requests in flight, pause and abort

- At most one request is in flight per agent; every dispatch carries a sequence id, and an answer, a
  readback or a time-out with a stale id is ignored.
- The time limit is 120 s of real time (`REQUEST_TIMEOUT_MS`, the live clouds' GET limit), from the
  dispatch to the end of the disc readback; the owning view runs the timer.
- While every view that wants the picture is paused, no request is sent and no timer runs. A request
  nobody active wants any more (pause, body change, setting off, destruction) is aborted
  (`XMLHttpRequest.abort()`); an aborted attempt is neither a check nor a failure, and its late answer
  is ignored. Qt keeps the aborted request's connection open, so the server does not see the abort at
  once.
- When the owner pauses or leaves while another active view wants the picture, a GET is aborted and
  sent again for that view at once; a readback in progress is handed to that view without a request.
- On resume, a check happens only when one is due.

### Sharing between views

One agent per QML engine (`sharedAgent`). All views of the engine share one check per window and one
picture: a view that joins while a picture is held shows it at once, with no request. Whether
plasmashell runs the wallpapers of all screens in one engine is to be confirmed on real hardware
([hardware-checklist.md](hardware-checklist.md#18-the-suns-live-image)).

### The lock screen and no network

The lock screen's greeter refuses non-local requests (kscreenlocker
`greeter/noaccessnetworkaccessmanagerfactory.cpp`), so there, as without a network, every GET ends
with status 0 and backs off silently, and the procedural Sun is shown. The lock screen is not
detected: its requests are refused inside the greeter and never leave the machine.

### No disk cache

Nothing is written to disk. A plasmashell restart, like a return to the Sun, starts with one
unconditional GET.

### Swap and redraw

The picture's bytes load into the `Image` not shown, outside the window, so its load draws no frame.
When it is `Image.Ready` the view asks the scheduler for one update (`boost(0)`); that update commits
it (`SunImageLayer.commit()`): the new picture enters the window and becomes the sampler, the old one
is released. A release for the procedural Sun is committed the same way. So the picture the shader
samples changes only with the scheduler's updates, nothing is drawn while the view is paused, and the
shader never samples a half-loaded picture. With the picture shown the Sun stands still: the
granulation's term is off and the scheduler redraws at its maximum interval, plus one update per new
picture ([pacing.md](pacing.md#the-sun)).

### Clock rules

- A window counts as checked only if it is the current one, so after the clock moves back into an
  earlier window that window counts as unchecked.
- A retry time more than 60 minutes ahead (after the clock moved back) is reset to now plus the
  current backoff.
- Every firing of the check timer re-evaluates against the scheduler's clock.

## The disc

Upstream's `loadSdo` (Earth Now `web/index.html`): on the picture's middle row (y = height / 2,
rounded down), `l` runs from the left while `l < width / 2` and the pixel's R + G < 60, `r` from the
right while `r > width / 2` and R + G < 60. The disc's centre is `((l + r) / 2 / width, 0.5)` and its
radius `(r − l) / 2 / width` in uv; it is **plausible** when `r − l > 0.4 · width`. Only a plausible
disc is shown; otherwise the procedural Sun is. On SDO's picture this gives l = 29, r = 994, centre
u 0.49951171875, radius 0.47119140625.

The readback: a hidden 1×1 `Canvas` (`renderTarget: Canvas.Image`, `renderStrategy:
Canvas.Immediate`) loads the `data:` URL (`loadImage`), and `createImageData(url)` gives the decoded
picture's size and pixels; the middle row is copied out and the picture unloaded again. Reading an
`Image` item with `drawImage` returns transparent pixels in Qt 6, so the URL form is used.

**The caption limit.** `sunimage.mjs` `maxV` is the v of the centre of the last texel row inside the
disc, `(⌊(0.5 + radius · width / height) · height − 0.5⌋ + 0.5) / height` (at most 1): 994.5 / 1024 on
SDO's picture. `shaders/sun.frag` clamps every sample's v to it (`imageMaxV`), so bilinear filtering
never reaches the rows below the disc, where the caption is burned in.

## The texture

SDO's picture has 1024 × 1024 pixels, below half of a 4K window's texture atlas on both sides, so Qt
Quick would put it into the atlas and allocate 67.1 MB for it ([renderer.md](renderer.md#textures)). Its
texture is therefore 2048 rows high (`sunimage.mjs` `textureHeight`; a picture with a side of at least
2048 pixels keeps its size), with the picture in the upper rows. `maxV` keeps every sample inside the
picture, and `SunImageLayer.pictureShare` gives the shader the picture's share of the height.

- **The live picture** (`tallPictureUrl`): Qt's JPEG reader cannot pad a picture, so the JPEG itself is
  completed. The frame header gets the greater height, a restart interval of exactly the picture's number
  of coded units goes before it, the coded picture stays as received, and after a restart marker follow
  units of empty blocks: 23220 more characters in the `data:` URL of a 203245-byte JPEG with halved
  chroma. The result is a valid JPEG, and Qt logs nothing. Rows 0 to 1022 decode to the same bytes; row
  1023 does too without vertical chroma subsampling, and otherwise only its chroma differs, far below the
  disc.
- **A local picture** (`sunImage`) of another format gets the empty rows from the `Image`'s
  `sourceClipRect`.

A JPEG that is progressive, has restart markers of its own or is not coded in one scan is loaded as it is;
it is drawn the same, but it enters the atlas.

## Requests and bytes per day

Per process and day, with one interval I, against SDO's 30-minute cadence (each check finds a new
picture) and a picture of 203245 bytes:

| Interval | Checks a day | Downloads a day | Bytes a day |
|---|---|---|---|
| 30 minutes (default) | 48 | 48 | 9755760 (9.8 MB) |
| 1 hour | 24 | 24 | 4877880 (4.9 MB) |
| 3 hours | 8 | 8 | 1625960 (1.6 MB) |

A check that finds the picture unchanged is a 304: about 0.7 KB of HTTP headers (284 bytes of request
headers as Qt sends them, 411 of response headers), plus a new TLS connection, since the server's
keep-alive (5 s) is far shorter than the interval; the TLS bytes are not measured here.

**Worst case.** Attempts follow each other at the backoff delays until one succeeds, and a success
marks its window as checked, so a window holds at most the attempts at the backoff offsets 0, 1, 3, 7,
15 (… 31, 63, 123) minutes that fit into it: **5** for 30 minutes, **6** for 1 hour, **8** for 3 hours.
A 24-hour span touches at most 24 h / I + 1 windows, so at most **245**, **150** and **72** GETs a day,
plus at most 5, 6 or 8 per return to the Sun. `tests/node/sunimage.test.mjs` simulates 24 hours per
interval against servers that always send a new picture, always answer 304, always fail, always send
an undecodable or a disc-less picture, and fail k times per window before succeeding, at several start
times and latencies, with and without a return to the Sun every 13 minutes, and checks every count
against that bound. Without returns the largest simulated totals were 240, 144 and 56 GETs; the most
bytes, 9.96 MB (30 minutes) and 5.89 MB (1 hour and 3 hours), come from a server whose every 200 is
undecodable. Qt's own repetitions are not counted: over HTTP/1.1 its network code can send a request
again when the server closes the connection early.

## Costs

**GUI thread per new picture**, measured on the development machine (AMD Ryzen 9 5900X, Mesa llvmpipe
under Xvfb, Qt 6.12.0), seven runs with a 1024×1024 JPEG of 203245 bytes: base64 and the `data:` URL
(271019 characters) 9 ms (7–18), completing it to 2048 rows (294239 characters) 13 ms (11–17), the
middle-row readback 2 ms (2–3). Decoding runs on Qt Quick's pixmap
reader thread, twice per new picture (the readback and the shown `Image`). At one picture per interval
this is accepted.

**Memory:** the texture is 1024×2048 RGBA8 without mipmaps, 8388608 bytes per screen,
only while the Sun is shown with a picture; at a commit the old and the new one exist together
(16777216 bytes) ([renderer.md](renderer.md#textures)). In main memory the decoded texture is 8 MiB in
Qt Quick's pixmap cache (shared between views), another 8 MiB while a new one loads and a transient
4 MiB for the readback; the `data:` URL is 271019 characters (542038 bytes as UTF-16) in the agent and
294239 characters (588478 bytes) in each `Image`'s source.

## Tests

- `tests/node/sunimage.test.mjs` (gate step (f)): the intervals, windows and offset, the due times,
  the conditional headers, the limb rule on SDO's measured row, `maxV`, base64 against Node's, the
  completed JPEG byte for byte, and the agent with fake views on a simulated clock, including the
  per-day bounds above.
- `tools/clouds-test.sh` (gate step (i)) runs `tests/clouds/tst_sunimage.qml` against the loopback
  server (`tests/clouds/server.mjs`, SDO's path under a per-case prefix) with SDO-like fixtures; see
  [development.md](development.md#live-sun-image-tests).
- `tests/render/tst_sun.qml` and `tests/pacing/tst_sun.qml` show local pictures through
  `EarthView.sunImage`, the same readback and commit without the agent.

No test and no gate step contacts `sdo.gsfc.nasa.gov`: a bare `EarthView` has the live image off,
every test that creates a `WallpaperView` pins `SunLiveImage: false` or points `sunImageUrl` at
127.0.0.1, and `tst_sunimage.qml` checks that every request of the agent went to 127.0.0.1.

Test-only `EarthView` inputs, left at their defaults by the wallpaper:

- `sunImageUrl` (default the SDO URL above); `WallpaperView.sunImageUrl` (default `""`) forwards a
  non-empty value;
- `sunImageCheckOffsetMs` (NaN = the process's random fraction): the check offset, for a URL whose
  state this view creates, taken modulo the interval;
- `sunImageRequestTimeoutMs` (NaN = 120 s);
- `sunImage` (default `""`): a local picture, read and shown without the agent; while it is set the
  live image is not requested.

The agent's per-URL state lives as long as the engine (a few strings and numbers while no picture is
held), so the tests give each case its own URL prefix.
