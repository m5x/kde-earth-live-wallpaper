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
  of the file whose picture the view shows or loads, or, while it has none, of the file asked for on its behalf; NaN before the
  first.

## Live map

- **Image:** the JPEG `https://clouds.matteason.co.uk/images/<resolution>/clouds.jpg`, project
  [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps). It is a three-component
  (colour) JPEG whose red, green and blue are equal in every pixel; this grey value is the cloud
  coverage. The maps change every three hours.
- **Which map:** `liveResolution()` of `clouds.mjs`.

  | Views | Map | Shown as |
  |---|---|---|
  | zoom above 1 (`CLOUD_FINE_ZOOM`): Side View, Close-up, Horizon and [the ISS views](#the-iss-views), with [the switch](#the-switch-of-the-finest-map) on (the default) | `8192x4096` | packed, 8192×1040 texels |
  | zoom up to 1: Whole Earth, Far Out, and the Earth & Moon view, whatever the stored fine-tuning says; with the switch off every view | `4096x2048`, or `8192x4096` when that file is held or another view needs it ([Sharing between views](#sharing-between-views)) | packed, 4096×528 texels, or the larger file's picture at half its size, 4096×520 |

  The zoom is that of the camera the view is at or flies to, and it is read together with the view and the switch, once per scheduler update. So a
  change of the view asks only for the map it ends on. Before the first update no map is wanted.
- **Size:** one saved pair of files has 1451108 (`4096x2048`) and 5002651 bytes (`8192x4096`). The sizes change with the clouds; the figures below use these.
- **Versions:** the server sends a strong quoted `ETag` that differs per resolution and
  `cache-control: public, max-age=7200, must-revalidate`, and it answered one conditional GET, sent by hand outside the gate,
  with `304`. Whether it does so in the running wallpaper is to be confirmed by hand on real hardware; with a server that answers
  `200` instead, [the transfer is cut short](#a-request).

**The picture.** The worker packs the map; the shader reads the packed picture like the whole
one ([renderer.md](renderer.md#filtering)). A file that the packer refuses is shown whole from the same bytes when it is a complete JPEG:
a readable header up to the scan with the tables the scan needs, a picture twice as wide as high and at most 8192 texels wide, the
end-of-image marker at the end of the file. Such a map is decoded at 4096×2048 texels when it is wider (`sourceSize`), in every view,
which takes less GPU memory than the packed `8192x4096` one. Everything else is **unusable**: a truncated file, another format or shape, or a file whose
base64 text is longer than the 16777215 characters that a worker's message can carry (12582894 bytes). The worker rejects it, because an `Image`
that cannot decode a `data:` URL logs the whole URL. A picture that passes and still ends in `Image.Error` is treated as unusable too.

**When a map is not packed,** the journal says why. Each transferred file that the packer refuses, or whose packed picture is too long for a
worker's message, gives one warning, also when several views share the download:

```
CloudLayer: the live cloud map <url> cannot be packed and is held whole: <reason>
CloudLayer: the live cloud map <url> cannot be packed and is not used: <reason>
```

The first form is a map shown whole, the second an unusable file. The address is the one requested, and the reason is a short English text, for example
`not a baseline JPEG of 8 bits in one scan`. Nothing is logged for a packed map, a `304`, an answer cut short because its version is known, or a
failed or aborted request. A server that sends such a map without an `ETag` transfers it again in every window, with one line each time. To find the lines:

```sh
journalctl --user -b -o cat | grep 'CloudLayer: the live cloud map'
```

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

For each live map URL that is to be requested for at least one active view ([Sharing between views](#sharing-between-views); a view
is active when it is in `live` mode and not paused; a view showing another body than the Earth counts as `off`,
[renderer.md](renderer.md#other-bodies)), the next request is due:

1. after `n > 0` consecutive failures: at the failure time plus min(60, 2^(n−1)) minutes;
2. otherwise, when no picture that can be shown for this URL is held and no check of it was completed in the current window: at once
   (start-up, a size wanted for the first time, a resume into an unchecked window);
3. otherwise: at the offset into the window after the last checked one.

A picture counts as held here also while the view goes on showing [a newer one of the smaller file](#sharing-between-views) in its place, so
that wait causes no request and moves none.

While its picture is held, a successful check of the `8192x4096` file counts as one of the `4096x2048` file too, also after a failure
of the latter, whose count stays.

A coarse timer that fires early only re-arms.

### A request

Every request is one **GET** in the worker, never a HEAD, with the header `If-None-Match` holding the last `ETag` seen, or
without it when there is none. What the answer means:

| Answer | Outcome | Checked | Shown |
|---|---|---|---|
| `304`, or `200` with the `ETag` of the version held | unchanged | yes, a success | nothing changes, no update, except in a view that [waits for this file](#sharing-between-views): it shows the version held |
| `200` without an `ETag` whose picture equals the one held | unchanged | yes, a success | the same |
| `200` with a new version that can be shown | a new picture | yes, a success | by every view that is served from the URL, one update each |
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

The hub holds one picture per URL as the text of a `data:` URL, in main memory only. A live view that can be served from the URL shows it at once and without a
request when the URL's last check lies in the current window or the one before: after Off, Built-in or another body, after another
size, or when a second view is created. The bundled map does not come between. An older picture is shown only once a check has
confirmed or replaced it. The exception is a view that shows a picture of the `4096x2048` file and comes to want the `8192x4096` one: it may keep
[the newer smaller picture](#sharing-between-views) for a while.

At any evaluation the hub drops a picture that no live view is served from or would be (a paused view counts here) and whose last check lies before the previous
window, with its `ETag`. A larger picture in whose place a view keeps a newer smaller one stays held with it, also when the view has turned to the
smaller file again, until a picture of that file with a recent check serves the view. When the last cloud layer that ever showed live clouds is destroyed, all pictures go, and the windows of their
URLs count as unchecked, so that a view created later asks again, like a restart.

A packed `8192x4096` map takes about 5.7 million characters. Main memory and times are measured in [renderer.md](renderer.md#textures).

### Requests in flight

- At most one request is in flight per hub; a second due URL waits until the picture of the first has been handed over.
- One view, the owner, runs it in a `WorkerScript` of its own, which ends with the request. The limit timer runs in an active view: when
  that one pauses or leaves, another takes it over with the full limit.
- **A transfer runs to its end while any view of the engine is active,** whatever map that view wants by then. A view left during the
  download therefore finds its picture on the way back. The exception is a `4096x2048` file in whose place the larger one is to be
  requested ([Sharing between views](#sharing-between-views)).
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
- **Decoding:** the views' `Image`s have the same source, so Qt Quick's pixmap cache decodes the picture once per process and size.
- **One file for all screens:** while at least one active view wants the `8192x4096` file, it is the only one requested. A view up to
  zoom 1, on another screen for example, makes no request; it shows the same picture decoded at half its width and height
  ([renderer.md](renderer.md#textures)). A map that cannot be packed is decoded at 4096×2048 texels for both, so both share one
  decoded picture.
- **A newer smaller picture stays in a view that comes to want the larger file,** by a change of the view or of
  [the switch](#the-switch-of-the-finest-map), while the last successful check of the larger file lies in an earlier window than the one in which the
  picture shown arrived. Otherwise the clouds would jump back to an older state, because the two files are checked at different times within a
  window. The wait ends with the next successful check of the larger file, at its own due time: its new version is shown, or the held one when the
  answer is that it is unchanged. A failure or an unusable version leaves the smaller picture on screen, and the rules for them go on as always.
  The cost is less detail in the close view, for up to most of a window. A success of the larger file in the current window always ends the wait, also when
  the clock was moved back to before the smaller picture arrived.
- **No wait** when the larger file's last successful check lies in the window in which the smaller picture shown arrived, or in a later one, or when the
  view shows no live picture: the larger picture held is shown at once.
- **A view above zoom 1 takes no new picture of the smaller file.** It starts with none, and one that waits keeps the picture it came with, also when
  another view loads a newer one of the smaller file.
- **The larger picture held** also serves a view up to zoom 1 when no view needs the larger file: back from Close-up to Whole Earth
  the same picture is shown at half its size, with no request. The smaller file is due again at its offset in the window after the
  later one of the two files' checks.
- **Which of two pictures** a view up to zoom 1 shows: with none shown, the one that arrived in the later window, its own file's when
  both arrived in the same one. A view that shows a live picture changes only to one that arrived in a later window, so a close view
  entered on another screen costs it no redraw.
- **A smaller file on its way** when the larger one becomes wanted and due, because the second screen started a moment later, is
  aborted: neither a check nor a failure. If it had arrived, its picture is finished and held. The larger file is requested
  after the worker's answer. At most one transfer gives way to each request of the larger file.
- **When the larger file fails** or brings an unusable version, the views up to zoom 1 request their own file, with its own due times
  and backoff, and no transfer gives way. A success of the larger file brings the sharing back.
- **Paused views do not decide the file.** While the close view is paused, a Whole Earth on another screen requests the smaller one. After
  the resume both files may be loaded in one window.
- The lock screen runs its own process (kscreenlocker_greet), with its own hub. Its greeter
  installs a network access manager that refuses non-local requests (kscreenlocker
  `greeter/noaccessnetworkaccessmanagerfactory.cpp`), so live clouds fail there and its views show
  the bundled map; to be confirmed on real hardware.

### The switch of the finest map

`EarthView.fineClouds`, set by the wallpaper from the configuration entry `FineClouds` (default `true`; only `false` is off), is an input of
`liveResolution()`: `false` gives `4096x2048` at every zoom. For the hub a close view with the switch off is a view that wants the smaller
map, so every rule above for a view up to zoom 1 holds for it. A change asks for one scheduler update, which reads it; while the view is paused
nothing is requested or drawn until the resume. The clouds shown stay until the picture of the other size is ready.

- **Switched off** with the `8192x4096` picture shown: the same picture is shown at half its size, with no request in that window. The next
  window's check asks for the `4096x2048` file only. A transfer of the larger file on its way runs to its end and serves the view at half its size.
- **Switched on** in a close view: the larger file is requested by [the ordinary rules](#when-a-map-is-checked), at once when no picture of it is held.
  One held from a check in the current window or the one before is shown at once, and the file is asked for with its next check. When the smaller picture shown is
  [the newer one](#sharing-between-views), it stays until that check.
- **With several screens** each view has its own switch. A view with the switch off never causes the larger download; while another
  view needs the larger file, it shows that file's picture at half its size.

### Swap and redraw

A new map, live or bundled, loads into an `Image` outside the window. When it is `Image.Ready` the layer asks for one scheduler
update (`boost(0)`, which does nothing while the view is paused). The update commits it (`CloudLayer.commit()`): the image becomes the
front one and enters the window, and the former map's source is cleared. An `Image` in the window would ask for a frame of its own when its picture
arrives. A new map thus costs one update and one frame ([pacing.md](pacing.md#boost)).

The shader always samples a ready image, and the Earth is shown only once a cloud map is committed, by the same update, at
start-up and again after each return from another body, whose switch cleared the cloud map
([renderer.md](renderer.md#other-bodies), "The switch"); so, in the modes `live` and `bundled`, no
frame draws the Earth without clouds. The exception is a change from `off` to another mode while
the Earth is shown: the globe stays shown, and its
clouds appear once their map is loaded. The picture shown wanted at its other size, full or half, is loaded and committed like a
new map, with one update; so is the larger picture held, shown at the end of [a wait](#sharing-between-views). Otherwise an unchanged version, a failure, a timer firing or a
change of the size without a new map causes no redraw.

**Two steps.** The picture's text is copied on the GUI thread twice: when the worker's message arrives and when it becomes an `Image`'s source. The
worker therefore announces a picture and hands it over only when asked, and the layer asks and assigns in two separate steps. While updates
come at 100 ms or faster (a flight, a boost, an orbit) each step runs right after the window's next frame, otherwise in the next turn of
the event loop; a pause lets a waiting step run. No timer is involved.

### The ISS views

The two [ISS views](camera.md#the-iss-views) follow the ordinary rule: their cameras' zoom is about 3.05 (ISS Chase) and 2.59 (Above
the ISS), so they show the `8192x4096` map, or the `4096x2048` one with [the switch](#the-switch-of-the-finest-map) off. With Built-in clouds, without a network and until the first live map they
show the bundled one.

- **Entering, leaving and changing between them** releases no map and drops no transfer or load, so the Earth always has its clouds.
  From Close-up, Horizon or Side View the same picture stays, with no request. From Whole Earth the map shown stays until the
  `8192x4096` one replaces it: a new one, or one held that [is not older](#sharing-between-views).
- **The station's model** does not wait for the clouds ([renderer.md](renderer.md#the-space-stations-model)); together they stay within the
  memory budget ([renderer.md](renderer.md#textures)).
- **Back from another body into an ISS view** that still waits for the station's orbit, the map of a close view is wanted at once.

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
  request (an aborted attempt is not counted as a check). A `4096x2048` transfer that gives way to the larger file adds one request, at most
  one per request of that file.
- **Qt's own repetitions** are not counted: over HTTP/1.1 its network code can send a request again when the server closes the connection
  early. Observed with the loopback server that cuts a transfer.

| URL | Bytes, bound for one day | A new map every window, 8 a day | Unusable files, bound for one day |
|---|---|---|---|
| `4096x2048` | 104479776 (104.5 MB) | 11608864 (11.6 MB) | 13059972 (13.1 MB) |
| `8192x4096` | 360190872 (360.2 MB) | 40021208 (40.0 MB) | 45023859 (45.0 MB) |

In 30 days, a new map every window is 348265920 bytes (0.35 GB) of `4096x2048` maps or 1200636240 bytes (1.20 GB) of `8192x4096` ones. With
[the switch](#the-switch-of-the-finest-map) off on every screen only the first row applies, in every view.
A near and a far view in one process download the `8192x4096` file alone, 40021208 bytes (40.0 MB) a day. One view that changes between
near and far every few minutes downloads 41.5 to 53.1 MB a day in the simulation, because in some windows the smaller file comes
due first; the most when that file is checked early in the window and the larger one late. Nine windows are touched when a start-up
request falls into the first one. A request carries well under a kilobyte.

`tests/node/clouds.test.mjs` simulates 24 hours against adversarial servers: always failing, every transfer cut off, failing or cutting off k times and then
succeeding in every window for k = 1 … 8, a new map every window and every time, always the same unusable map and a new one every time; each once
honouring the condition and once ignoring it, at several start times and latencies, for single views, two views of different sizes, two close views of which one changes
its switch every five minutes, and views that change their size and mode every few minutes or every minute. Each runs with three pairs of check offsets: both files at
the same time, the smaller one early in the window and the larger one late (10 and 170 minutes), and the reverse. It checks the counts per URL against this bound, which it derives from the policy
constants, at most one abort per request of the larger file, and no request of the smaller one beside a view that stays near while the server
works. The largest simulated totals for one URL were 69 requests and 69 transfers; for a process with two views 387265051 bytes.

## Tests

- `tests/node/clouds.test.mjs` (gate step (f)) tests the policy and the hub with fake views on a
  simulated clock; `tests/node/cloud-worker.test.mjs` the worker with a fake `XMLHttpRequest` and generated maps.
- `tools/clouds-test.sh` (gate step (i)) runs `tests/clouds/tst_liveclouds.qml` against a loopback
  HTTP server (`tests/clouds/server.mjs`, bound to 127.0.0.1); see
  [development.md](development.md#live-cloud-tests). Among its cases are the ways into a view that wants the larger file while a newer smaller picture is
  shown, with every answer that can end the wait. No test contacts the real server.
- `tests/clouds/tst_cloudswallpaper.qml`, in the same run, checks the `FineClouds` entry of the assembled wallpaper: off, only `4096x2048` is
  requested, in every view; on without the entry; changed while a close view is shown and while it is paused.
- `tests/pacing/tst_iss.qml` (gate step (h)) checks the ISS views against the same server: one request, for `8192x4096`, from a start in
  such a view; from Close-up the same picture in every update, also between the two views and back, with no request; from Whole Earth its map
  until the larger one is shown; a map on its way when the view is entered is shown there; nothing while paused; and never a moment without
  clouds.
- `tests/render/tst_clouds.qml` (gate step (e)) compares the packed map at half its size with the whole one at half its size.

Test-only `EarthView` inputs, left at their defaults by the wallpaper:

- `liveCloudsBaseUrl` (default `https://clouds.matteason.co.uk/images/`): the live maps are
  `<base><resolution>/clouds.jpg`;
- `liveCloudCheckOffsetMs` (NaN = random): the check offset, for a URL whose state this view creates;
- `liveCloudRequestTimeoutMs` (NaN = 120 s): the time limit of a request;
- `bundledCloudMap` (default `contents/textures/clouds.jpg`).

The hub's state of a URL lives as long as the engine, without its picture a few strings and numbers, so the
tests give each case its own URL prefix.
