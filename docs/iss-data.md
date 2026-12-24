# The orbit of the ISS

The International Space Station's place is computed from an element set, a few numbers that describe its
orbit and age within days ([iss.md](iss.md#age-of-the-element-set)). The current set comes from CelesTrak
([decisions.md](decisions.md#iss)). This document covers the file, the policy by which it is fetched,
and how a new set reaches the view. The policy is part of the product: CelesTrak is a free service that
blocks clients that ask too often or go on after an error, and every install must stay polite to it.

Two files implement it:

- `package/contents/ui/issorbit.mjs`: the file's URL, the fetch policy and the agent, a state machine
  that decides every request for all views of one QML engine (`sharedAgent`). It reads no clock and does
  no I/O. The answer is parsed by `sgp4.mjs` `parseCsv`.
- `package/contents/ui/IssOrbit.qml`: the view's side, a child of `EarthView`: it reports what the view
  wants to the agent, performs the request with one `XMLHttpRequest`, runs the agent's timers, and holds
  the elements that the scheduler's updates commit ([Commit and redraw](#commit-and-redraw)). The
  request runs without a worker: the answer is one row of text.

A view takes part while the Earth is the body shown, in every view of it, and `EarthView`'s `iss` or `issWanted` is
on. Both are inputs of the component: `EarthView.iss` is off unless its user sets it; `issWanted` is on in the two
[ISS views](camera.md#the-iss-views) and off otherwise, so an ISS view requests the orbit with `iss` off too. The
wallpaper passes [its setting](#the-setting), on by default, as `iss`. With `iss` on, the view draws the station's
marker, label and path from the elements ([renderer.md](renderer.md#the-space-stations-marker-label-and-path)).

## The setting

| Entry | Type | Default | Settings page |
|---|---|---|---|
| `Iss` | Bool | `true` | Display, "Space station:" switch ("Show the ISS (live position)"), shown only for the Earth, in both the desktop's and the lock screen's settings |

`config.mjs` reads `Iss` as off only for `false`; any other value, a missing one included, keeps the station on
([settings.md](settings.md#space-station)). It is read whatever the body and kept while another body is shown.
`WallpaperView.qml` passes it to `EarthView.iss`, and forwards a non-empty `WallpaperView.issUrl` (a test input,
default `""`) to `EarthView.issUrl`, whose default is CelesTrak's URL ([The file](#the-file)).

So the installed wallpaper asks CelesTrak by default, while the Earth is shown and the wallpaper is not paused: `Iss` is
on, or an ISS view is chosen (`View` `issChase` or `issAbove`). The requests stop with `Iss` off **and** no ISS view
chosen, with another body, and while the wallpaper is paused; then no view joins the agent or is active in it. The
path's switch (`IssPath`) changes no request.

## The file

`https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV` (`ORBIT_URL`). The figures here were
taken for the milestone's design, from one request and from copies archived on the web; no test, gate step
or tool of this repository contacts CelesTrak, so they are not re-measured.

- A header of 17 field names and one row for catalogue number 25544, "ISS (ZARYA)": the epoch (UTC, with
  microseconds, no zone), mean motion, eccentricity, inclination, right ascension of the node, argument of
  perigee, mean anomaly and the drag term `BSTAR`. The loopback server of the tests serves an archived
  answer.
- 269 bytes on the wire with gzip.
- About 2.5 new sets a day (76 in 30 days); between two sets half of the gaps are at most 9.3 hours, 90 %
  at most 18.6 hours, and the longest was 46.5 hours. CelesTrak looks for new data every 2 hours.
- `Content-Type: text/plain; charset=UTF-8` and `Vary: Accept-Encoding`, and no `ETag`, `Last-Modified`,
  `Cache-Control` or `Expires`. There is nothing to make a request conditional with.

**Terms.** CelesTrak's usage policy (`https://celestrak.org/usage-policy.php`) asks to download only the
data that is needed and only once per update ("For GP data, updates are once every 2 hours"), to use
`FORMAT=csv` rather than `json`, and says that "software should immediately stop querying when it receives
any non-HTTP 200 responses". Its description of the data formats names a limit of 50 HTTP errors (301,
403 or 404) in 2 hours, after which the address is blocked by the firewall.

## Fetch policy

All times except the request's time limit are on the view's scheduler clock (`RedrawScheduler.now()`,
[pacing.md](pacing.md#clock)), the real time in the wallpaper.

### Windows and offset

Time is divided into windows of 12 hours (`CHECK_INTERVAL_MIN`, 720), aligned to UTC. Each process draws
one fraction f uniform in [0, 1) (`Math.random()`) when the orbit is first wanted; its offset is
⌊f · 12 h⌋, so the installs are spread evenly over each window. There is no setting for the interval.

### When a request is due

For the file's URL, while at least one active view wants it (`dueTime`):

1. after two refusals in a row: never again in this process;
2. after a failure or a refusal: when its pause has passed ([An answer](#an-answer));
3. while no elements are held: at once;
4. otherwise: at the offset into the window after the one of the last success, but not sooner than
   2 hours (`MIN_GAP_MS`) after that success.

A success counts for the window in which its answer arrives. An offset that lies closer to the window's
end than the answer takes therefore gives one request in every other window.

### An answer

One plain **GET**: never a HEAD, no conditional header, no header of its own. Its answer is tested in this
order (`answered`):

1. **The address changed** (`responseURL` is not the address requested): a refusal, whatever the status.
   `XMLHttpRequest` follows a redirect by itself and reports the target's status; when the target cannot
   be reached it reports status 0 together with the changed address, which without this test would be
   retried like a lost connection.
2. **Status 0**, or the time limit of 30 s of real time (`REQUEST_TIMEOUT_MS`): a failure, because nobody
   answered. The next attempt follows after 1, 2, 4, 8, 16, 32, 60, 60 … minutes, counted over the
   failures in a row. A failure leaves the refusals counted.
3. **Status 200 with a usable element set** (`parseCsv`): a success. Both counts start again. The set
   replaces the one held only when its epoch is later; with the same or an older epoch the set held stays.
4. **Anything else**, that is every other status and a text without a usable set: a refusal. Nothing is
   requested for 24 hours (`REFUSAL_PAUSE_MS`).

The elements held stay through failures and refusals; how long a set can be used is a question of its age
([iss.md](iss.md#age-of-the-element-set)).

### The stop

After the second refusal in a row (`MAX_REFUSALS`) nothing is requested until the process restarts, and
one `console.warn` names the address, the reason (the status, the changed address, or no usable orbit)
and the stop. A first refusal, a failure and a time-out log nothing.

### Requests in flight, pause and abort

- At most one request is in flight per agent; every dispatch carries a sequence id, and an answer or a
  time-out with a stale id is ignored.
- While every view that wants the orbit is paused, no request is sent and no timer runs. A request nobody
  active wants any more (pause, `iss` off, another body, destruction) is aborted; an aborted attempt is
  neither a success nor a failure nor a refusal.
- When the view that sent the request pauses or leaves while another active view wants the orbit, the
  request is aborted and sent again for that view at once.
- On resume a request is sent only when one is due.

### Sharing between views

One agent per QML engine (`sharedAgent`): all views of the engine share its requests and the elements, and
a view that joins while elements are held gets them at once, without a request. Whether plasmashell gives
several screens one QML engine is the same question as for the auroras
([hardware-checklist.md section 22](hardware-checklist.md#22-auroras-two-screens-one-engine-one-request)); one request for
two screens is checked against the real server in
[section 32](hardware-checklist.md#32-iss-the-one-real-request-to-celestrak).

When the last view leaves, the elements, the last success, the failures and the refusals stay for the
life of the process, so leaving and returning, however often, adds no request.

### Commit and redraw

`EarthView.issElements` holds the committed elements (`parseCsv`'s fields), or `null`. When what is to be
held differs from it, the item emits `shownChanged()` and the view calls `scheduler.boost(0)`; the update
that follows calls `IssOrbit.commit()` in `onAboutToUpdate`, right after the body shown is latched and before
the target camera is computed ([pacing.md](pacing.md#scheduling)), so the camera of an ISS view and everything else
of that update see the same elements. So a new set
costs one update and one frame, and a check that finds the same or an older epoch, a failure, a refusal
and a timer firing cost none. In an [ISS view](camera.md#the-iss-views) a first failure or refusal while no elements
are held costs one update, which shows the fallback orbit: `IssOrbit.failed` is true from then until elements
arrive. Switching `iss` off or showing another body releases the elements with the
next update. Elements that arrive while the view is paused are committed by the resume's update.

`issElements` is not filtered by age: `EarthView` makes one orbit of each set (`iss.mjs` `orbitOf`) and draws it
only while `orbitInAge` is true, the limit of 14 days ([iss.md](iss.md#age-of-the-element-set)).

### The lock screen and no network

The lock screen's greeter refuses every non-local request of the engine. There, as without a network,
each attempt ends with status 0 and is repeated silently after the pauses above; no elements are held. An ISS
view flies the [fallback orbit](iss.md#fallback-orbit) there. That no request leaves the lock screen is checked on real
hardware in [hardware-checklist.md section 31](hardware-checklist.md#31-iss-the-lock-screen).

### No disk cache

Nothing is written to disk. A start of plasmashell makes one request while the orbit is wanted (`Iss` on or an ISS
view chosen, with the Earth), and none otherwise: in a default install every start with the Earth shown makes one.

### Clock rules

The clock can be moved back. At each evaluation, before anything is due (`clockChecked`), a last success
that lies ahead of the clock is stored as now, and the end of a pause that lies further ahead than the
pause is long is stored as now plus the pause. So the 2 hours after a success and the pauses are kept, and
the next request follows at the latest 24 hours later. A clock moved forward makes one request due, however
far it moved. Every firing of the check timer re-evaluates against the scheduler's clock.

## Requests a day

`tests/node/issorbit.test.mjs` simulates 30 days with the agent itself, for five offsets from 0 to 1 ms
before the window's end, starts 0, 5 and 11.9 hours into a window, answers after 0.12 s and 20 s, and one
and two views (two make the requests of one). The largest numbers in any 24 hours:

| Server | Answered | Attempts |
|---|---|---|
| Always a new set, or never one | 3, at least 2 hours apart | 3 |
| Always 403, 404, 503, a text message or a changed address | 2 in all, 24 hours apart | 2 in all |
| No connection | 0 | 29 |
| Three failures before each success | 3 | 12 |
| Connection lost and back around successes | 3 | 33 |

The usual number is 2 a day. In the last row a success starts the pauses again at one minute, so the quick
first retries come more than once a day; they reach nobody.

## Tests

- `tests/node/issorbit.test.mjs` (gate step (f)): the constants, when a request is due, the classes of an
  answer and their order, the backoff, the pause and the stop with its one warning, which set is held, the
  agent with fake views on a simulated clock (sharing, handing over, pause, leaving and returning, the time
  limit), the clock moved back and forward, that no clock is read, and the simulations above.
- `tests/clouds/tst_iss.qml` (gate step (i), run by `tools/clouds-test.sh` against a loopback stand-in for
  CelesTrak, [development.md](development.md#live-iss-orbit-tests)): one GET on joining without conditional
  headers, the next one at the next window's offset, one update and one frame per new set and none for the
  same or an older epoch or an unusable answer, no request while paused, a pause aborting the request in
  flight, elements that arrive while paused committed by the resume's update, two views sharing one GET, a
  request handed over when its view is destroyed, the stop after two refusals, redirects, a refused
  connection, a hung request, no request with `iss` off or another body, release and return, the check
  timer; every request goes to 127.0.0.1.
- `tests/pacing/tst_iss.qml` (gate step (h), against the pacing run's loopback server): the ISS views request the
  orbit with `iss` off, release it on leaving, and fly the fallback orbit after a failure, without an answer and with
  too old elements.
- `tests/clouds/tst_isswallpaper.qml` (gate step (i), against the same loopback server): the assembled
  `WallpaperView` with the default configuration makes one GET of CelesTrak's path and query and draws marker, label
  and path; no request and nothing of the station drawn with `Iss` off; no request with another body or while paused;
  one in each ISS view with `Iss` off or without its entry.
- `tests/pacing/tst_wallpaperview.qml` (gate step (h)): `Iss` and `IssPath` (each off only for `false`) reach the
  view; CelesTrak's URL; one request to a refused loopback port with the default configuration, with the station on
  or an ISS view chosen, none with `Iss` off or with Mars.
- `EarthView`'s inputs for tests: `issUrl` (the file's URL), `issElementsOverride` (elements used instead
  of a request), `issCheckOffsetMs` (the offset within each window, NaN for the random one) and
  `issRequestTimeoutMs` (the time limit, NaN for 30 s).
