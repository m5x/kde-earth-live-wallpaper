# Clouds

Earth Live draws a cloud layer over the globe in the same single pass as the rest of the picture
([renderer.md](renderer.md#clouds)). This document covers where the cloud map comes from: the cloud
modes, and the policy by which the live cloud map is fetched. The policy is part of the product: the
live maps come from a privately run server, and every install must stay polite to it. The package's
second network host, NASA's server of the Sun's live image, has its own policy in
[sun-image.md](sun-image.md).

Five files implement it:

- `package/contents/ui/clouds.mjs`: the cloud modes, the rule for which live map a view shows, and the fetch policy
  as pure functions, and the hub, a state machine that decides every request for all views of one QML
  engine (`sharedHub`) and holds their pictures. It reads no clock and does no I/O.
- `package/contents/ui/cloud-worker.mjs`: a request with all that follows from the file, off the GUI thread.
- `package/contents/ui/cloudpack.mjs`: the packer the worker uses ([renderer.md](renderer.md#textures), "Packed cloud maps").
- `package/contents/ui/CloudLayer.qml`: one per view. It holds the view's cloud map in two hidden
  `Image`s, reports to the hub what the view wants, and runs the worker for the requests the hub decides on.
- `package/contents/ui/EarthView.qml`: the public properties below; its updates commit the layer's maps, and the shader
  samples the layer's front image.

## Cloud modes

`EarthView.cloudMode`, set by the wallpaper from the configuration entry `Clouds` (group `General`
of `contents/config/main.xml`, default `live`):

| Mode | Cloud map | Requests |
|---|---|---|
| `live` (default) | The live cloud map. Until one is held, the bundled map stands in; once a live map is shown it stays through later failures. | Per the [fetch policy](#live-cloud-fetch-policy) |
| `bundled` | `contents/textures/clouds.jpg`, standing still over the map (it does not drift). | None |
| `off` | None: both cloud `Image`s are empty, the shader takes no cloud sample; its cloud sampler holds Qt's 128×128 dummy texture, 65536 bytes ([renderer.md](renderer.md#textures)). | None |

Any other value acts as `live`. Live clouds contain modified EUMETSAT data; wherever live clouds are
offered in the user interface, the notice "Contains modified EUMETSAT data" is shown
([`CREDITS.md`](../CREDITS.md)).

A change of the mode takes effect on the requests at once, and on the picture with a scheduler update, which it asks for. So
the clouds shown before stay until that update: with `off` it releases them, with another mode it is the update that shows the
new mode's map. Going back to the former mode before it cancels the change; no map is loaded again. While the view is paused, the
update is the one of the resume ([Swap and redraw](#swap-and-redraw)).

Read-only state for the user interface:

- `liveCloudsShown`: true while the clouds on screen are a live map (false while the bundled map stands in). It changes with the
  picture, not with the mode;
- `liveCloudsLastCheckMs`: the scheduler time (ms since the Unix epoch) of the last successful check
  of the view's live map, NaN before the first.

## Live map

- **Image:** the JPEG `https://clouds.matteason.co.uk/images/<resolution>/clouds.jpg`, project
  [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps). It is a three-component
  (colour) JPEG whose red, green and blue are equal in every pixel; this grey value is the cloud
  coverage. The maps change every three hours.
- **Which map:** `liveResolution()` of `clouds.mjs`.

  | Views | Map | Shown as |
  |---|---|---|
  | zoom above 1 (`CLOUD_FINE_ZOOM`): Side View, Close-up, Horizon | `8192x4096` | packed, 8192×1040 texels |
  | zoom up to 1: Whole Earth, Far Out, and the Earth & Moon view, whatever the stored fine-tuning says | `4096x2048` | packed, 4096×528 texels |
  | [the ISS views](#the-iss-views) | `2048x1024` | whole |

  The zoom is that of the camera the view is at or flies to, and it is read together with the view, once per scheduler update. So a
  change of the view asks only for the map it ends on. Before the first update no map is wanted.
- **Size:** one saved set of the three files has 413826, 1451108 and 5002651 bytes (`2048x1024`, `4096x2048`,
  `8192x4096`). The sizes change with the clouds; the figures below use these.
- **Versions:** the server sends a strong quoted `ETag` that differs per resolution and
  `cache-control: public, max-age=7200, must-revalidate`, and it answered one conditional GET, sent by hand outside the gate,
  with `304`. Whether it does so in the running wallpaper is to be confirmed by hand on real hardware; with a server that answers
  `200` instead, [the transfer is cut short](#a-request).

**The picture.** The worker packs the `4096x2048` and the `8192x4096` map; the shader reads the packed picture like the whole
one ([renderer.md](renderer.md#filtering)). A file that the packer refuses is shown whole from the same bytes when it is a complete JPEG:
a readable header up to the scan with the tables the scan needs, a picture twice as wide as high and at most 8192 texels wide, the
end-of-image marker at the end of the file. Such a map is decoded at 4096×2048 texels when it is wider (`sourceSize`), which takes less
GPU memory than the packed `8192x4096` one. Everything else is **unusable**: a truncated file, another format or shape, or a file whose
base64 text is longer than the 16777215 characters that a worker's message can carry (12582894 bytes). The worker rejects it, because an `Image`
that cannot decode a `data:` URL logs the whole URL. A picture that passes and still ends in `Image.Error` is treated as unusable too.

## Live-cloud fetch policy

All times except the request time limits are on the view's scheduler clock
(`RedrawScheduler.now()`, [pacing.md](pacing.md#clock)), the real time in the wallpaper.

### Windows and offset

Time is divided into 3-hour windows aligned to UTC (00:00, 03:00, … 21:00). Each live map URL gets a
check offset, drawn once per process when the URL is first wanted, uniform in [0, 3 h)
(`Math.random()`). A map's scheduled check is at its offset into a window.

Why the whole window: the live maps are published by an externally triggered job, so the minute a new
map appears within its 3-hour slot is not known in advance, and no narrow band can be aligned to it.
A uniform offset over the whole window spreads the installs evenly, so the server sees a flat
aggregate rate instead of a spike at every window boundary; a fixed offset per process keeps each
process's scheduled checks exactly 3 hours apart. The cost: a new map is noticed at most one window
after it appears.

### When a map is checked

For each live map URL that at least one active view wants (a view is active when it is in `live`
mode and not paused; a view showing another body than the Earth counts as `off`,
[renderer.md](renderer.md#other-bodies)), the next request is due:

1. after `n > 0` consecutive failures: at the failure time plus min(60, 2^(n−1)) minutes;
2. otherwise, when no picture of this URL is held and no check of it was completed in the current window: at once
   (start-up, a size wanted for the first time, a resume into an unchecked window);
3. otherwise: at the offset into the window after the last checked one.

A coarse timer that fires early only re-arms.

### A request

Every request is one **GET** in the worker, never a HEAD, with the header `If-None-Match` holding the last `ETag` seen, or
without it when there is none. What the answer means:

| Answer | Outcome | Checked | Shown |
|---|---|---|---|
| `304`, or `200` with the `ETag` of the version held | unchanged | yes, a success | nothing changes, no update |
| `200` without an `ETag` whose picture equals the one held | unchanged | yes, a success | the same |
| `200` with a new version that can be shown | a new picture | yes, a success | by every view that wants the URL, one update each |
| `200` with a new version that is unusable; its `ETag` is remembered | unusable | yes, without a success time | what was shown stays |
| `304`, or `200` with the `ETag` of a version known to be unusable | still unusable | yes, without a success time | the same |
| Any other status, a refused connection, one cut in the middle (status 0, or a body shorter than its `Content-Length`), no end within 120 s (`GET_TIMEOUT_MS`), `304` to a request without a condition | failure | no; rule 1 schedules the retry after 1, 2, 4, 8, 16, 32, 60, 60 … minutes | what was shown stays, the bundled map when there was no live one |

A checked window resets the failure count. `liveCloudsLastCheckMs` is the time of the last success.

- **A server that ignores the condition** sends the whole map again. When its `ETag` is that of the version held or of the last
  one seen, the worker ends the transfer with the first bytes of the body.
- **An unusable version is transferred once.** Later requests name it, so a `304` or the cut follows. A server with a new
  unusable version each time costs one transfer per window.
- **Aborting in Qt:** the worker calls `abort()` in the callback for `LOADING`, not in the one for `HEADERS_RECEIVED`: Qt's
  `QQmlXMLHttpRequest::readyRead()` (qtdeclarative `src/qml/qml/qqmlxmlhttprequest.cpp`) goes on reading from the connection after
  that one, and `abort()` has deleted it.

### The picture held

The hub holds one picture per URL as the text of a `data:` URL, in main memory only. A live view that wants the URL shows it at once and without a
request when the URL's last check lies in the current window or the one before: after Off, Built-in or another body, after another
size, or when a second view is created. The bundled map does not come between. An older picture is shown only once a check has
confirmed or replaced it.

At any evaluation the hub drops a picture that no live view wants (a paused view still wants its own) and whose last check lies before the previous
window, with its `ETag`. When the last cloud layer that ever showed live clouds is destroyed, all pictures go, and the windows of their
URLs count as unchecked, so that a view created later asks again, like a restart.

A packed `8192x4096` map takes about 5.7 million characters. Main memory and times are measured in [renderer.md](renderer.md#textures).

### Requests in flight

- At most one request is in flight per hub; a second due URL waits until the picture of the first has been handed over.
- One view, the owner, runs it in a `WorkerScript` of its own, which ends with the request. The limit timer runs in an active view: when
  that one pauses or leaves, another takes it over with the full limit.
- **A transfer runs to its end while any view of the engine is active,** whatever map that view wants by then. A view left during the
  download therefore finds its picture on the way back.
- When the last active view pauses, leaves live mode or shows another body, the transfer is aborted. That is neither a check
  nor a failure. The worker answers every abort; if the file had arrived by then, its picture is finished and held, and a paused
  view shows it with the resume. Until the answer nothing else is asked for.
- Destroying the owner ends its request; another view that still wants the map asks again.
- Every request carries a sequence id; a report with a stale id is ignored.

### Pause and resume

- While a view is paused (the scheduler's `paused`, [pacing.md](pacing.md#pause)), not in `live`
  mode or showing another body than the Earth, it causes no request and runs no cloud timer. Back on the Earth, the globe
  waits for the cloud map of the mode ([Swap and redraw](#swap-and-redraw)).
- Nothing about the clouds changes on screen while a view is paused: a live map whose file had arrived, a bundled map that was still
  loading and a change of the mode are prepared outside the window, draw no frame, and show with the one update of the resume.
- On resume, a request follows only if one is due by the rules above.

### Sharing between views

- **Requests and pictures:** one hub per QML engine (`sharedHub`; an ES module is evaluated once per
  engine). All views of the engine share one check per URL and window, one download, one packing and one picture held. The
  tests with several views in the gate run in one engine; whether plasmashell runs the wallpapers of all screens in one engine is to be
  confirmed on real hardware. Separate engines would each make their own requests.
- **Decoding:** the views' `Image`s have the same source, so Qt Quick's pixmap cache decodes the picture once per process.
- **Two sizes** in one engine, for example Whole Earth on one screen and Close-up on the other, are two URLs with a request and a
  download each.
- The lock screen runs its own process (kscreenlocker_greet), with its own hub. Its greeter
  installs a network access manager that refuses non-local requests (kscreenlocker
  `greeter/noaccessnetworkaccessmanagerfactory.cpp`), so live clouds fail there and its views show
  the bundled map; to be confirmed on real hardware.

### Swap and redraw

A new map, live or bundled, loads into an `Image` outside the window. When it is `Image.Ready` the layer asks for one scheduler
update (`boost(0)`, which does nothing while the view is paused). The update commits it (`CloudLayer.commit()`): the image becomes the
front one and enters the window, and the former map's source is cleared. An `Image` in the window would ask for a frame of its own when its picture
arrives. A new map thus costs one update and one frame ([pacing.md](pacing.md#boost)).

The shader always samples a ready image, and the Earth is shown only once a cloud map is committed, by the same update, at
start-up and again after each return from another body, whose switch cleared the cloud map
([renderer.md](renderer.md#other-bodies), "The switch"); so, in the modes `live` and `bundled`, no
frame draws the Earth without clouds. The exceptions are a change from `off` to another mode while
the Earth is shown and [entering an ISS view](#the-iss-views) from a close view: the globe stays shown, and its
clouds appear once their map is loaded. An unchanged version, a failure, a timer firing or a
change of the size without a new map causes no redraw.

**Two steps.** The picture's text is copied on the GUI thread twice: when the worker's message arrives and when it becomes an `Image`'s source. The
worker therefore announces a picture and hands it over only when asked, and the layer asks and assigns in two separate steps. While updates
come at 100 ms or faster (a flight, a boost, an orbit) each step runs right after the window's next frame, otherwise in the next turn of
the event loop; a pause lets a waiting step run. No timer is involved.

### The ISS views

The two [ISS views](camera.md#the-iss-views) are close views (zoom about 3.05 and 2.59) that show the
`2048x1024` map whole, because the station's model takes GPU memory that a large map would need
([renderer.md](renderer.md#textures)). Large are the packed `8192x4096` map and any map of that URL or of `4096x2048` that is
shown whole (`isLargeMap()`).

- **Entering with a large map** shown or loading (`largeMapHeld`), the update that shows the view releases
  it (`releaseLargeMap()`): a load is dropped, a map shown is cleared at once and the bundled map takes its place, or the
  `2048x1024` picture when it is held. The globe stays, but
  has no clouds until that map is loaded, 33 ms on the 16-CPU development host under load
  (`tests/pacing/tst_iss.qml`, the shipped map). The station's model is created by the next update.
- **The live `2048x1024` map** follows by the rules above: a request at once when no picture of it is held and this window had none.
- **Entering with the packed `4096x2048` map,** which takes as much memory as the `2048x1024` one, or with the bundled map: it
  stays until the `2048x1024` map replaces it, without a moment without clouds.
- **Back in another view** its map is the picture held, without a request.
- **Back from another body into an ISS view** that still waits for the station's orbit, only the `2048x1024` map is wanted
  meanwhile.

### Clock rules

- A window counts as checked only if it is the current one ("current" compares by equality), so
  after the clock moves back into a different window, that window counts as unchecked.
- A retry time more than 60 minutes ahead (after the clock moved back) is reset to now plus the
  current backoff.
- Every firing of the check timer re-evaluates against the scheduler's clock, so a check is never
  early or repeated. Qt's timers run on a monotonic clock that may stand still during a system
  suspend, so after a suspend a check can come up to one timer interval (at most one window) late;
  timer behaviour across a real suspend is to be confirmed on real hardware.

### No disk cache

Nothing is written to disk. A plasmashell restart starts with the bundled map and an immediate request without a condition.

## Requests and bytes per day

Per process, per live map URL, over any 24 hours:

- **Chains:** consecutive attempts follow each
  other at the backoff delays until one completes a check, so a chain puts at most those at the
  backoff offsets 0, 1, 3, 7, 15, 31, 63 and 123 minutes into any one window (the next, 183, lies
  beyond it): **8**. A completed check ends the requests of its window, so a window holds one chain.
- **Windows:** a 24-hour interval touches at most ⌈24 / 3⌉ + 1 = **9** windows.
- **Requests:** at most 8 × 9 = **72**, each with at most one transfer of the map. A server that answers every request with a map, usable or
  not, gets at most 9, and unusable files are transferred at most 9 times.
- **Changes of the mode and of the view** add nothing to these bounds, because the pictures are held.
- **Aborts:** each pause, change of the mode or change of the body that interrupts a transfer while no other view is active adds one repeated
  request (an aborted attempt is not counted as a check).
- **Qt's own repetitions** are not counted: over HTTP/1.1 its network code can send a request again when the server closes the connection
  early. Observed with the loopback server that cuts a transfer.

| URL | Bytes, bound for one day | A new map every window, 8 a day | Unusable files, bound for one day |
|---|---|---|---|
| `2048x1024` | 29795472 (29.8 MB) | 3310608 (3.3 MB) | 3724434 (3.7 MB) |
| `4096x2048` | 104479776 (104.5 MB) | 11608864 (11.6 MB) | 13059972 (13.1 MB) |
| `8192x4096` | 360190872 (360.2 MB) | 40021208 (40.0 MB) | 45023859 (45.0 MB) |

Views of `4096x2048` and `8192x4096` in one process download 51630072 bytes (51.6 MB) a day. Nine windows are touched when a start-up
request falls into the first one. A request carries well under a kilobyte.

`tests/node/clouds.test.mjs` simulates 24 hours against adversarial servers: always failing, every transfer cut off, failing or cutting off k times and then
succeeding in every window for k = 1 … 8, a new map every window and every time, always the same unusable map and a new one every time; each once
honouring the condition and once ignoring it, at several start times and latencies, for single views, two views of different sizes, and views that change
their size and mode every few minutes. It checks the counts per URL against this bound, which it derives from the policy constants. The largest
simulated totals for one URL were 57 requests and 57 transfers; for a process with two views 384584760 bytes.

## Tests

- `tests/node/clouds.test.mjs` (gate step (f)) tests the policy and the hub with fake views on a
  simulated clock; `tests/node/cloud-worker.test.mjs` the worker with a fake `XMLHttpRequest` and generated maps.
- `tools/clouds-test.sh` (gate step (i)) runs `tests/clouds/tst_liveclouds.qml` against a loopback
  HTTP server (`tests/clouds/server.mjs`, bound to 127.0.0.1); see
  [development.md](development.md#live-cloud-tests). No test contacts the real server.
- `tests/pacing/tst_iss.qml` (gate step (h)) checks the ISS views against the same server: only
  `2048x1024` is requested from a start in such a view; an `8192x4096` map shown or loading is gone after the
  entering update, the bundled and then the live `2048x1024` map follow after one request; a packed `4096x2048` map stays until then; back in
  Close-up the `8192x4096` picture is shown without a request.

Test-only `EarthView` inputs, left at their defaults by the wallpaper:

- `liveCloudsBaseUrl` (default `https://clouds.matteason.co.uk/images/`): the live maps are
  `<base><resolution>/clouds.jpg`;
- `liveCloudCheckOffsetMs` (NaN = random): the check offset, for a URL whose state this view creates;
- `liveCloudRequestTimeoutMs` (NaN = 120 s): the time limit of a request;
- `bundledCloudMap` (default `contents/textures/clouds.jpg`).

The hub's state of a URL lives as long as the engine, without its picture a few strings and numbers, so the
tests give each case its own URL prefix.
