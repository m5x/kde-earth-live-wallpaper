# Settings

What each setting of Earth Live does, its default and what it costs. The same settings page appears
in two places:

- on the desktop: right-click the desktop → **Desktop and Wallpaper** → Wallpaper type **Earth
  Live**; changes take effect with **Apply** or **OK**;
- on the lock screen: **System Settings → Screen Locking → Configure Appearance…** → Wallpaper
  type **Earth Live**; changes are kept when you press **Apply**, and **Defaults** restores the
  defaults below.

Desktop and lock screen keep separate settings. The page itself makes no network request; its links and the button
[Open the Releases Page](#map-detail) open in the browser, on a click only. Its
sections, from top to bottom: [Body](#body), [View](#view), [Place](#place), [Motion](#motion),
[Clouds](#clouds), [Display](#display) and [About](#about); each shows what applies to the body
selected in the first.

Files: `package/contents/ui/config.qml` (the page), `package/contents/ui/settings/*.qml` (one file
per section), `package/contents/ui/settingslogic.mjs` (what each control writes),
`package/contents/config/main.xml` (the configuration entries).

## Costs at a glance

Earth Live redraws only when the picture has moved by one pixel, and stops redrawing while the wallpaper is
covered or paused ([pacing.md](pacing.md#pause)). Redraws per minute for each view, motion and screen are computed in
[pacing.md](pacing.md#redraw-interval); for the default (Whole Earth, stay above your place, the space station not in
view) they are 1.46 on a 1920×1080 screen and 2.92 on a 3840×2160 screen by day or with the night sky off. While the
view is dark the night sky's stars set the pace in most views: 9.30 on 1920×1080 and 18.60 on 3840×2160. Over a whole
day at Prague Castle that averages 4.92 and 9.83 redraws per minute (from 6.92 at midsummer to 12.49 at midwinter on
3840×2160), because the view is dark for 44 % of the day on average ([pacing.md](pacing.md#rates-with-the-sky)); these
averages are without the space station. The station, on by default, adds redraws while its marker is in view by day:
over the day from 2026-12-22 12:00 UTC the default view on 3840×2160 averages 14.10 redraws a minute with the station,
against 12.50 without it ([pacing.md](pacing.md#rates-with-the-marker)). During a solar eclipse, for the few hours a
year the Moon's shadow is in frame, the default view on 3840×2160 redraws 5.67 times a minute at the greatest eclipse
of 2024-04-08 instead of 2.92, and 12.1 on average while the shadow of that eclipse was in frame (18.7 for the eclipse
of 2026-08-12), so that the shadow glides by one pixel at a time; at every other time the rates are unchanged
([pacing.md](pacing.md#rates-with-the-eclipse)). Without the station in view, the Earth & Moon view redraws about once
a minute (1.22 to 1.39 times on 3840×2160, once on 2160×3840), and 7.9 to 9.6 times while its camera is over the night
side with the night sky on ([pacing.md](pacing.md#the-earth--moon-view)). Settings that change the cost:

| Setting | Effect on the cost |
|---|---|
| View | Closer views move faster across the screen and redraw more often (on 3840×2160 standing still, by day or with the night sky off: Close-up 17.46 per minute, Horizon 55.95; while dark: Close-up 21.98, Horizon unchanged). Earth & Moon redraws 1.22 to 1.39 times a minute on 3840×2160 and once on 2160×3840 (7.93 to 9.61 and 4.56 to 5.42 while its camera is over the night side with the night sky on), and holds the Moon's map and a small placeholder texture, 2.86 MB of graphics memory ([renderer.md](renderer.md#textures)). |
| ISS Chase, Above the ISS (View) | The ground moves through the picture all the time, so these views redraw many times a second, day and night, with no cap of their own. Computed, ISS Chase redraws 10.2 to 10.9 times a second on 3840×2160, 17.7 to 18.4 on 2160×3840 and 5.1 to 5.5 on 1920×1080; Above the ISS 7.0 to 7.2 on both 4K orientations and 3.5 to 3.6 on 1920×1080 ([pacing.md](pacing.md#the-iss-views)). The night sky adds no redraws there, and "Maximum quality" changes nothing. The station's model holds 23.2 MB of graphics memory in ISS Chase and 9.3 MB in Above the ISS on a 4K screen; the live cloud map is the 8192×4096 one, as in Close-up, unless its switch is off ([renderer.md](renderer.md#textures)). They request the station's orbit whether its switch is on or off ([below](#space-station)). |
| Motion | Orbit redraws far more often than the other two (Whole Earth on 3840×2160: 280.48 per minute by day or with the night sky off, up to the cap of 30 per second while dark). Follow the Sun redraws as often with the night sky as without it: against a camera that follows the Sun the sky barely moves. |
| Orbit speed | Proportional to the speed until the frame-rate cap is reached. |
| Clouds | Live clouds download a map up to eight times a day: about 11.6 MB a day in views up to zoom 1, and 40.0 MB a day in views above it (Side View, Close-up, Horizon, the two ISS views and a fine-tuned zoom above 1), or 11.6 MB there too with **Finest live clouds in close views** off ([clouds.md](clouds.md#requests-and-bytes-per-day)). When several screens show the Earth, one that shows the larger map makes it 40.0 MB for all together. The map holds 11.5 MB of graphics memory per screen, the larger one 45.4 MB, so the switch off saves 33.9 MB per screen in a view above zoom 1; a new map needs as much again until the next redraw ([renderer.md](renderer.md#textures)). One redraw per new map, none for a check that finds nothing new. Each new map is prepared beside the display, in 0.2 s for the smaller and 0.8 s for the larger one on the development computer, and kept in main memory. Built-in clouds download nothing and hold 11.2 MB of graphics memory. |
| Info line | At most one extra redraw per minute ([below](#info-line)). The next visible pass of the ISS adds none: it is searched on your computer in a redraw that is made anyway, 1.4 ms of processor time at the median and at most 5.4 ms (measured on the development computer), 3.3 times a day in Prague ([pacing.md](pacing.md#info-line)). |
| Night sky | On by default. While the view is dark, the turning stars make the default view redraw 9.30 instead of 1.46 times a minute on 1920×1080 and 18.60 instead of 2.92 on 3840×2160; over a day at Prague Castle that averages 4.92 and 9.83. An orbit in Whole Earth redraws at most 30 times per second (computed: 1799.62 per minute on 3840×2160, just under the cap of 1800) while the camera is over the dark side, so a full orbit on 3840×2160 averages at most 972.53 instead of 280.48 per minute; the time each redraw takes to prepare keeps the real rate somewhat lower ([pacing.md](pacing.md#scheduling)). Follow the Sun and Horizon are unchanged. In deep night the Milky Way adds one more pass over the visible sky to each redraw; the graphics memory of the stars and the Milky Way is listed in [renderer.md](renderer.md#textures). By day, while the Moon is in view, its motion sets the pace instead: the default view redraws 13.69 to 20.15 instead of 2.92 times a minute on 3840×2160 (15.79 at 2026-01-06 14:20 UTC over 0° N 0° E), for 2.2 to 4.6 % of the time in January 2026 at 0° N 0° E and Sydney, which adds 0.30 and 0.57 redraws a minute on average; Horizon is unchanged and an orbit by day redraws at most 1564.27 instead of 280.48 times a minute while the Moon is in view. The Moon's map and a small placeholder texture add 2.86 MB of graphics memory once the Moon has been in view. Switched off, the wallpaper redraws as without it ([below](#night-sky)). |
| Auroras | On by default, only while the Earth is shown. No extra redraws of their own: they stand still and change only with a new forecast, one redraw per new forecast (at most 48 a day) and one when a forecast older than half an hour past its time is removed ([pacing.md](pacing.md#auroras)). One request per 30-minute window to NOAA's server: NOAA publishes a new forecast every few minutes, so typically each check downloads about 0.15 MB, 48 requests and 7.39 MB a day; with a failing server at most 245 requests a day plus 5 per return to the Earth, and the largest simulated day 7.54 MB ([aurora-data.md](aurora-data.md#requests-and-bytes-per-day)). The grid picture holds 0.31 MB of graphics memory per screen, 0.62 MB from the commit of a new forecast to the view's next redraw ([renderer.md](renderer.md#textures)). The download, parsing and encoding (about 0.15 s per new forecast on the development computer) run off the GUI thread ([aurora-data.md](aurora-data.md#costs)). |
| Space station | On by default, only while the Earth is shown. Its marker moves in steps of 4 logical pixels while it is in view, so a still camera redraws more often by day: at most about 14 times a minute instead of 2.92 in the default view on 3840×2160, where it is in view for 61 % of the day; over the day from 2026-12-22 12:00 UTC 14.10 instead of 12.50 redraws a minute on average (2160×3840: 14.16 instead of 12.56), Earth & Moon 3.24 instead of 1.25 (1.93 instead of 1.00). By night the stars redraw the default view more often than the marker needs, and an orbit is unchanged. The path adds no redraws ([pacing.md](pacing.md#rates-with-the-marker)). Usually 2 requests a day of about 0.3 kB each to CelesTrak's server, at most 3 answered ones in 24 hours, restarts of Plasma included; a start within 2 hours of the last answer sends none ([iss-data.md](iss-data.md#requests-a-day)). Each answer is written once to a file of less than 1 kB, without a redraw. Switched off, without any cost, and without a request unless an ISS view is chosen. Marker, label and path hold 0.02 MB of graphics memory per screen ([renderer.md](renderer.md#textures)). |
| Full-resolution maps in close views | On by default, without effect until the detail pack is installed: then it costs one look for the pack's folder when the wallpaper starts. With the pack, only in close views of the Earth (zoom above 1.5) and in an orbit of at most 1 °/s: 35.6 MB more graphics memory per screen ([renderer.md](renderer.md#textures)) and as much main memory. One extra redraw per new window of tiles, one more for the first window and two when the tiles go, none while a window stays: staying above your place shows one window, Follow the Sun 6 a day, an orbit in Close-up or Horizon at the default 0.4 °/s 24 an hour, each reading four files from the disk or its cache ([pacing.md](pacing.md#the-detail-window)). No network. ([Below](#map-detail)) |
| Constellations & deep-sky objects | Off by default. No extra redraws: they are laid out in the redraws the night sky makes anyway, at about 2 ms of processor time each (1.75 and 1.80 ms on average, measured on the development computer in night Horizon at 1920×1080); their graphics memory is listed in [renderer.md](renderer.md#textures) ([below](#constellations-and-deep-sky-objects)). |
| Maximum quality | Raises the cap from 30 to 60 redraws per second during camera flights and fast motion; a still camera is unaffected ([below](#maximum-quality)). |
| Body | Only the shown body's maps are held ([renderer.md](renderer.md#textures)). The Moon, Mercury and Venus turn slowly: a still camera redraws once a minute on 3840×2160 in every view but Horizon. The giant planets turn in about 10 to 17 hours, so a still camera redraws more often than over the Earth: Jupiter in Whole Globe 7.1 times a minute and in Close-up 42.2 on 3840×2160, against 2.92 and 17.46 for the Earth ([pacing.md](pacing.md#other-bodies)). |
| The Sun (Body) | No map. Drawn (without the live image, or until it has loaded): it holds only a 0.07 MB placeholder texture of graphics memory, 0.13 MB once a planet without rings or the Moon has been shown or the Earth with Clouds Off, at most 0.20 MB with both; the Sun's placeholder stays after another body or the Earth is selected, until the wallpaper is closed ([renderer.md](renderer.md#textures)), and its slowly seething surface sets the pace with no fixed frame rate: standing still in Whole Earth 6.70 redraws a minute on 1920×1080 and 13.39 on 3840×2160, in Close-up 40.01 and 80.03; every redraw shades the whole screen (Far Out half of it) with two noise lookups per pixel. Orbit redraws as over the Earth (280.48 a minute in Whole Earth on 3840×2160). The night sky adds no redraws: around the Sun it is always day ([pacing.md](pacing.md#the-sun)). |
| Live image of the Sun | On by default, only while the Sun is shown. One small request per check interval to NASA's server; a picture of about 0.2 MB is downloaded only when it has changed. SDO publishes every 30 minutes, so every 30 minutes (the default) 48 checks and about 9.8 MB a day, every hour 24 and 4.9 MB, every 3 hours 8 and 1.6 MB; with a failing server at most 245, 150 or 72 requests a day ([sun-image.md](sun-image.md#requests-and-bytes-per-day)). The picture holds 8.39 MB of graphics memory ([renderer.md](renderer.md#textures)) and stops the surface's redraws: a still camera redraws at the maximum interval plus once per new picture ([pacing.md](pacing.md#the-sun)). Each new picture takes about 20 to 40 ms of the processor on the development computer. |
| As seen from the Earth (another body) | Costs what staying above the place costs on the giant planets and Mars (Jupiter in Whole Globe 7.1 redraws a minute on 3840×2160), once a minute for the Moon, Mercury and Venus outside Horizon ([pacing.md](pacing.md#other-bodies)). |
| Band animation (Jupiter, Saturn) | Off by default and then without any cost. On, the wallpaper redraws whenever the bands have moved by one pixel: Jupiter in Whole Globe 61.2 instead of 7.1 times a minute on 3840×2160, in Close-up 365.5 instead of 42.2; Saturn 11.0 instead of 3.3 and 66.0 instead of 19.7, and each redraw reads the map twice per pixel ([pacing.md](pacing.md#band-term), [below](#band-animation)). |

Changing a view, a fine-tuning value, the place or the motion makes the camera fly to the new
position; during the flight the wallpaper redraws at up to 30 frames per second (60 with maximum
quality) for a few seconds ([camera.md](camera.md#camera-flights)).

## Body

| Control | Entry | Default |
|---|---|---|
| Body: Sun, Mercury, Venus, Earth, Moon, Mars, Jupiter, Saturn, Uranus, Neptune | `Body` | Earth |

What the wallpaper shows: the Earth, the Moon, one of the seven planets or the Sun, in Earth Now's
order with the Moon after the Earth ([renderer.md](renderer.md#other-bodies),
[renderer.md](renderer.md#the-sun), [camera.md](camera.md#views-for-another-body),
[camera.md](camera.md#views-for-the-sun)).
Selecting a body writes only `Body`: the Earth's place, each body's last place, the motion and every
other setting are kept, so switching back restores them. Only the shown body's maps are loaded; on a
switch the old maps are released before the new ones load, and the picture changes without a camera
flight. The radio buttons wrap onto a second row on a narrow page; **Tab** moves between them and
**Space** selects one, as with the view buttons.

With another body the other sections change:

- **View:** the built-in views apply to the body; Whole Earth reads **Whole Globe** and the Side View's
  row **Globe position:**. The two ISS views and the Earth & Moon view are hidden (a stored one shows as Whole
  Globe, which the wallpaper then shows).
- **Place:** the body's named places and coordinates; no city search, quick places or default place
  ([below](#place)).
- **Motion:** stay above the place, orbit, follow the Sun and **As seen from the Earth**
  ([below](#motion)).
- **Clouds:** disabled, with the note "Clouds are shown on the Earth only." ([below](#clouds)).
- **Display:** the info line, the night sky, the constellations and maximum quality as for the Earth,
  and for Jupiter and Saturn the band animation ([below](#band-animation)); the auroras and the space station
  are the Earth's and are hidden.
- **About:** unchanged; the credits cover every body.

With the Sun the sections change in the same way, except:

- **Place:** only the note "The Sun looks the same from every side, so it has no places." The camera
  stands in front of the Sun's single place.
- **Motion:** only stay above the place and orbit, with the Sun's help texts ([below](#motion)).
- **Display:** the info line's help names the Sun's items; there is no band animation; the [live
  image](#live-image-of-the-sun) switch and its check interval are shown.

## View

| Control | Entry | Default |
|---|---|---|
| View: Whole Earth, Close-up, Horizon, Side View, Far Out, ISS Chase, Above the ISS, Earth & Moon | `View` | Whole Earth |
| Earth position: Left, Right (Side View only) | `SideViewLeft` | Right |
| Fine-tuning sliders: Zoom, Pitch, Heading, Rotation, Field of view, Horizontal, Vertical | `Zoom`, `Pitch`, `Heading`, `Tilt`, `Fov`, `ShiftX`, `ShiftY` | the view's own values |
| Reset to View | `FineTuned` | — |

The first five views and their camera values are described in [renderer.md](renderer.md#camera); the other three
place their own cameras (below). The sliders always show the camera the wallpaper uses. Moving one fine-tunes
the selected view: the first move copies the view's seven values and switches fine-tuning on (`FineTuned`), so
the other sliders keep their positions; **Reset to View** switches it off again, and selecting a view does too.
The zoom slider is logarithmic (0.15× to 8×); the ranges are those of
[camera.md](camera.md#configuration-entries).

**ISS Chase** and **Above the ISS** fly with the International Space Station
([camera.md](camera.md#the-iss-views)). ISS Chase flies behind the station along its real orbit with the horizon
ahead; Above the ISS floats high above it and follows it around the Earth. Both show the station as a 3D model,
much enlarged, with its solar arrays towards the Sun, and neither shows the marker; Above the ISS also shows the
station's path while **Show its orbit** is on ([below](#space-station)). The help under each radio button says how often
the view redraws. The views place their own camera: the fine-tuning sliders and **Reset to View** are disabled
with the note "The ISS views place their own camera; fine-tuning does not apply to them.", the [motion](#motion)'s
controls are disabled, and the [place](#place) does not move the camera. The stored values are kept and apply again
in the other views. Switching into, out of or between the views is a cut. They need the station's orbit, so they
request it whether **Show the ISS** is on or off. Without a network and on the lock screen they fly the last orbit loaded
([below](#space-station)); without an orbit from the last 14 days the station flies a typical orbit, not its live position.

**Earth & Moon** shows the Earth and the Moon side by side from far out, both as they are now: the
Moon at its true size, distance, phase and orientation, in landscape and portrait with north up
([camera.md](camera.md#the-earth--moon-view)). The view places its own camera, so fine-tuning does
not apply to it: the sliders and **Reset to View** are disabled (they show the Whole Earth values),
and the note above them reads "The Earth & Moon view places its own camera; fine-tuning does not
apply to it." Stored fine-tuning values are kept and apply again when another view is selected.
Switching into or out of the view is a cut, without a camera flight.

With another body (the [Body](#body) section) the views apply to that body, with the zoom halved for
Saturn so that its rings fit ([camera.md](camera.md#views-for-another-body)). **Whole Earth** reads
**Whole Globe** and **Earth position:** reads **Globe position:**; the ISS views and the Earth & Moon view are not
offered, and a stored one shows as Whole Globe. The sliders and **Reset to View** work
as for the Earth; a slider moved while such a stored view shows as Whole Globe fine-tunes
Whole Globe.

## Place

| Control | Entry | Default |
|---|---|---|
| Active place | — | shows the place in use |
| Use the Default Place | `PlaceChosen` | — |
| Search | `PlaceChosen`, `PlaceName`, `PlaceLatitude`, `PlaceLongitude` | — |
| Quick places | the same | — |
| Latitude, Longitude, Use These Coordinates | the same | — |

With no place chosen (the default), the place is derived from the system without network or location
service: the most populous city of the system's time zone, else of its region, else Prague Castle
([place.md](place.md#default-place)). The active-place line says which source applies. Choosing a
place (by search, quick place or coordinates) sets it; **Use the Default Place** returns to the
derived one.

- **Search** finds cities of the bundled city list (27 626 cities, GeoNames) as you type, ignoring
  case and accents, by their English or main name and, for cities of at least 55 000 inhabitants,
  also by their local names in Latin script (`Praha`, `München`, `Wien`); at most eight results
  with country and coordinates, each under the city's main name. **Down** moves into the
  results, **Up**/**Down** move between them, **Return** chooses, **Escape** clears the search.
- **Quick places** are the eight regions of [decisions.md](decisions.md#your-place).
- **Latitude** and **Longitude** take numbers in your number format (decimal comma or point as your
  system uses); latitude −90 to 90 (north positive), longitude −180 to 180 (east positive). The
  button is available only when both are valid; otherwise a message names the invalid field.

In the Earth & Moon view the section says "The Earth & Moon view places its own camera: the place
does not move it." Its controls stay available: the place still names the info line's place and
moves the camera again in the other views. So do they in ISS Chase and Above the ISS, where the section says "The
ISS views place their own camera: the place does not move it."

**Another body.** With the Moon or a planet selected in the [Body](#body) section the section offers
that body's places instead of the Earth's:

| Control | Entry | Default |
|---|---|---|
| Active place | — | the body's place in use, with its name and coordinates |
| Places: the body's named places (for Mars: Valles Marineris, Olympus Mons, Jezero Crater, Gale Crater, North Pole) | `BodyPlaces` | the body's first place |
| Latitude, Longitude, Use These Coordinates | `BodyPlaces` | — |

The places are Earth Now's, listed per body in [place.md](place.md#places-on-other-bodies); the first
of each body is its default. The coordinates are validated as for the Earth and are planetocentric
(east positive). The city search, the quick places and **Use the Default Place** are the Earth's and
are hidden; the Earth's place stays stored and is shown again with the Earth. Each body keeps its last
place: choosing Olympus Mons on Mars, switching to the Earth and back shows Olympus Mons again.

The city list (`package/contents/data/cities.mjs`, 999 534 bytes) is imported only by the Place
section, so it is loaded only when the page opens, never by the wallpaper. The search index is built
on the first query and released with the page. The parsed module itself stays in the engine of the
process that showed the page (plasmashell or System Settings) after the page closes: Qt keeps every
loaded ES module in the engine's compilation-unit table and removes units nothing else references
only in `QQmlEngine::trimComponentCache()` or `clearComponentCache()`, or with the engine
(qtdeclarative `src/qml/jsruntime/qv4engine.cpp`: `ExecutionEngine::moduleForUrl`,
`trimCompilationUnits`; `src/qml/qml/qqmlengine.cpp`: `QQmlEngine::trimComponentCache`).

## Motion

| Control | Entry | Default |
|---|---|---|
| Camera: Stay above your place, Orbit, Follow the Sun | `Motion` | Stay above your place |
| Speed (Orbit only) | `OrbitSpeed` | 0.4° per second (15 min per orbit) |
| Direction: Eastward, Westward (Orbit only) | `OrbitSpeed` (its sign) | Eastward |

- **Stay above your place:** the camera stays above your place – watch day turn into night there,
  live. The cheapest mode.
- **Orbit:** the camera slowly circles the Earth – day and night stay true to the real time. The
  speed slider is logarithmic from 0.02° to 3° per second and shows minutes per orbit.
- **Follow the Sun:** the line between day and night stays in view while the Earth turns beneath it
  in real time. Costs about the same as staying above your place.

**Another body.** With the Moon or a planet the radios read as Earth Now's for a body, and a fourth
motion is offered (`Motion` `fromEarth`):

- **Stay above the place:** the camera stays above the chosen place – watch the sun move across its
  sky.
- **Orbit:** the camera slowly circles it – day and night are exactly where they are right now.
- **Follow the Sun:** the line between day and night stays in view while it turns beneath it in real
  time.
- **As seen from the Earth:** shows it exactly as it looks from the Earth right now – with its real
  phase. The camera stands over the point of the body facing the Earth, with the time its light takes
  to reach the Earth taken into account ([camera.md](camera.md#as-seen-from-the-earth)); the place
  does not move the camera in this motion. It costs what staying above the place costs on the giant
  planets and Mars ([costs](#costs-at-a-glance)).

The light's travel time enters only "As seen from the Earth"; the other motions show the body as it
is at the moment. With the Earth, a stored "As seen from the Earth" acts as **Stay above your place**
and the radio is hidden; the choice is kept and returns with a body.

**The Sun.** With the Sun only two motions are offered:

- **Stay above the place:** the camera stands still in front of the Sun – its surface seethes slowly.
- **Orbit:** the camera slowly circles the Sun, with the speed and direction as above.

Follow the Sun and As seen from the Earth are hidden; a stored one acts as **Stay above the place**
and is kept for the other bodies. Standing still, the slowly seething surface sets the pace
([costs](#costs-at-a-glance)).

In the Earth & Moon view the section says "The Earth & Moon view places its own camera: the motion
does not move it." Its controls stay available and apply again in the other views.

In ISS Chase and Above the ISS, unlike in Earth & Moon, the motions, the speed and the direction are disabled; they
keep showing the stored choice, which applies again in the other views. The section says "The ISS views place
their own camera: the motion does not move it."

## Clouds

| Control | Entry | Default |
|---|---|---|
| Clouds: Live, Built-in, Off | `Clouds` | Live |
| Cloud detail: Finest live clouds in close views | `FineClouds` | on |

- **Live:** today's clouds from [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps)
  (CC0 1.0), made from EUMETSAT satellite data. Live clouds contact `clouds.matteason.co.uk` once in
  three hours to check for a new cloud map and download it; requests, bytes and the back-off are in
  [clouds.md](clouds.md). The built-in map is shown until a live map has loaded.
- **Built-in:** a fixed cloud map shipped with the wallpaper; no network.
- **Off:** no clouds.

**Finest live clouds in close views:** the live clouds come as a map of 4096×2048 and one of 8192×4096 texels. Switched on, the views
above zoom 1 (Side View, Close-up, Horizon, the two ISS views, and every view fine-tuned to a zoom above 1) download and show
the larger one, about 5 MB instead of 1.5 MB for each new map, and the other views the smaller one. Switched off, every view shows
the smaller one. After a change the clouds shown stay until the next picture is ready: switched off, the wallpaper shows the larger map it
holds at half its size and downloads the smaller one with its next check; switched on in such a view, it asks for
the larger one at once, unless it still holds it from an earlier check. The larger map held is shown at once when it is not older than the
clouds shown; otherwise the newer, smaller one stays until the larger map's next check, for up to most of a three-hour window
([clouds.md](clouds.md#the-switch-of-the-finest-map)).

The switch can be used only with **Live** and while the Earth is selected in the [Body](#body) section. Otherwise it is greyed out and keeps
showing the stored choice. With several screens each has its own switch. A screen with the switch off never causes the larger
download; while another screen needs the larger map, only that one is downloaded, and the screen with the switch off shows it at half its size. The
lock screen has the switch too, but always shows the built-in clouds (below), so it changes nothing there.

The section always shows the notice the live maps require, **Contains modified EUMETSAT data**, with
their source credit, whichever mode is selected. Clouds are drawn on the Earth only: with another
body (the [Body](#body) section) the three radios and the switch are disabled and keep showing the stored choice,
the note "Clouds are shown on the Earth only." appears, and the notice and the credit stay. The lock screen blocks network access for the
wallpaper (kscreenlocker's greeter refuses every network request), so there the live mode shows the
built-in clouds. What the larger map costs on real hardware is measured by the [cloud scenarios](measurement.md#cloud-scenarios) of measurement.md;
its look, graphics memory and stalls, the request, the lock screen and two screens are checked in
[section 46](hardware-checklist.md#46-sharper-live-clouds) of the hardware checklist.

## Display

### Info line

| Control | Entry | Default |
|---|---|---|
| Show the info line | `InfoLine` | off |

A line of text at the bottom left of the wallpaper, as in Earth Now: your place, the date and time to
the minute, where the Sun is overhead, "Live clouds" while a live cloud map is shown, "Solar
eclipse in progress" while the Moon's shadow falls anywhere on the Earth, and "Lunar eclipse in
progress" while the Earth's dark shadow touches the Moon, for example
`Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.0° N, 29.4° W`. The solar notice shows from the
first partial eclipse anywhere on the Earth to the last, also when the shadow is on the far side of
the globe; the lunar notice from the umbra's first contact with the Moon to its last (for the total
lunar eclipse of 2025-03-14 from 05:10 to 08:49 UT; NASA gives 05:09:33 and 08:47:48), in every view,
also when the Moon is not in view. Both appear and disappear on the minute. Dates and numbers follow your
system's formats. On a narrow screen the line wraps upwards instead of being cut off.

The line starts 32 px from the left and ends 28 px above the bottom of the area that Plasma's panels leave free. Without
a panel at the left or the bottom, and on the lock screen, that is the edge of the screen. The line moves at once when a
panel is added, removed, moved or resized and when the screen's size or orientation changes. Which panels count is
Plasma's own rule for the desktop's icons:

- a floating panel counts with the gap around it, and a panel shorter than its edge counts along the whole edge;
- a panel with the visibility "Dodge windows" counts also while it is hidden;
- a panel with the visibility "Auto hide" does not count: the line stays at the edge of the screen, and the panel covers
  it while it is shown.

While the [space station](#space-station) is on, the line also tells when it can next be seen from your place with
the naked eye and how high it climbs over the horizon, after "Live clouds", for example
`ISS visible from Prague: in 5 min, up to 66° high`; for a place without a name it says "from your place". The
time is

- "now" from the minute in which the pass starts until it ends;
- "in 5 min" when it starts in less than an hour: the minute shown plus this number is the minute of the start;
- the time, `04:54`, later on the same day;
- the weekday and the time, `Wed 04:54`, on another day.

Nothing is shown when there is no visible pass in the next 3 days, while the station's orbit is not known or
more than 14 days old, and with another body. The lock screen knows the orbit the desktop loaded last
([below](#space-station)).
[iss.md](iss.md#visible-passes) says what counts as visible. Your place is used only on your computer. In
[ISS Chase and Above the ISS](#view) the line says "ISS: not the live position" while the station flies a
typical orbit because its real one is not known.

With another body (the [Body](#body) section) the line shows what applies to it, as in Earth Now: the
body's name, the date and time, where the Sun is overhead on the body and its distance from the Earth,
in km below 0.02 AU (only the Moon) and otherwise in AU with two decimals, for example
`Jupiter  ·  15 01 2026 12:00  ·  Sun overhead at 1.4° N, 20.9° W  ·  4.23 AU from the Earth`; for
the Moon the lunar-eclipse notice too. No place name, no live-clouds note and no solar-eclipse notice.
In "As seen from the Earth" the sub-solar point and the distance are those of the light reaching the
Earth now, as the picture shows them. In that motion, while the body stands almost exactly between
the Earth and the Sun (less than 6 % of its disc lit: Venus and Mercury near inferior conjunction, the
Moon around new Moon), the line adds "almost exactly between the Earth and the Sun – we see its night
side (… % lit)" after the distance, as in Earth Now, for example
`Venus  ·  24 10 2026 14:00  ·  Sun overhead at 1.2° N, 155.5° E  ·  0.27 AU from the Earth  ·  almost exactly between the Earth and the Sun – we see its night side (0.6 % lit)`
(2026-10-24 14:00 UTC). The note appears and disappears on the minute; the picture then brightens
the night side of Venus and Mercury slightly so the planet's silhouette stays visible
([renderer.md](renderer.md#other-bodies)). With the Sun the line shows its name, the date and time and its
distance from the Earth, between 0.98 AU in early January and 1.02 AU in early July, for example
`Sun  ·  20 03 2026 14:05  ·  1.00 AU from the Earth` (Earth Now shows a constant 1.00 AU); no
sub-solar point and no eclipse notice. While NASA's [live image](#live-image-of-the-sun) is shown the
name reads `Sun (live image: NASA SDO)`, as in Earth Now.

Cost: the line changes once a minute, on the minute, in the same frame as a redraw of the globe, so
a still camera redraws at least once a minute and at every minute boundary: by day or with the night
sky off, 2 instead of 1.46 redraws per minute on a 1920×1080 screen, 3 instead of 2.92 on a
3840×2160 screen ([pacing.md](pacing.md#info-line)). The eclipse notices and the space station's texts add no
redraw. While the line is off, or the wallpaper is covered or paused, it
costs nothing: no timer runs for it and it is not even loaded.

### Night sky

| Control | Entry | Default |
|---|---|---|
| Night sky: Show the stars, the Milky Way, the Moon and the planets | `NightSky` | on |

The 9096 stars of the Yale Bright Star Catalogue around the Earth, at their true places for the date and each in its colour,
turning with the real sky; few show by day and all of them by night. In deep night the Milky Way
shows behind them ([renderer.md](renderer.md#night-sky)). The Moon shows where it stands as seen from
the wallpaper's viewpoint, by day too, with its true phase and its face turned the right way, and the
Earth hides it as it sets behind the globe; Mercury, Venus, Mars, Jupiter, Saturn, Uranus and Neptune
show as points as bright as stars of their brightness ([renderer.md](renderer.md#the-moon-and-the-planets)).

Cost: while the view is dark the moving stars set the pace, so a still camera redraws more often:
9.30 instead of 1.46 times a minute on a 1920×1080 screen and 18.60 instead of 2.92 on a 3840×2160
screen in the default view ([costs](#costs-at-a-glance)). By day, while the Moon is in view, the
moving Moon makes a still camera redraw more often too: the default view 13.69 to 20.15 instead of
2.92 times a minute on 3840×2160 ([pacing.md](pacing.md#the-moons-day-term)); without the Moon in
view by day it costs no extra redraw. Switched off, nothing of the night sky is loaded and the
wallpaper draws and redraws exactly as without it.

### Auroras

| Control | Entry | Default |
|---|---|---|
| Auroras: Show auroras (live from NOAA) (the Earth only) | `Auroras` | on |

Northern and southern lights on the Earth's night side, where NOAA's OVATION 30-minute aurora
forecast expects them, and none where NOAA sees none; they stand still and change only with a new
forecast ([renderer.md](renderer.md#auroras)). The wallpaper loads the forecast from NOAA's Space
Weather Prediction Center (`services.swpc.noaa.gov`) once per 30-minute window while the Earth is
shown, the Earth & Moon view included. The switch is shown only while the Earth is selected in the
[Body](#body) section; for every other body and the Sun it is hidden, nothing is requested and no
forecast is held, and it keeps its value while hidden. Without a network and on the lock screen (which
refuses such requests) no auroras are shown, with no error message; a forecast older than half an
hour past its Forecast Time is removed, so no auroras are shown until a newer one has loaded. What is
sent, when and how often: [README](../README.md#network-and-privacy),
[aurora-data.md](aurora-data.md).

Cost: see [Costs at a glance](#costs-at-a-glance). Off, or with another body shown, nothing is
requested, no forecast is held and the wallpaper draws and redraws as without them. Their cost on real hardware is measured by
the [aurora scenarios](measurement.md#aurora-scenarios) of measurement.md; their redraws, graphics
memory, requests, the lock screen and their look are checked in sections
[20](hardware-checklist.md#20-auroras-no-added-redraws) to
[25](hardware-checklist.md#25-auroras-the-look-on-the-4k-screens) of the hardware checklist.

### Space station

| Control | Entry | Default |
|---|---|---|
| Space station: Show the ISS (live position) (the Earth only) | `Iss` | on |
| Show its orbit (the Earth only) | `IssPath` | on |

A small marker with the label "ISS" where the International Space Station is right now, and its path over the turning
Earth from 45 minutes back to 95 minutes ahead ([renderer.md](renderer.md#the-space-stations-marker-label-and-path)).
**Show the ISS** and **Show its orbit** are both on by default, so a new install shows marker, label and path together.
The position is computed on your computer from the station's current orbit. While the station is on, or an [ISS
view](#view) is chosen, the wallpaper loads that orbit from CelesTrak (`celestrak.org`) when it is first needed and then about
twice a day while the Earth is shown, the Earth & Moon view included. A new install does so without any action of
yours. The last orbit is kept in a small file, `~/.local/state/io.github.m5x.earthlive/iss.ini`
([iss-data.md](iss-data.md#the-record)): after a restart of Plasma the station is there at once, and a start within 2 hours
of the last answer sends no request. The file stays when the station is switched off. The marker is shown while the station is in view: not behind the globe and not outside the
picture. Without a network and on the lock screen (which refuses such requests) it is shown from the last orbit loaded,
for up to 14 days; without one no marker and no path are shown, with no error message. With the [info line](#info-line) on, it also tells when the
station can next be seen from your place.

**Show its orbit** switches the path alone. It can be used while the station is on or an [ISS view](#view) is chosen, because
Above the ISS draws the path whatever the station's switch says; otherwise it is greyed out and
keeps showing its value. Both switches are shown only while the Earth is selected in the [Body](#body) section; for
every other body and the Sun they are hidden, nothing is requested, and they keep their values while hidden.

**To stop the requests** to CelesTrak, switch **Show the ISS** off and choose no ISS view, or show another body. What is sent,
when and how often: [README](../README.md#network-and-privacy), [iss-data.md](iss-data.md).

Cost: see [Costs at a glance](#costs-at-a-glance). Off, or with another body shown, the wallpaper draws and redraws as
without the station. What the station and the two ISS views cost on real hardware is measured by the [ISS
scenarios](measurement.md#iss-scenarios) of measurement.md; their picture, redraws, power, graphics memory, the lock
screen, the request to CelesTrak, a visible pass and their look are checked in sections
[26](hardware-checklist.md#26-iss-the-stations-mesh-on-amd-and-nvidia) to
[35](hardware-checklist.md#35-iss-the-look-on-the-4k-screens) of the hardware checklist.

### Map detail

| Control | Entry | Default |
|---|---|---|
| Map detail: Show full-resolution maps in close views (the Earth only) | `DetailTiles` | on |

In close views of the Earth the ground in view is drawn from NASA's full-resolution day and night maps instead of the 8K maps
that come with the wallpaper ([renderer.md](renderer.md#the-detail-window)). The Sun is reflected on seas, lakes and rivers with banks as
sharp as that ground, and narrow rivers, pale on the 8K maps, shine almost as brightly as wide ones. The maps are in the optional detail pack, which
is installed on its own ([README](../README.md#the-detail-pack-optional)); without it the switch has no effect.

Tiles of these maps are drawn in Close-up, Horizon and every view fine-tuned to a zoom above 1.5, but not in the
Earth & Moon view and the two ISS views. In an orbit they are drawn at up to 1 °/s in either direction; faster orbits show the 8K maps.
Until the tiles of a new place have loaded, the 8K maps show there.

The switch is shown only while the Earth is selected in the [Body](#body) section and keeps its value while hidden. It can be used
whatever the pack's state. The text below it tells that state:

| Detail pack | Wallpaper, with the switch on | System journal | Settings page |
|---|---|---|---|
| not installed | 8K maps | nothing | the pack's size and that it is not installed; the button **Open the Releases Page** |
| installed | full-resolution maps in close views | nothing | that it is installed, and the graphics memory it uses |
| incomplete: some of its 36 files are missing | 8K maps | one warning | how many files are there, and to install it again |
| damaged: a file cannot be read | 8K maps | one warning, beside Qt's own lines about the file | that it is installed: the page counts the files and does not read them |
| of another format, for another version of the wallpaper | 8K maps | nothing | to install the matching one |
| its folder cannot be read | 8K maps | one warning, which names the folder | that the folder cannot be read and close views show the 8K maps |
| removed while in use | the ground on screen stays full-resolution, the next window shows the 8K maps | nothing | not installed, as soon as the page looks again |

The pack may lie at any path, also one with `#`, `?` or `%` in it.

If the maps stay soft in close views although the page says that the pack is installed, look for the warning, which begins with
`DetailTiles:`, in the journal and install the pack again.

**When the wallpaper looks for the pack:** when it starts and when the switch goes from off to on; never while it is off.
So a pack installed, repaired or upgraded while the wallpaper runs is used after the switch has been switched off and on
again, each time with **Apply**, or after a restart of Plasma, and on the lock screen at the next lock. The user's folder
(`~/.local/share/kpackage/generic/io.github.m5x.earthlive.detail`) comes before the system's folders (`XDG_DATA_DIRS`): an
incomplete pack there hides a complete one in the system.

**When the page looks for it:** when the switch comes into view, when it is used, and when the window becomes active again,
for example after the pack was installed in a terminal. Both only look at local files: nothing is
downloaded. The button opens the project's Releases page on GitHub in the browser. Without the QML module
`Qt.labs.folderlistmodel` neither can count the files: the wallpaper logs one warning and shows the 8K maps, and the page
says "installed" for every pack with a folder of tiles.

**Lock screen:** the same switch with the same default, and the same behaviour. The lock screen's process holds tiles of
its own while it is shown.

Cost: see [Costs at a glance](#costs-at-a-glance). What it costs on real hardware is measured by the [detail
scenarios](measurement.md#detail-scenarios) of measurement.md; the look, the graphics memory, the loading, the lock screen,
NixOS and the button are checked in sections
[40](hardware-checklist.md#40-detail-tiles-the-look-on-the-4k-screens) to
[45](hardware-checklist.md#45-detail-tiles-the-releases-button) of the hardware checklist.

### Constellations and deep-sky objects

| Control | Entry | Default |
|---|---|---|
| Constellations: Show constellations & deep-sky objects | `SkyLabels` | off |

The constellation figures with their names, nebulae, star clusters and galaxies marked with
their symbols and names, and the names of the Moon and the planets, over the stars; a body that is
not drawn has no name, and the bodies' names win where texts would overlap; over the day side they
fade
([renderer.md](renderer.md#constellations-and-deep-sky-objects)). The switch is unavailable while the
night sky is off, and keeps its value: switching the night sky off does not change it, and switching
the night sky on again brings the constellations back as they were.

Cost: no extra redraws, about 2 ms of processor time per redraw while the night sky is shown
([costs](#costs-at-a-glance)). Off, nothing of them is loaded, drawn or computed.

### Maximum quality

| Control | Entry | Default |
|---|---|---|
| 60 frames per second during motion | `MaximumQuality` | off |

Up to 60 frames per second instead of 30 while the camera flies to a new view or place, or moves
faster than 30 one-pixel steps per second (a fast orbit, or an orbit in a close view: Horizon orbiting
at the default speed on a 3840×2160 screen draws at most 3600 instead of 1800 frames per minute; the time each
redraw takes to prepare keeps the real rate somewhat lower, [pacing.md](pacing.md#scheduling)). Uses more
power while that motion lasts. A still camera and slow motion are not affected.

### Band animation

| Control | Entry | Default |
|---|---|---|
| Bands: Let the cloud bands flow (Jupiter and Saturn only) | `BandAnimation` | off |

The cloud bands of Jupiter and Saturn flow slowly against each other and Jupiter's Great Red Spot
turns, as in Earth Now ([renderer.md](renderer.md#the-band-flow)). The switch is shown only while
Jupiter or Saturn is selected in the [Body](#body) section; for every other body it is hidden and has
no effect, and it keeps its value while hidden.

Cost: the wallpaper redraws whenever the bands have moved by one pixel, with no fixed frame rate:
Jupiter in Whole Globe 61.2 instead of 7.1 times a minute on 3840×2160, in Close-up 365.5 instead of
42.2; Saturn 11.0 instead of 3.3 and 66.0 instead of 19.7 ([pacing.md](pacing.md#band-term)). Each
redraw reads Jupiter's or Saturn's map twice per pixel instead of once. Off, it costs nothing: the
bands stand still and the redraws are those of the body alone. Paused or covered, they cause no redraw.

### Live image of the Sun

| Control | Entry | Default |
|---|---|---|
| Live image: Show NASA's latest picture of the Sun (the Sun only) | `SunLiveImage` | on |
| Check for a new picture: every 30 minutes, every hour, every 3 hours (the Sun only) | `SunCheckInterval` (minutes: 30, 60, 180) | every 30 minutes |

With the Sun selected in the [Body](#body) section, the wallpaper shows NASA's newest picture of the
Sun's visible surface from the Solar Dynamics Observatory (`sdo.gsfc.nasa.gov`) instead of the drawn
disc, with its sunspots where they are; the glow around it stays drawn. It asks the server once per
check interval whether there is a newer picture; when nothing changed the server answers "unchanged"
and nothing is downloaded. Until the first picture has loaded, after a failure, without a network and
on the lock screen (which refuses such requests), the drawn Sun is shown, with no error message. Both
controls are shown only while the Sun is selected and keep their values while hidden; the interval
can be changed only while the switch is on, and a stored interval other than 30, 60 or 180 minutes
acts as 30. What is sent, when and how often: [README](../README.md#network-and-privacy),
[sun-image.md](sun-image.md).

Cost: see [Costs at a glance](#costs-at-a-glance). Off, or with another body shown, nothing is
requested and no picture is held.

## About

The credits (Earth Now by Henning Sobota, NASA's day and night imagery, the water map from NASA's
land-water mask MOD44W of 2004 through NASA's Global Imagery Browse Services (GIBS), three.js textures for the
relief and the built-in clouds, the night sky's data: the
Yale Bright Star Catalogue, the NASA/Goddard Milky Way map with Gaia DR2 and d3-celestial, GeoNames,
the Moon and planet maps from Solar System Scope under CC BY 4.0, NASA's live image of the Sun: "Sun: Courtesy
of NASA/SDO and the AIA, EVE, and HMI science teams.", NOAA's aurora forecast: "Aurora forecast:
NOAA SWPC (NOAA Space Weather Prediction Center), public domain.", and the space station: "ISS orbit: CelesTrak
(T. S. Kelso). ISS model: NASA, reduced."), the "not affiliated" statement and the
licence, as in [`CREDITS.md`](../CREDITS.md), with links that open in the browser when clicked.

| Control | Entry | Default |
|---|---|---|
| Frame counter: Log frames per minute to the system journal | `DebugFrameCounter` | off |

The frame counter writes one line per minute to the journal for measuring the cost
([pacing.md](pacing.md#frame-counter), [measurement.md](measurement.md)); it costs nothing while off.

## Entries without a control of their own

- `FineTuned` is written by the fine-tuning sliders (on), **Reset to View** and the view buttons (off).
- `PlaceChosen` is written by the search, the quick places and the coordinates (on) and by **Use the
  Default Place** (off); `PlaceName`, `PlaceLatitude` and `PlaceLongitude` are written together with
  it.
- `BodyPlaces` (the last place of each body other than the Earth, as JSON;
  [place.md](place.md#places-on-other-bodies)) is written by the body's place buttons and its
  coordinates while another body is shown, never by selecting a body.

Every entry of `main.xml` has a property on the page, and the page offers nothing the wallpaper does
not read. The About section's credit line names the Moon and planet maps (Solar System Scope, CC BY
4.0, modified).

## Languages

The page, the info line and the night sky's names are in English (the constellation names in Latin);
every text is translatable without code changes: the page's texts, the night-sky switches and the sky
and Moon map credits, the constellation names, the deep-sky objects' common names, the names of
the Moon and the planets, the bodies' names (the Sun's too) on the Body section and in the info line, and the named
places of the other bodies (`BodyNames.qml`); designations such as M57 stay as they are
([development.md](development.md#translations)).
