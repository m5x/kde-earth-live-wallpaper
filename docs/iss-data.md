# The orbit of the ISS

The International Space Station's place is computed from an element set, a few numbers that describe its
orbit and age within days ([iss.md](iss.md#age-of-the-element-set)). The current set comes from CelesTrak
([decisions.md](decisions.md#iss)). This document covers the file, the policy by which it is fetched,
and how a new set reaches the view. The policy is part of the product: CelesTrak is a free service that
blocks clients that ask too often or go on after an error, and every install must stay polite to it. For the same
reason the last orbit outlives the process, in a small file on the user's disk ([The record](#the-record)).

Three files implement it:

- `package/contents/ui/issorbit.mjs`: the file's URL, the fetch policy and the agent, a state machine
  that decides every request for all views of one QML engine (`sharedAgent`). It reads no clock and does
  no I/O. The answer is parsed by `sgp4.mjs` `parseCsv`. The agent can start from a [record](#the-record) of
  what it knew and hand one out; it stores nothing itself.
- `package/contents/ui/IssOrbit.qml`: the view's side, a child of `EarthView`: it reports what the view
  wants to the agent, performs the request with one `XMLHttpRequest`, runs the agent's timers, and holds
  the elements that the scheduler's updates commit ([Commit and redraw](#commit-and-redraw)). The
  request runs without a worker: the answer is one row of text. Its `store` serves the agent's `load` and `save`.
- `package/contents/ui/IssStore.qml`: the file that keeps the record between two starts and for the lock screen
  ([The record](#the-record)).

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
default `""`) to `EarthView.issUrl`, whose default is CelesTrak's URL ([The file](#the-file)). There is no setting for
the [record](#the-record).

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

The first time the orbit is wanted, the process reads the [record](#the-record). A valid one restores the elements, the
last success and the refusals; the rules below then go on as if the process had not ended.

For the file's URL, while at least one active view wants it (`dueTime`):

1. after two refusals in a row in this process: never again in it ([The stop](#the-stop));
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

After the second refusal in a row (`MAX_REFUSALS`) this process requests nothing more, and one
`console.warn` names the address, says that a process started later asks again 7 days from then at the
earliest, and gives the reason (the status, the changed address, or no usable orbit). A first refusal, a
failure and a time-out log nothing.

The stop is [recorded](#the-record): a process started later requests nothing until 7 days after the second refusal
(`STOP_PAUSE_MS`), then once. A set brings the usual rhythm back; another refusal stops that process too, with its own
warning. A record for another address does not count. To ask sooner, delete the file and restart plasmashell.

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

The lock screen's greeter is a process of its own with an agent of its own. It shares the record with the desktop, not
the requests: [its own are refused](#the-lock-screen-and-no-network).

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

The lock screen's greeter refuses every non-local request of the engine. It reads the [record](#the-record), so it
shows the station from the elements loaded last while they are in age (14 days). Its own attempts end with status 0,
are repeated silently after the pauses above and are not recorded. Without a record no elements are held, and an ISS
view flies the [fallback orbit](iss.md#fallback-orbit). A desktop without a network behaves in the same way. That the
station is shown there and no request leaves the lock screen is checked on real hardware in
[hardware-checklist.md section 31](hardware-checklist.md#31-iss-the-lock-screen).

### The record

What the agent knows of the last answers outlives the process as one line of JSON in one file. So a start within 2 hours
of a success, and usually one until the next window's offset, sends no request and shows the station with the first
picture.

**The file** is `io.github.m5x.earthlive/iss.ini` in the user's state directory: `$XDG_STATE_HOME`, else
`~/.local/state`. Only `main.qml` names it (`WallpaperView.issStoreFile`); without a state directory, and in every
`WallpaperView` or `EarthView` that is given no file, nothing is stored. The desktop's screens and the lock screen share
it. It is an ini file with the one key `record` in the group `General`: 348 bytes with CelesTrak's address and the set the
tests serve, 296 of them the record.

`IssStore.qml` reads and writes it with `QtCore`'s `Settings`: missing folders are made, a write goes under a lock file
and replaces the file in one step, so no reader sees half a record. One `Settings` object is made at the first use and
kept, and it declares no property: Qt writes a declared one from a timer of its own, also while the wallpaper is paused.
A write takes about 12 ms on the GUI thread (median; at most 29 ms of 600), a read at most 1 ms (measured on the
development host's ext4 disk); neither asks for an update or a frame.

Nothing is read or written while the orbit is not wanted, and nothing is written while the wallpaper is paused. The file
stays when the station is switched off or the wallpaper is removed, and there is no setting for it. It holds nothing about
the user or the place. Deleted while plasmashell is not running, it is made anew by the next answer; a running process
goes on from its memory.

A file that is empty, damaged or unreadable counts as no record; the next answer repairs it, and Qt prints one warning
only for a broken section header. A file or folder that cannot be written is left as it is. That changes nothing for the
running process, which holds everything in memory; the next start then knows what the file last said, or nothing, and
asks when that makes a request due.

The record's fields:

| Field | Meaning | Valid |
|---|---|---|
| `v` | version of the format | 1 (`RECORD_VERSION`) |
| `url` | the address asked | the address the view wants |
| `ok` | instant of the last success, Unix ms | `null` or a finite number from 0 on; a number exactly when `elements` is a set |
| `refusals` | refusals in a row | an integer from 0 on; above 0 exactly when `refused` is a number; more than 2 count as 2 |
| `refused` | instant of the last refusal, Unix ms | `null` or a finite number from 0 on |
| `elements` | the set held, `parseCsv`'s nine fields | `null` or a set `sgp4.mjs` `checkedElements` accepts, the check `parseCsv` ends with |

`ok` or `refused` is a number. The record is read as a whole or not at all (`stateOfRecord`): a text longer than 4096
characters, damaged JSON, a missing or invalid field, another version and another address count as nothing stored. The
agent then sends its request as without a record, and the next answer replaces the text by a record of its own format:
after a change to an older version of the wallpaper, a newer version's record costs one request.

Failures are not recorded, because nobody answered: a process started without a connection begins again at one minute.
Nor is the offset, which every process draws anew.

A view may give the agent two callbacks, `load(url)`, which returns the text or `""`, and `save(url, text)`. Both are
optional and synchronous. `IssOrbit.qml` passes them on to its `store` (`EarthView.issStore`, `null` for none).

- **Read** when a joined view first names an address, also while it is paused, and again, through an active view and at
  most once an evaluation, before each request and before a [corrected](#clock-rules) instant is saved. These later looks
  take over a later answer that another process got meanwhile: its set is shown unless the one held has the same or a
  later epoch, and no request is sent unless one is still due.
  - Before a request, the answer with the later instant is the later one (`newerState`).
  - Before a correction is saved, a text that this process neither read nor saved last is the later answer, whatever the
    instants say: another process wrote it since, and a corrected instant is not the instant of an answer.
  - A record ahead of the clock is not taken over in either look. Before a correction is saved, such a record of another
    process is not replaced either: it may hold a refusal this process does not know. It is corrected by the process that
    wrote it or by the next start, or replaced by the next answer.
- **Saved** once after a success, after a refusal, and after the instant of one of them was corrected, through one active
  view. While there is none the save waits for the resume. What a correction saves is the merged state after its look, and
  it saves nothing when the file holds that already. A success or refusal of this process is saved without another look,
  being the latest answer there is. A failure, a time-out and an aborted request save nothing.

A set out of its age (14 days) is dropped at the first look when a request is due: an ISS view then waits for the answer
as it does without a record. The next record leaves the success of a dropped set out.

What a process does at its start, 9 hours into a window and with an offset of 6 hours:

| Record at the start | Requests | Station | Next request |
|---|---|---|---|
| none, or one that does not count | 1 | waits | – |
| 1 h or 5 h after a success, in the same window | 0 | shown at once | in 9 h |
| 10 h after a success, in the window before; 3 days after one | 1 | shown at once | – |
| 23 h after a first refusal | 0 | shown at once if a set is held | in 1 h |
| 25 h after a first refusal, a set held | 1 | shown at once | – |
| 6 days after the second refusal, a set held | 0 | shown at once | in 24 h |
| 7 days after the second refusal, a set held | 1 | shown at once | – |
| a set of 15 days, 1 h after its success | 0 | handed out; the view draws no set out of its age | in 9 h |
| a set of 15 days, 3 days after its success | 1 | dropped, waits | – |
| a success 10 years ahead of the clock | 0 | shown at once | in 9 h |
| a first refusal 10 years ahead of the clock | 0 | shown at once if a set is held | in 24 h |

### Clock rules

The clock can be moved back. At each evaluation, before anything is due (`clockChecked`), a last success or
a last refusal that lies ahead of the clock is stored as now, and the end of a pause that lies further ahead
than the pause is long is stored as now plus the pause. So the 2 hours after a success and the pauses are kept, and
the next request follows at the latest 24 hours later. A clock moved forward makes one request due, however
far it moved. Every firing of the check timer re-evaluates against the scheduler's clock.

With a [record](#the-record) the corrected success or refusal is saved again as soon as a view is active. Otherwise each
start would correct the recorded instant to a later now, and frequent restarts would never let a request fall due. The
look before a request ignores a record that lies ahead of the clock, for the same reason.

The desktop and the lock screen share the record, so the other process may have been answered since this one last read or
saved it, while its views were paused or while they were active and nothing was due. The record is therefore read before
the correction is saved, and a later answer of the other process is taken over
([when it is read](#the-record)): a success with its set, a refusal with its count and its pause. What this process was
answered itself then counts as no later than that. A later success of the other process also ends the pause this one keeps
after a failure or a refusal; one that [stopped](#the-stop) takes over the set and stays stopped. The look adds no request,
and nothing is read because of a correction while every view is paused.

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

**With restarts.** With its [record](#the-record) the installed wallpaper keeps these numbers across restarts, and a
start within 2 hours of a success sends nothing. The same file simulates that: 30 days of processes that follow one
another on one text, restarted every 5 minutes, hourly, every 3 hours, daily and at random (every 4 hours on average),
with a clock that is right, 10 years ahead for the first hour, or moved back by 6 hours on day 10. The largest numbers
over all of these, in real time:

| Server | Answered in 24 hours | Attempts in 24 hours |
|---|---|---|
| Always a new set, or never one | 3 | 3 |
| Always 403, 404, 503, a text message or a changed address | 1, and 6 in the 30 days | 1 |
| 403 for 3 days, then sets | 3 | 3 |
| No connection | 0 | 865 with a restart every 5 minutes, 145 hourly, 65 every 3 hours, 30 daily |
| Three failures before each success | 3 | 12 |
| Connection lost and back around successes | 3 | 33 |

Successes are at least 2 hours apart and no request follows a refusal within 24 hours. While the server always has a new
set, the longest time without a success is 22.5 hours with the clock right, 30.7 hours after the clock 10 years ahead and
24.9 hours after the clock moved back. The record is saved once an answer, and once more for a corrected clock. The
2 hours have one exception, with and without a record: a clock moved forward makes a request due at once.

## Tests

- `tests/node/issorbit.test.mjs` (gate step (f)): the constants, when a request is due, the classes of an
  answer and their order, the backoff, the pause and the stop with its one warning, which set is held, the
  agent with fake views on a simulated clock (sharing, handing over, pause, leaving and returning, the time
  limit), the record (what it gives back, each field missing, of another type or out of its range, a later answer of
  another process), a start on each kind of record with the requests, the set shown, the next request and the saved text,
  when nothing is saved, two processes on one record, the clock moved back and forward, that no clock is read, and the
  simulations above. Two processes with the clock moved back, the first paused or active, seeing the clock during the
  pause or only on the resume: the second one's success, first and second refusal and mere correction survive, and
  without one the first saves its correction; a record ahead of the clock left as it is, a process that stopped, a set of
  a later epoch, a file that cannot be written, a missing or damaged record, a request handed over in the same step, and
  an answer in the step of a correction.
- `tests/clouds/tst_iss.qml` (gate step (i), run by `tools/clouds-test.sh` against a loopback stand-in for
  CelesTrak, [development.md](development.md#live-iss-orbit-tests)): one GET on joining without conditional
  headers, the next one at the next window's offset, one update and one frame per new set and none for the
  same or an older epoch or an unusable answer, no request while paused, a pause aborting the request in
  flight, elements that arrive while paused committed by the resume's update, two views sharing one GET, a
  request handed over when its view is destroyed, the stop after two refusals, redirects, a refused
  connection, a hung request, no request with `iss` off or another body, release and return, the check
  timer; every request goes to 127.0.0.1.
- `tests/clouds/tst_issstore.qml` (gate step (i), against the same loopback server): the file the record is kept in, for
  the assembled `EarthView` and `WallpaperView`: written with the first answer, starts on a record of 1 and of 25 hours,
  not touched while the station is not wanted or the wallpaper is paused, a success and a refusal of another process
  kept when the clock was moved back during a pause, no update and no frame for a write, damaged and unwritable files,
  two wallpapers on one file, and no file without `issStoreFile`.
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
- `EarthView`'s inputs for tests: `issUrl` (the file's URL), `issElementsOverride` (elements used instead of a request),
  `issStore` (any object with `load()` and `save(text)`), `issCheckOffsetMs` (the offset within each window, NaN for the
  random one) and `issRequestTimeoutMs` (the time limit, NaN for 30 s).
