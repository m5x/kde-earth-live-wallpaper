# Clouds

Earth Live draws a cloud layer over the globe in the same single pass as the rest of the picture
([renderer.md](renderer.md#clouds)). This document covers where the cloud map comes from: the cloud
modes, and the policy by which the live cloud map is fetched. The policy is part of the product: the
live maps come from a privately run server, and every install must stay polite to it. The package's
second network host, NASA's server of the Sun's live image, has its own policy in
[sun-image.md](sun-image.md).

Three files implement it:

- `package/contents/ui/clouds.mjs`: the cloud modes, the live map URLs and the fetch policy as pure
  functions, and the hub, a state machine that decides every request for all views of one QML
  engine (`sharedHub`). It reads no clock and does no I/O.
- `package/contents/ui/CloudLayer.qml`: one per view. It holds the view's cloud map in two hidden
  `Image`s, reports to the hub what the view wants, and performs the requests the hub decides on.
- `package/contents/ui/EarthView.qml`: the public properties below; the shader samples the cloud
  layer's front image.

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

Read-only state for the user interface:

- `liveCloudsShown`: true while the view is in `live` mode and shows a live map (false while the
  bundled map stands in);
- `liveCloudsLastCheckMs`: the scheduler time (ms since the Unix epoch) of the last successful check
  of the view's live map, NaN before the first.

## Live map

- **Image:** the JPEG `https://clouds.matteason.co.uk/images/<resolution>/clouds.jpg`, project
  [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps). It is a three-component
  (colour) JPEG whose red, green and blue are equal in every pixel; this grey value is the cloud
  coverage. The maps change every three hours.
- **Resolution:** `2048x1024`, and `4096x2048` for close views, those with `zoom` above 1.5
  (upstream's `cfg.zoom > 1.5`): of the built-in views, Close-up and Horizon. The Earth & Moon view
  uses the zoom of its own camera (about 0.3), so it shows the `2048x1024` map whatever the stored
  fine-tuning says. [The ISS views](#the-iss-views) show the `2048x1024` map too, although their cameras are
  close.
- **Size:** one HEAD request per resolution, made by hand outside the gate, returned
  `content-type: image/jpeg`, a strong quoted `ETag` that differs per resolution,
  `cache-control: public, max-age=7200, must-revalidate`, and `content-length` 408948 for
  `2048x1024` and 1431405 for `4096x2048`. The sizes change with the clouds; the figures below use
  these.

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
mode and not paused; a view showing another body than the Earth runs its cloud layer in `off`,
[renderer.md](renderer.md#other-bodies)), the next request is due:

1. after `n > 0` consecutive failures: a check at the failure time plus min(60, 2^(n−1)) minutes;
2. otherwise, when no check of this URL has happened in the current window and no view shows a live
   version of it: a check at once (start-up, a newly wanted resolution, a resume into an unchecked
   window);
3. otherwise, when the current window had its check, an active view that wants the URL holds no live
   map at all (it shows the bundled map) and no view shows a live version of it: a
   [reload](#a-reload) at once (Clouds switched back to Live from Off or Built-in, a resume of a
   view that shows the bundled map);
4. otherwise: a check at the offset into the window after the last checked one.

A coarse timer that fires early only re-arms. Switching Clouds from Live to Off or Built-in and back
shows the live map again at the cost of one GET (rule 3). Switched back to Live from Built-in before
the bundled map has replaced the live one, the view cancels the bundled map's load and keeps its
live map, with no request. Switching to another resolution and back
within a window that already had its check keeps the view's current live map until the next
scheduled check, with no request (rule 4: the view holds a live map, of the other resolution).

### A check

1. **HEAD** request for the image URL, with `XMLHttpRequest`, reading the `ETag` header.
2. A 2xx answer with an `ETag`: if every active view that wants the URL already shows that version,
   the check succeeded without a download. Otherwise the version is loaded (**GET**): every such view
   loads the version URL `<image URL>#v=<ETag, URI-encoded>` into its back image.
3. **Success** (HEAD only, or the new map shown): the failure count is reset and the check's window
   is recorded as checked; `liveCloudsLastCheckMs` is the time of the check.
4. **Failure**: a 2xx answer without an `ETag`, any other HTTP status, a network error (status 0,
   offline), a request that exceeds its time limit, or a GET whose image ends in `Image.Error` (HTTP
   error or undecodable image). The failure count rises by one and rule 1 schedules the retry: 1, 2,
   4, 8, 16, 32, 60, 60 … minutes. While no live map is held, the bundled map is shown; a live map
   already shown stays.

The version URL is the image cache key. HTTP never sends the fragment, so the server sees the plain
image path; Qt Quick's pixmap cache, keyed by the full URL, starts a new load only for a new ETag and
shares one load among all `Image`s that show the same version.

A map published between the HEAD and the GET arrives with the GET under the old ETag's version URL;
the next window's HEAD then reports the new ETag and costs one more GET.

### A reload

A view that returns to live mode after its live map was released holds no live map, and nothing is
kept in memory or on disk meanwhile. Off releases the live map at once; Built-in releases it when
the bundled map has loaded and swapped in. A view that returns to live mode before that keeps its
live map, and no reload follows. When the window's check has already happened (rule 3), the hub
loads the version that check found with one **GET** of `<image URL>#v=<the window's ETag>`, without
a HEAD, dispatched to every active view that wants the URL. One request is the least that brings the
map back; a HEAD first would add a second request and change nothing, because the GET returns the
server's current map whatever ETag its version URL carries.

Success and failure are those of a check's GET: the map shown resets the failure count and records
the window as checked (`liveCloudsLastCheckMs` is the time of the reload); an image that ends in
`Image.Error` or a GET over its time limit is a failure, and rule 1 schedules the retry, a check.
While a backoff runs, a view that returns to live mode waits for the retry time. An aborted reload
(the view leaves or pauses again) is neither a check nor a failure.

A map published after the window's check arrives with the reload under the old ETag's version URL,
as with a map published between a HEAD and its GET. The next scheduled check reports the new ETag and
loads it: the same GET the schedule makes when no view switched, so the reload costs nothing beyond
its own request.

### Requests in flight

- At most one request (HEAD or GET) is in flight per hub; a second due URL waits until the first
  completes.
- Time limits, in real time: 30 s for a HEAD (`HEAD_TIMEOUT_MS`), 120 s for a GET
  (`GET_TIMEOUT_MS`). The view that owns the request runs the limit timer.
- Every dispatch carries a sequence id; a HEAD answer, an image status or a time-out that carries a
  stale id (a request aborted or superseded meanwhile) is ignored.

### Pause, abort and resume

- While a view is paused (the scheduler's `paused`, [pacing.md](pacing.md#pause)) or not in `live`
  mode, it makes no request and runs no cloud timer; so does a view that shows another body than the
  Earth, whose cloud layer is in `off` until the Earth is shown again; back on the Earth, the globe
  waits for the cloud map of the mode ([Swap and redraw](#swap-and-redraw)).
- When no active view wants the URL of the request in flight any more, the request is aborted
  (`XMLHttpRequest.abort()`, or the back images' sources are cleared, which cancels the image load).
  An aborted attempt is neither a check nor a failure.
- When the view that owns a HEAD pauses or goes away while another active view wants the URL, the
  HEAD is aborted and sent again for that view at once. A GET instead continues: the other views load
  the same image, and one of them takes over the time limit.
- The bundled map is not held back by a pause: one that is still loading when the view is paused, or that a
  change of the mode asks for meanwhile, is swapped in when it is ready, and the window draws a frame with it;
  a change to `off` clears the clouds at once. Neither makes a scheduler update
  ([pacing.md](pacing.md#pause)).
- On resume, a check or a reload happens only if one is due by the rules above.

### Sharing between views

- **HEAD and scheduling:** one hub per QML engine (`sharedHub`; an ES module is evaluated once per
  engine). All views of the engine share one check per URL and window. The two-view test in the gate
  runs in one engine; whether plasmashell runs the wallpapers of all screens in one engine is to be
  confirmed on real hardware. Separate engines would each make their own checks.
- **Download:** a GET is dispatched to every view that wants the version at that moment; they load
  the same version URL, which Qt Quick's process-wide pixmap cache turns into one download. A view
  that starts wanting a URL while another view shows a version of it loads that version URL too: a
  cache hit while the other view's `Image` holds it, with no request.
- The lock screen runs its own process (kscreenlocker_greet), with its own hub and cache. Its greeter
  installs a network access manager that refuses non-local requests (kscreenlocker
  `greeter/noaccessnetworkaccessmanagerfactory.cpp`), so live clouds fail there and its views show
  the bundled map; to be confirmed on real hardware.

### Swap and redraw

A new map loads into the back image; when it is `Image.Ready` the two images swap, the view asks the
scheduler for one redraw (`boost(0)`, which does nothing while the view is paused), and the previous
map's image source is cleared, releasing it.
The shader always samples a ready image, and the Earth is shown only once a cloud map is shown, at
start-up and again after each return from another body, whose switch cleared the cloud map
([renderer.md](renderer.md#other-bodies), "The switch"); so, in the modes `live` and `bundled`, no
frame draws the Earth without clouds. The exceptions are a change from `off` to another mode while
the Earth is shown and [entering an ISS view](#the-iss-views) from a close view: the globe stays shown, and its
clouds appear once their map is loaded. A HEAD that finds the same ETag, a failure, a timer firing or a
resolution change without a new map causes no redraw.

### The ISS views

The two [ISS views](camera.md#the-iss-views) are close views (zoom about 3.05 and 2.59) that hold the
`2048x1024` map, because the station's model takes GPU memory that the `4096x2048` map would need
([renderer.md](renderer.md#textures)). `EarthView` gives the cloud layer the zoom 1 there and sets its input
`closeMapAllowed` to false.

- **Entering with a `4096x2048` map** held or loading (`closeMapHeld`), the update that shows the view releases
  it: a load is dropped, a map shown is cleared at once and the bundled map takes its place. The globe stays, but
  has no clouds until the bundled map is loaded, 10 to 11 ms on the 16-CPU development host
  (`tests/pacing/tst_iss.qml`, the shipped map). The station's model is created by the next update.
- **The live `2048x1024` map** follows by the rules above: a check at once when this window had none for it
  (rule 2), otherwise a reload (rule 3), because the view holds no live map any more.
- **Entering with a `2048x1024` or the bundled map** changes nothing.
- **Back in a close view** the `4096x2048` map is a newly wanted resolution: a check at once when this window
  had none for it, otherwise the `2048x1024` map stays until the next scheduled check (rule 4).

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

Nothing is written to disk. A plasmashell restart starts with the bundled map and an immediate check;
switching Clouds back to Live after the live map was released costs one download (a reload), like a
restart's.

## Requests and bytes per day

Per process, per live map URL, over any 24 hours, with S the number of switches back to live mode
of views that want the URL (each switch can cause at most one reload):

- **Chains:** an attempt is a HEAD (a check) or a reload's GET. Consecutive attempts follow each
  other at the backoff delays until one succeeds, so a chain of attempts puts at most those at the
  backoff offsets 0, 1, 3, 7, 15, 31, 63 and 123 minutes into any one window (the next, 183, lies
  beyond it): **8**.
- **Chains per window:** a success marks the window as checked, so a window holds at most one chain
  that does not start with a reload, plus one chain per reload that starts in it. A reload starts
  only when no backoff runs, so chains never overlap.
- **Windows:** a 24-hour interval touches at most ⌈24 / 3⌉ + 1 = **9** windows.
- **Attempts:** at most 8 × (9 + S) per URL. A reload chain starts with a GET and continues with
  checks, so at most **72 + 7·S** HEADs; a GET follows only a successful HEAD or is a reload, so at
  most **72 + 8·S** GETs. With a working server each switch costs at most one GET.
- **Bytes** (GET bodies; a HEAD carries headers only, well under a kilobyte): at most
  (72 + 8·S) × 408948 bytes for `2048x1024` and (72 + 8·S) × 1431405 bytes for `4096x2048`. Without
  switches that is 29444256 bytes (29.4 MB) for `2048x1024` and 103061160 bytes (103.1 MB) for
  `4096x2048`; with views of both resolutions in one process, 144 HEADs, 144 GETs and 132505416 bytes
  (132.5 MB). Each switch back to live mode adds at most one GET of 408948 bytes (0.41 MB) for `2048x1024` or
  1431405 bytes (1.43 MB) for `4096x2048`, and with a failing server at most 8 attempts.
- **Aborts:** each pause or mode switch that interrupts a request in flight can add one repeated
  request afterwards (an aborted attempt is not counted as a check).

The worst case needs a server that fails in a particular rhythm. `tests/node/clouds.test.mjs`
simulates 24 hours with both resolutions against adversarial servers (always failing; HEAD succeeding
and every image undecodable; failing k times then succeeding in every window for k = 0 … 8; a new
ETag every window; checks succeeding and every reload failing; every reload followed by 7 more
failures) at several start times and latencies, each without switches, with a switch back to live
mode every 13 minutes (`2048x1024`) and every 47 minutes (`4096x2048`), and with a switch one minute
after each moment a view shows a live map. It checks the counts per URL against this bound, which it
derives from the policy constants. Without switches the largest simulated totals for both URLs
together were 112 HEADs, 58 GETs and 53370237 bytes; with the periodic switches (up to 140 switches a
day), 142 HEADs and 269 GETs.

**Typical case:** one resolution, a new map every 3 hours, no failures: one HEAD and one GET per
window, 8 of each per day (9 when a start-up check falls into the first window), about 3.3 MB per day
for `2048x1024` and 11.5 MB for `4096x2048`, plus at most one GET per switch back to live mode
(0.41 MB for `2048x1024`, 1.43 MB for `4096x2048`).

## Tests

- `tests/node/clouds.test.mjs` (gate step (f)) tests the policy and the hub with fake views on a
  simulated clock.
- `tools/clouds-test.sh` (gate step (i)) runs `tests/clouds/tst_liveclouds.qml` against a loopback
  HTTP server (`tests/clouds/server.mjs`, bound to 127.0.0.1); see
  [development.md](development.md#live-cloud-tests). No test contacts the real server.
- `tests/pacing/tst_iss.qml` (gate step (h)) checks the ISS views against the same server: only
  `2048x1024` is requested from a start in such a view; a `4096x2048` map shown or loading is gone after the
  entering update, the bundled and then the live `2048x1024` map follow after one check; back in Close-up the
  `4096x2048` map comes with the next window's check.

Test-only `EarthView` inputs, left at their defaults by the wallpaper:

- `liveCloudsBaseUrl` (default `https://clouds.matteason.co.uk/images/`): the live maps are
  `<base><resolution>/clouds.jpg`;
- `liveCloudCheckOffsetMs` (NaN = random): the check offset, for a URL whose state this view creates;
- `liveCloudRequestTimeoutMs` (NaN = 30 s for HEAD, 120 s for GET): one limit for both;
- `bundledCloudMap` (default `contents/textures/clouds.jpg`).

The hub's per-URL state lives as long as the engine (a few strings and numbers, no textures), so the
tests give each case its own URL prefix.
