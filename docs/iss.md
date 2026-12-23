# The International Space Station

How Earth Live works out where the International Space Station is, where it stands over the globe, how
its two cameras are placed, and when it can next be seen from a place. The decisions of the milestone
are in [decisions.md](decisions.md#iss); the modules' functions, fixture and tests are in
[development.md](development.md#iss-modules).

The wallpaper shows the station once the user switches it on or chooses an ISS view: `WallpaperView` passes the
entries `Iss` (off by default) and `IssPath` (on by default) and the view to `EarthView`
([settings.md](settings.md#space-station)). With its input `iss`, `EarthView` fetches and holds the station's
current elements ([iss-data.md](iss-data.md)) and draws the station's [marker, label and
path](#marker-label-and-path); in its two [ISS views](camera.md#the-iss-views) it flies with the station and shows
its [3D model](#the-model). These modules hold the mathematics:

- `package/contents/ui/sgp4.mjs`: from an element set to the position in space (SGP4), and the reader
  of CelesTrak's CSV answer.
- `package/contents/ui/iss.mjs`: the station's place over the Earth and on the map, its light, the places
  of its marker, label and path, the cameras of the two ISS views, the joints, the light and the camera of the
  station's model, the fallback orbit and the age limit.
- `package/contents/ui/isspasses.mjs`: the next visible pass over a place, and when it has to be searched again.

The request agent uses `parseCsv`, `EarthView` the age limit and the choice of the orbit an ISS view flies,
`RedrawScheduler.qml` and `pacing.mjs` the cameras of the ISS views, `IssLayer.qml` and `pacing.mjs` the marker's
place, `IssLayer.qml` the label's place and the path's points, `IssModel.qml` the station's place, its light
and everything of the model, and `EarthView` the passes for the [info line](settings.md#info-line).

## Frames

1. **TEME**, the true equator and mean equinox of date: SGP4's own frame, in kilometres and km/s, with
   the WGS 72 constants element sets are made for.
2. **Earth-fixed**, the frame of `latLonToVec` in `astronomy.mjs`, in Earth radii of 6378.137 km: TEME
   turned about the Earth's axis by the Greenwich mean sidereal time (`gmstDegOfDate`). Velocities are
   against the turning Earth. `stationAt` answers in this frame: the station's true place.
3. **On the map:** the globe is a sphere, and its maps give geodetic latitudes, those of the WGS 84
   ellipsoid. `stationShown` therefore puts the station over its geodetic latitude and longitude, at
   its height above the ellipsoid. The direction from the Earth's centre, which upstream uses, points
   up to about 20 km beside that place. Everything that is drawn uses `stationShown`; what an observer on
   the ground sees is computed from `stationAt`.

Left out: the difference UT1 − UTC (at most 0.9 s by definition, 446 m along the orbit), polar motion
(16 m for 0.5″), and the nutation, which TEME does not need. The project's sidereal time differs from
the IAU 1982 formula by at most 8 m at the station's distance from 2026 to 2040.

## Accuracy

| Compared with | Points | Largest difference |
|---|---|---|
| The published SGP4 verification cases, 9 near-Earth satellites | 158 | 0.0000073 m, 0.00078 mm/s |
| NASA's trajectory file of the station, first day, from the element set of its start | 361 | 1.1 km |
| JPL Horizons' vectors, at most 6 hours from an element set | 4644 | 1.9 km (median 0.02 km) |
| JPL Horizons' points under the station, from the nearest element set | 524 | 2.9 km (median 1.1 km) |

Horizons gives as the point under the station the place where the line from the Earth's centre meets
the ellipsoid; the module's point is the foot of the vertical. By Horizons' definition the largest
difference is 2.2 km (median 0.6 km).

## Age of the element set

SGP4 predicts the drag of the upper atmosphere from one number, so its error grows with the time from
the epoch, nearly all of it along the orbit. Measured with every element set of the reference data
against JPL Horizons' vectors of 2026-10-02 to 2026-12-22, which follow the newest set at each
instant. That period holds no reboost of the station; after one, an older set is worse than the table
says.

| Age | Median | 90 % of the sets | Largest | Median as time of flight |
|---|---|---|---|---|
| 1 day | 0.6 km | 2.2 km | 9.2 km | 0.1 s |
| 3 days | 3.6 km | 10.9 km | 34 km | 0.5 s |
| 7 days | 25 km | 68 km | 126 km | 3 s |
| 14 days | 118 km | 290 km | 480 km | 15 s |
| 30 days | 636 km | 1389 km | 2442 km | 83 s |

`usableOrbit(elements, now)` gives the orbit only while the epoch is at most 14 days from `now`,
before or after it. With a set of that age the 14 passes of the test places start up to 48 s off, and
their highest elevation is up to 1.4° off; with a set 7 days old it is 5 s and less than 0.1°.

An answer of CelesTrak that is not a usable element set of the station is refused as a whole
(`parseCsv`): another catalogue number, a missing or unreadable field, a mean motion not between 15
and 16.5 revolutions a day, an inclination not between 51° and 52.5°, an eccentricity of 0.02 or more.

## Fallback orbit

`FALLBACK_ELEMENTS` is a real element set of the station (epoch 2026-12-22T13:02:23.767Z) with its
drag set to 0. Without drag it stays an orbit: 412 to 439 km high through 20 years. The same set with
its drag falls below 300 km, or gives no position any more, after about 1600 days. The fallback is a typical
orbit, not the station's position, and only the two ISS views fly it, when there are no live elements.
The age limit does not apply to it, and a release does not need to refresh it.

`viewOrbit(liveOrbit, giveUp, time)` chooses between the two:

| State | The Earth's views with `iss` on | The ISS views | `EarthView.issLive` |
|---|---|---|---|
| No elements yet | nothing of the station | the picture before (black at start-up), for at most 2 s of real time, then the fallback orbit | false |
| Elements at most 14 days from the instant | marker, label and path | the live position | true |
| Elements farther from it, or none after a failed or refused request | nothing of the station | the fallback orbit at once | false |
| Elements that arrive later | shown with the next update | a cut to the live position with one update | true |
| Another body or the Sun | nothing, no request | as Whole Earth, no request | false |

## Light

The Earth's shadow is a cylinder of one Earth radius behind the Earth with a soft edge from 0.996 to
1.004 radii (`sunlit`, upstream's rule). `hiddenByGlobe` tells whether the globe, a sphere of radius 1,
stands between the camera and a point.

## Marker, label and path

In every Earth view and in Earth & Moon a small marker with the word "ISS" stands at the station's place,
and a thin line shows its way over the turning Earth from 45 minutes back to 95 minutes ahead: about one and
a half revolutions. The line is a curve through 32 points; it stays within 3.5 km of the propagated orbit.
All three are hidden behind the globe, and nothing is shown on another body or with elements more than 14
days from the instant shown. The ISS views show the model in place of marker and label, and only Above the ISS the
path. How they are drawn is in
[renderer.md](renderer.md#the-space-stations-marker-label-and-path). While the marker is in view, the
picture is redrawn each time it has moved 4 logical pixels: [pacing.md](pacing.md#the-iss-markers-term).

## Cameras

`ISS_VIEWS` holds the two cameras with upstream's numbers. Distances are from the station, in its local
frame: up from the Earth's centre, forward along the ground track, right to starboard.

| | ISS Chase (`issChase`) | Above the ISS (`issAbove`) |
|---|---|---|
| Behind, above, to the right | 1150, 900, 160 km | 300, 2500, 0 km |
| Look direction | to the station + 0.32 forward + 0.1 up | down + 0.12 forward |
| Up in the picture | up | forward |
| Field of view across the shorter side | 50° | 40° |
| Model's scale | 4300 | 3800 |

`issViewParams` turns them into the ordinary parameters of [renderer.md](renderer.md#camera) at the
station of the instant, so the globe and the night sky are drawn in these views as in any other. What the views do is in
[camera.md](camera.md#the-iss-views). Over a day the station stays
at one place of the picture: in ISS Chase at (1845.2, 1613.8) px on a 3840×2160 screen and at
(1005.2, 2453.8) px on a 2160×3840 one, in Above the ISS in the middle. In ISS Chase the top of the
globe stays between 1138 and 1150 px from the top of the picture in landscape and between 1978 and
1990 px in portrait, above the station. The zoom is about 3.05 and 2.59, so both are close views.

## The model

The model of the station for the two ISS views is NASA's "International Space Station (ISS) (D) (IGOAL)"
([CREDITS.md](../CREDITS.md)), reduced from 2.7 million triangles to 10847. The small parts that Earth Now leaves
out are dropped; the largest error against what is kept is 0.36 m, two and a half pixels of a 4K screen in ISS
Chase, where the station is 0.15 m a pixel. Each corner has one colour, the mean of the texture around it. How it is
built is in [development.md](development.md#the-stations-model), how it is drawn in
[renderer.md](renderer.md#the-space-stations-model).

**Port is port.** NASA's file is a mirror image of the station: with the forward docking port ahead and the truss
above the modules, the Japanese laboratory stands to starboard. The model takes x the other way round, so the
Japanese laboratory is to port and Columbus to starboard, as on the station.

**Frame:** metres; x is the flight direction, y the zenith, z starboard. The truss is 109 m long. The
model is always level and flies with the forward port ahead.

**The arrays** follow the Sun with the station's own joints: the outer truss of each side turns about the truss, and
each of the eight wings about its mast. The masts turn perpendicular to the Sun and the wings until their cells look at
it, so every wing faces the Sun exactly, on the night side of the Earth too. The trusses turn 15.5 times a day, at
most 0.08° a second, without a jump. The radiators and the small arrays of the Russian modules stand still.

**Light:** the Sun, the glow of the Earth below, and a weak light from the camera's side and from everywhere, which
is not true to life but keeps the unlit side visible. In the Earth's shadow the Sun's light goes out over the 20 s of
the soft edge and the station stays a dim shape. Its own lamps, the Cupola's glow and its shadow on itself are not
shown.

## Visible passes

`nextPass(orbit, lat, lon, from)` finds the next time the station can be seen with the naked eye:

- it is at least 10° above the horizon, seen from sea level on the WGS 84 ellipsoid, without
  refraction;
- the Sun is lower than −6° at the place;
- the station is lit (`sunlit` at least 0.5).

The pass starts and ends where one of these changes, so many passes begin or end high in the sky, at
the edge of the Earth's shadow. The search covers 3 days in steps of 5 s and refines both ends and the
highest elevation to 0.1 s; a pass that starts later is not returned. A pass shorter than 5 s can be
missed. Between the steps it leaves out only times at which no pass is possible: while the Sun cannot
have set far enough, or the station cannot have come near enough.

| Place | Passes from 2026-12-22 14:00 to 12-25 14:00 UTC | Start | End | Highest elevation |
|---|---|---|---|---|
| Prague | 4 | 1.3 s | 1.4 s | 0.18° |
| Sydney | 5 | 3.7 s | 2.6 s | 0.25° |
| Oslo | 5 | 1.3 s | 2.7 s | 0.23° |
| Singapore | none | – | – | – |

The table gives the largest differences from an independent prediction, which finds the same passes: JPL
Horizons' elevations and twilight, NASA's trajectory, and the Earth's shadow as a cone.

**In the info line.** With the info line and the station on, `EarthView` keeps the next pass over the place in
`issPass`, and the line shows it ([settings.md](settings.md#info-line)). `passWatch` decides on each redraw whether to search
again: at first, with new elements, when the place has moved to another 0.01° step, a second after the end
of the pass, 6 hours after a search that found nothing, and when the clock stands before the last search
([pacing.md](pacing.md#info-line)). It waits a second after the end because that instant is refined from inside the
pass, so that a search from it finds the pass's last moment again. Only the live elements are used,
never the fallback orbit.

The line counts in whole minutes. It says "now" from the minute in which the pass starts, and before that
the number of minutes from the minute shown to that one, below 60; so the clock time shown plus the number
is the clock time of the start. A pass found while it is in progress reads "now" too. The line is compared with a real
pass in the sky in [hardware-checklist.md section 33](hardware-checklist.md#33-iss-a-visible-pass).
