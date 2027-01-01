# Renderer

Earth Live draws the Earth and its atmosphere with one fragment shader, `shaders/earth.frag`, on one
`ShaderEffect` in `package/contents/ui/EarthView.qml`. The [night sky](#night-sky) is drawn by further
`ShaderEffect` items over the whole view (`NightSky.qml`, `MilkyWay.qml`, `StarField.qml`), which add
the Milky Way and the stars to the picture, and, while the constellations are on, `SkyLabels.qml`
draws the [constellation figures, names and deep-sky objects](#constellations-and-deep-sky-objects)
over them with one more `ShaderEffect` and Qt Quick `Text` and `Shape` items. All camera math is in
`package/contents/ui/camera.mjs`; the Sun's position comes from `package/contents/ui/astronomy.mjs`.
The design, the shading and the camera are ported from Earth Now
(`reference/earth-now/web/index.html`: the fragment shaders of the Earth material, the cloud material
and the atmosphere material, `latLonToVec`, `updateCamera`; `reference/earth-now/app/main.swift`:
`ViewPreset.builtins`), with one deliberate difference: the [orientation rule](#orientation-rule).

The renderer draws the day map with diffuse sunlight and relief from the normal map, the cloud
shadows, the sun glint on the oceans, the soft day/night transition with the twilight tint, the dark
night side with the city lights, the atmospheric rim haze on the lit side, the
[cloud layer](#clouds) over the surface, and the [atmosphere glow](#atmosphere) around the globe.
During a solar eclipse the Moon's umbra and penumbra darken the surface and the cloud shell
([Solar eclipse](#solar-eclipse)); outside one a uniform flag skips the term. With the auroras on
and a fresh forecast committed, NOAA's aurora forecast lights the night side around the geomagnetic
poles ([Auroras](#auroras)); otherwise a uniform flag skips that term too. With the detail tiles switched on and their
folder given, close views draw the ground in view from tiles of full-resolution maps over the 8K maps
([The detail window](#the-detail-window)); the wallpaper does not switch them on. Where the cloud map comes from (live, bundled or none) is described in
[clouds.md](clouds.md). With another body shown instead of the Earth (the Moon or a planet,
`EarthView.body`), `earth.frag`'s item is hidden and the body shader `shaders/body.frag` draws that
body on its own item ([Other bodies](#other-bodies)).

## Single pass

`EarthView` is an `Item` with these children:

- a black opaque `Rectangle` filling the item (the background);
- two invisible `Image`s, texture sources, each with `asynchronous: true`:
  `objectName: "dayMapImage"` (`contents/textures/day.ktx`) and `"nightMapImage"`
  (`contents/textures/night-linear.ktx`), both `mipmap: false`, because a [packed pyramid](#textures) carries its
  levels itself. A map whose file does not end in `.ktx` is an ordinary picture of the map with `mipmap: true` (the tests'
  fixtures); the ending of the `Image`'s own `source` decides. The globe is shown by the first scheduler update
  that finds all maps loaded, so a map that arrives while the view is paused shows with the resume's update
  ([pacing.md](pacing.md#pause));
- `ReliefMap`, the relief and water map in two sizes, with two invisible `Image`s (`asynchronous: true`, `cache: false`, `mipmap` as
  above): `"normalSpecularImage"`, the fine picture `contents/textures/relief-water.ktx`, and `"coarseReliefImage"`, the small one
  `contents/textures/relief-water-coarse.ktx`, which is held in place of the fine one beside detail tiles
  ([The detail window](#the-detail-window)). One of them is the sampler's source. A never-loaded `Image` takes it while neither is
  held, because an `Image` without a window cannot be a texture, and a picture that loads while the other is drawn is outside
  the window until an update draws it;
- `CloudLayer { objectName: "cloudLayer" }` ([clouds.md](clouds.md)), with two invisible cloud
  `Image`s, `"cloudMapImageA"` and `"cloudMapImageB"` (`mipmap: true`, `asynchronous: true`), outside the window
  until an update commits one, and the never-loaded `"cloudMapImageNone"`: the committed map, or that one while there is
  none, is the cloud sampler's source;
- `AuroraLayer { objectName: "auroraLayer" }` ([aurora-data.md](aurora-data.md)), with two invisible
  grid `Image`s, `"auroraImageA"` and `"auroraImageB"` (`mipmap: false`, `asynchronous: true`,
  `cache: false`), outside the window until one is committed, and the never-loaded `"auroraImageNone"`: the
  committed grid picture, or that one while none is committed, is the aurora sampler's source;
- `DetailTiles { objectName: "detailTiles" }` ([The detail window](#the-detail-window)), with eight invisible tile
  `Image`s, `"detailDay0"` to `"detailDay3"` and `"detailNight0"` to `"detailNight3"` (`mipmap: false`,
  `asynchronous: true`, `cache: false`), outside the window until an update shows them, and the never-loaded
  `"detailTileNone"`, the source of every tile sampler without a tile;
- `ShaderEffect { objectName: "earthEffect" }` with `blending: false`, which draws the globe, its
  clouds, the atmosphere glow and the [auroras](#auroras);
- two invisible `Image`s for [another body](#other-bodies), `"bodyMapImage"` (`mipmap: true`) and
  `"ringMapImage"` (`mipmap: false`, Saturn only), both `asynchronous: true` and with an empty source
  while the Earth is shown;
- `RedrawScheduler { objectName: "redrawScheduler" }`, a non-visual item without size that supplies
  the time and camera ([pacing.md](pacing.md));
- `IssOrbit { objectName: "issOrbit" }`, a non-visual item without size that holds the ISS's elements
  while they are wanted ([iss-data.md](iss-data.md));
- `Loader { objectName: "nightSkyLoader" }` above `earthEffect`, active while the night sky is on as
  of the scheduler's last update, which loads `NightSky { objectName: "nightSky" }`; that holds
  `MilkyWay { objectName: "milkyWay" }` with the invisible Milky Way map `Image`
  (`"milkyWayImage"`, `asynchronous: true`, `mipmap: false`) and the `ShaderEffect`
  `"milkyWayEffect"` ([Milky Way](#milky-way)), and above it
  `StarField { objectName: "starField" }` with the invisible star table `Image`
  (`"starTableImage"`) and the two star meshes, `ShaderEffect`s `"starMesh0"` and `"starMesh1"`
  ([Night sky](#night-sky));
- `Loader { objectName: "issLayerLoader" }` above the night sky and the Earth & Moon view's Moon, active
  while the space station is to be shown, which loads `IssLayer { objectName: "issLayer" }` with the
  `ShaderEffect`s `"issPath"` and `"issMarker"` and the `Text` `"issLabel"`
  ([The space station's marker, label and path](#the-space-stations-marker-label-and-path));
- `Loader { objectName: "issModelLoader" }` above it, active in the two [ISS views](camera.md#the-iss-views),
  which loads `IssModel { objectName: "issModel" }`, the station itself, in a multisampled layer
  ([The space station's model](#the-space-stations-model)); shown with the globe. So the picture's order in Above
  the ISS is ground, sky, path, station;
- `ShaderEffect { objectName: "bodyEffect" }` above the night sky, with `blending: true`, which draws
  another body, its halo and Saturn's rings; hidden while the Earth is shown
  ([Other bodies](#other-bodies)).

The globe needs no mesh: `earthEffect` is a plain quad. The star field, the constellation figures and
the space station's path use a `GridMesh` each. Outside the ISS views `EarthView` has no item with a depth
buffer, multisampling, a `ShaderEffectSource` or a `layer`: everything is drawn straight into the window. The one
item that needs them is [the space station's model](#the-space-stations-model), a mesh in a multisampled `layer`
with a depth buffer, which exists only in the ISS views. The globe's effect is visible only when all three textures are loaded (`Image.Ready`), the cloud
layer has been complete (a cloud map is shown, or the cloud mode is `off`) once since the start and
again since the last return to the Earth from another body, the camera has been set for the Earth since that
return (an [ISS view](camera.md#the-iss-views) may first wait for its orbit), and the globe is on screen; until then the
item shows only its black background, so no half-shaded globe and no globe without its clouds ever
appears. The cloud condition is latched (`CloudLayer.readyOnce`), so a cloud mode change while the
Earth is shown never hides the globe: the clouds of the new mode appear once their map is loaded. The update that
commits the first cloud map also shows the globe.
`ready` is true once these hold and the effect is visible. Each texture reaching `Image.Ready`, each
new cloud map ready to be committed and each cloud mode change calls the scheduler's `boost(0)`, which requests one
redraw ([pacing.md](pacing.md#boost)); every redraw goes through the scheduler.

The effect covers only the screen-space bounding box of the sphere of radius `ATMOSPHERE_RADIUS` =
1.03 Earth radii (upstream's `ATMO`, the shell the [atmosphere glow](#atmosphere) is drawn in),
computed exactly by `camera.mjs` `globeScreenRect()`:

- In camera space, for each screen axis, the two planes through the eye that contain the other
  screen axis and touch the sphere bound the projection. Their angles from the view direction are
  `atan2(lateral, depth) ± asin(r / L)`, where `(lateral, depth)` is the sphere centre in that
  plane and `L` its distance from the eye.
- A side whose tangent plane reaches ±90° is unbounded and extends to the screen edge; so is every
  side when the camera is inside the shell.
- The tangents become pixels through the [projection](#projection), the rect is padded by
  `LIMB_MARGIN_PX` = 2 pixels (room for the antialiased limb), rounded outward to whole pixels and
  clamped to the item.
- The rect is empty (all zero) when the sphere is entirely off-screen or behind the camera, or when
  the item has no area; the effect is then hidden.

Background pixels outside the rect cost nothing. In Whole Earth and Far Out the rect is a small
square around the globe. In Close-up and Horizon the Earth fills the frame's width and its lower
part, and the sky above the shell is outside the rect. With a camera close enough that the shell
fills the view (for example zoom 6 in Close-up), the rect is the whole item.

JavaScript runs only through bindings when an input changes: the time and camera written by the
redraw scheduler, the item size or the screen's device pixel ratio. Nothing runs per frame outside a
camera flight, during which the scheduler writes the camera at each of its updates.

The renderer's time and camera inputs are written only by `RedrawScheduler.qml`, the view's redraw
scheduler ([pacing.md](pacing.md)): it reads the clock, computes the camera for the motion mode
from the place and the view parameters below (made safe, and during a camera flight on the way to
them, [camera.md](camera.md)), and requests exactly one frame per update. Nothing in
the renderer reads the clock or binds the camera parameters to the shader directly.

## Coordinate conventions

- **Earth-fixed frame** (upstream's): the unit sphere is the Earth; `y` points to the north pole;
  latitude 0, longitude 0 is `+x`; longitude +90° (east) is `−z`.
  `latLonToVec(lat, lon) = (cos lat · cos lon, sin lat, −cos lat · sin lon)` in `astronomy.mjs`;
  `camera.mjs` imports it from there.
- **Texture coordinate:** for a surface point `P`, `lat = asin(P.y)`, `lon = atan(−P.z, P.x)`,
  `u = lon / 2π + 0.5` (longitude −180° → 0, longitude 0 → 0.5) and `v = 0.5 − lat / π`. This is
  upstream's sphere UV layout; `v` is flipped because Qt's image textures have their origin at the
  image's top-left, so north is at `v = 0`.
- **Sun:** `sunDir` is `latLonToVec` of the sub-solar point `subsolarOfDate(time)` from
  `astronomy.mjs`.
- **Screen:** item pixels, origin at the top-left, `y` down.

## Camera

### Parameters

`EarthView`'s public properties:

| Property | Meaning | Upstream |
|---|---|---|
| `time` | The instant shown (`date`, read-only), as last written by the scheduler. | — |
| `cameraParams` | The camera used for it (read-only): the place's latitude, the motion's longitude and the parameters below. | — |
| `view` | Built-in view id; selects the defaults of the parameters below. Unknown ids fall back to `wholeEarth`. `earthMoon` places its own camera, and the parameters below, the place and the motion do not move it ([Built-in views](#built-in-views)). | `ViewPreset` |
| `lat`, `lon` | The place, degrees; the camera is above it in the `fixed` motion mode. Defaults: 28, 10 (upstream's default place). | `lat`, `lon` |
| `zoom` | Size of the Earth: its silhouette radius relative to half the shorter screen side (pitch 0, no shift). | `zoom` |
| `pitch` | Tilt of the view away from straight down towards `heading`, degrees. | `pitch` |
| `heading` | Compass direction the camera faces, degrees (0 = north, 90 = east). | `heading` |
| `tilt` | Roll of the image about the view direction, degrees. | `tilt` |
| `fov` | Field of view across the shorter screen side, degrees. | `fov` |
| `shiftX`, `shiftY` | Frame shift without perspective distortion (lens shift). | `x`, `y` |

The frame shift is called `shiftX`/`shiftY` because `x` and `y` are the item position of every
`QQuickItem` and cannot be redeclared. Assigning a parameter overrides the selected view's value.
Changing the place, the view, a parameter or the motion on a running view flies the camera to the
new values; `flying` and `flightDurationMs` report the flight. How the wallpaper's configuration sets
these properties (views, Side View on the left, fine-tuning, validation) and how flights work is in
[camera.md](camera.md).

### Built-in views

`camera.mjs` `VIEWS`, upstream's `ViewPreset.builtins`:

| id | zoom | pitch | heading | tilt | fov | shiftX | shiftY |
|---|---|---|---|---|---|---|---|
| `wholeEarth` | 0.62 | 0 | 0 | 18 | 30 | 0 | 0 |
| `closeUp` | 2.2 | 20 | 0 | 0 | 30 | 0 | −0.35 |
| `horizon` | 4.2 | 66 | 0 | 0 | 50 | 0 | 0 |
| `sideView` | 1.25 | 0 | 0 | 20 | 30 | 0.55 | 0 |
| `sideViewMirrored` | 1.25 | 0 | 0 | −20 | 30 | −0.55 | 0 |
| `farOut` | 0.3 | 0 | 0 | 18 | 30 | 0 | 0 |

`sideViewMirrored` is upstream's `mirrored` rule applied to `sideView`: `shiftX` and `tilt` change
sign.

The sixth view, `earthMoon` (`camera.mjs` `EARTH_MOON_VIEW`), has no entry in `VIEWS`
(`viewPreset("earthMoon")` is the `wholeEarth` preset): it places its own camera far out, opposite the
Moon, with both bodies fitted in the frame (`earthmoon.mjs`, [camera.md](camera.md#the-earth--moon-view)).
The camera enters as ordinary parameters (`camera.mjs` `paramsFromBasis`), so the globe is drawn by
`earth.frag` with it unchanged; the Moon is the second item described in
[The Earth & Moon view's Moon](#the-earth--moon-views-moon).

With [another body](#other-bodies) the views apply to that body, in its radii, with the zoom
multiplied by the body's fit (`bodylook.mjs` `fit`, upstream's `BODIES[...].fit`): 0.5 for Saturn, so
that its rings fit in the frame, and 1 for every other body. The factor applies to a fine-tuned zoom
too. `earthMoon` acts as `wholeEarth` with another body ([camera.md](camera.md#views-for-another-body)).

### Camera basis

`cameraBasis()` follows upstream's `updateCamera` for the Earth, without smoothing:

- `dist = max(1.004, 1 / sin(atan(zoom · tan(fov / 2))))` (`MIN_DISTANCE` = 1.004);
- `n = latLonToVec(clamp(lat, −89.9, 89.9), lon)` (`LAT_CLAMP` = 89.9);
- `north = normalize((0, 1, 0) − n · n.y)`, `east = north × n`;
- `fwd = north · cos(heading) + east · sin(heading)`;
- `dir = −n · cos(pitch) + fwd · sin(pitch)`, `up = n · sin(pitch) + fwd · cos(pitch)`, then `up`
  is rotated about `dir` by `tilt` (three.js `Vector3.applyAxisAngle`);
- `position = n · dist`; as three.js `lookAt`: `forward = dir`, `right = normalize(forward × up)`,
  `up = right × forward`.

### Projection

Let `W`, `H` be the item size, `S = min(W, H)` and `L = max(W, H)`. `frameGeometry()` gives:

- the focal length `f = (S / 2) / tan(fov / 2)` in pixels per unit of the camera's tangent plane;
- the projection centre `(W / 2 + shiftX · L / 2, H / 2 − shiftY · S / 2)`, where the look-at
  direction lands.

A pixel `(px, py)` sees the ray `forward + a · right + b · up` from `position`, with
`a = (px − centreX) / f` and `b = (centreY − py) / f`. `projectToScreen()` is its inverse, and
`globeScreenRect()` and `shaderUniforms()` use the same geometry, so the shader, the item rect and
the tests share one definition.

### Orientation rule

Upstream assumes a landscape screen: `zoom` is relative to half the screen height and `fov` is the
vertical field of view. On a portrait screen that makes Whole Earth (zoom 0.62) wider than the
screen, cut off at both sides. Earth Live defines `zoom` and `fov` against the **shorter** side
instead, so a view shows the same globe with the same perspective in both orientations.

The frame shift moves the look-at point `shiftX · L / 2` pixels to the right of the frame centre and
`shiftY · S / 2` pixels up: `shiftX` is always sideways and `shiftY` always vertical, measured
against the longer and the shorter side respectively. A portrait frame `S × L` therefore shows
exactly the composition the landscape frame `L × S` of the same screen shows: the same globe size in
pixels, the same perspective and the same pixel offset of the globe from the frame centre; only the
visible window is tall instead of wide. The rule is continuous at `W = H`.

On a landscape frame (`W ≥ H`), `S = H` and `L = W`, and the projection is upstream's
`PerspectiveCamera` with vertical `fov` and `setViewOffset(W, H, −x · W / 2, y · H / 2, W, H)`
exactly; `tests/node/camera.test.mjs` checks this against an independent port of upstream's
camera and the three.js pieces it uses.

Why this shift rule in portrait: Side View (`shiftX` 0.55, `zoom` 1.25) moves the globe sideways to
leave room for desktop icons. On a 2160×3840 screen the rule keeps the globe at its landscape size
with its centre 0.55 · 1920 pixels right of the frame centre, so the globe sits against the right
edge and a band on the left stays free; the mirrored view frees the right side. Two alternatives
were rejected:

- upstream's per-axis rule (`shiftX · W / 2`) shifts by only about half as much in portrait, so the
  globe covers almost the whole narrow screen and leaves no useful free band;
- swapping the axes (a sideways shift becomes vertical) moves the globe to the bottom, changes the
  composition, and makes "mirrored" mean top and bottom.

The rule is implemented once, in `frameGeometry()`; the shader receives it only through its
uniforms.

### Uniforms

`shaderUniforms()` returns what `EarthView` binds to the effect, except the texture sizes, which
`EarthView` takes from the loaded images, `cloudsOn`, which comes from the cloud layer, and the
eclipse uniforms, which are `shadow.mjs` `eclipseUniforms(shadowGeometry(t))` for the scheduler's
instant `t` (the neutral values of `eclipseUniforms(null)` with the `solarEclipse` input off):

| Uniform | Value |
|---|---|
| `camPos` | camera position, Earth radii |
| `camForward`, `camRight`, `camUp` | the camera's orthonormal axes |
| `planeMap` | `(a, b)` of the effect rect's top-left corner and the change of `(a, b)` across the rect: `(rect.width / f, −rect.height / f)` |
| `planePerPixel` | `1 / (f · devicePixelRatio)`, the tangent-plane size of one device pixel |
| `sunDir` | unit direction to the Sun |
| `dayTexSize`, `nightTexSize` | the day and the night map's size in texels (from the loaded image); a pyramid's is that of its level 0, the picture's width and two thirds of its height |
| `normalTexSize` | the same of the relief and water map drawn, the fine or the small one |
| `dayLast`, `nightLast`, `normalLast` | the last level of the day, the night, and the relief and water map's pyramid, `floor(log2(width)) − 4` (9 and 9, and 8 for the fine and 6 for the small relief and water map), or −1 for an ordinary picture |
| `cloudsOn` | 1 while the cloud layer has a committed map, else 0; it changes only with the scheduler's updates |
| `cloudTexSize` | the whole cloud map's size in texels (from the front cloud image; 1×1 when none); of a [packed map](#textures) the size of the map it was made from, the picture's width and half of it |
| `cloudPack` | where the texture holds the map's rows, from `cloudpack.mjs`: of a packed map its first row held, its rows, the rows from one band to the next, and 1, which is (512, 1040, 1016, 1) for a map of 8192 texels; of an ordinary map (0, its rows, its rows, 0). `EarthView` tells a packed map, at its own size or decoded at half of it, by the picture's decoded size (`pictureBands()`); the half of that map has (256, 520, 508, 1) |
| `moonPos` | the Moon's centre, Earth-fixed, Earth equatorial radii |
| `sunPos` | the Sun's centre, Earth-fixed, Earth equatorial radii |
| `sunRadius` | the Sun's angular radius at the Earth, radians |
| `eclipseOn` | 1 while a solar eclipse is in progress (`shadowGeometry(t).inProgress`), else 0 |
| `eclipseCos` | the cosine of the largest Sun–Moon separation that hides any sunlight from any point of the Earth, `asin(k / (length(moonPos) − 1)) + sunRadius + 0.002`, `k` = 0.2725076 |

In the shader, `(a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw`. Every value is finite for every
view, at the poles, at ±180° and for an empty rect or an item without area.

## Per-pixel work

1. **Ray and intersection.** The ray direction `d = normalize(camForward + a · camRight + b · camUp)`.
   With `tca = −camPos · d` and `m = sqrt(|camPos|² − tca²)` (closest approach to the centre), the
   ray hits the unit sphere at `t = tca − sqrt(1 − m²)` when `m < 1` and `tca > 0`.
2. **Limb antialiasing**, analytic: the pixel's angular size is `w = planePerPixel / |q|` and its
   coverage is `clamp(0.5 + (1 − m) / (w · tca), 0, 1)` (0 when `tca ≤ 0`), the ray's distance from
   the limb in pixels plus one half. The [cloud shell](#clouds) of radius `CLOUD_RADIUS` = 1.006 gets
   the same analytic coverage of its own silhouette, `clamp(0.5 + (1.006 − m) / (w · tca), 0, 1)`,
   when `cloudsOn` is 1, `tca > 0` and the camera is outside the cloud shell; otherwise 0.
3. **Early exits**, before any texture sample except the cloud shell's:
   - `tca ≤ 0` (the ray points away from the Earth; with the camera inside the atmosphere shell this
     includes every ray above the local horizontal), or Earth coverage 0, cloud shell coverage 0 and
     `m ≥ ATMOSPHERE_RADIUS` (the ray passes outside the shell): opaque black;
   - Earth coverage 0 otherwise (the ray passes the Earth inside the atmosphere shell): the cloud
     shell where it covers the pixel, over black, and the [atmosphere glow](#atmosphere), composited
     as in step 8.
4. **Surface point:** the ray's hit; limb pixels whose ray passes just outside the sphere shade the
   sphere point closest to the ray.
5. **Texture coordinate** as in [Coordinate conventions](#coordinate-conventions).
6. **Filtering**, see [below](#filtering); each texture is sampled only where it contributes, see
   [Samples per pixel](#samples-per-pixel).
7. **Shading**, see [below](#shading), with the [solar eclipse](#solar-eclipse) term.
8. **Output:** upstream's draw order. Without cloud at the pixel (shell alpha 0) the shaded linear
   colour and the glow are blended by coverage, `color · coverage + glow · (1 − coverage)` (the glow
   is zero for fully covered pixels), and encoded to sRGB. With cloud, the encoded surface
   `encode(color · coverage)` is blended with the encoded cloud colour by the cloud alpha (see
   [Colour](#colour)), and the glow, for the uncovered part of the pixel, is added in linear light;
   With `auroraOn` 1 the [aurora term](#auroras) is then added to the encoded colour, at both
   output sites (globe pixels and glow-only pixels), clamped to 1;
   `fragColor = vec4(encoded, 1) · qt_Opacity`.

## Filtering

`ShaderEffect` exposes no anisotropic filtering, and the texture coordinate is discontinuous at the
±180° meridian (`u` jumps from 1 to 0) and degenerate at the poles. Derivative-based mip selection
(`texture()` with the GPU's 2×2-quad derivatives) would pick the smallest mip level along the
meridian, a visible line, and blur a spot around each pole. The shader therefore computes the
footprint analytically and samples with an explicit level of detail (`textureLod`). One footprint
per sphere point (`sphereFootprint()`: the surface point, and the cloud shell's entry point) and one set of taps
(`footprintTaps()`) serve all textures read there: `sampleMap()` samples the day, the night, and the relief and water
map, `cloudAt()` and `cloudSoftAt()` the cloud map; each texture uses its own size for its level of detail and `v` clamp:

- **Ray differentials:** one device pixel moves the tangent-plane point by
  `planePerPixel · camRight` (x) and `−planePerPixel · camUp` (y). The ray direction changes by
  `dd = (dq − d (d · dq)) / |q|`, and the point on the sphere of radius `R` (1 for the surface,
  `CLOUD_RADIUS` for the cloud shell) by `dP = t · dd − (t (dd · N) / (d · N)) · d`; its unit normal
  `N`, which sets `(u, v)`, changes by `dP / R`.
  Towards the limb `d · N` approaches 0 and this first-order footprint diverges; the shader
  clamps `d · N` to at most −10⁻⁴, so the footprint stays finite and the level of detail of the
  outermost limb pixels rises to its clamp (see Anisotropy) instead of overflowing.
- **Texel space:** with `dN = dP / R`, `dlon = (N.z · dN.x − N.x · dN.z) / (N.x² + N.z²)`,
  `dlat = dN.y / sqrt(N.x² + N.z²)`; `du = dlon / 2π`, `dv = −dlat / π`; multiplied by the
  texture's size (`dayTexSize`, `nightTexSize`, `normalTexSize` or `cloudTexSize`) these give the
  footprint's two axes in that texture's texels. No derivative function is used, so
  the discontinuity of `u` at ±180° never enters the footprint.
- **Poles:** an equirectangular row repeats the same ground `1 / cos(lat)` times more often than at
  the equator, so the footprint along `u` grows without bound towards a pole. Up to `MAX_TAPS` times
  the ground footprint (latitudes up to `acos(1 / MAX_TAPS)`, about 75.5°) the `u` footprint is taken
  in texels; poleward of that it is capped at `MAX_TAPS` times the ground footprint
  (`du · min(1, MAX_TAPS · cos(lat))`), treating the further stretch as repetition. Within about
  14.5° of a pole, detail along a row finer than that cap can alias slightly; in exchange the mip
  level stays bounded and the pole is as sharp as its surroundings.
- **Anisotropy:** with `major` and `minor` the lengths of the two axes,
  `n = clamp(ceil(major / minor − 0.25), 1, MAX_TAPS)` taps (`MAX_TAPS` = 4; a footprint up to
  1.25 : 1 takes one tap) are spread evenly along the major axis, all at
  `lod = clamp(log2(max(major / n, minor)), 0, 16)`. Footprints more anisotropic than 4 : 1 (grazing
  views such as Horizon) raise the level of detail; hardware anisotropic filtering, which upstream
  uses at the GPU's maximum, can take up to 16 samples there.
- **Wrap:** each tap uses `u = fract(u)` and `v` clamped to half a texel inside the image. Qt's image
  textures in a `ShaderEffect` clamp to edge, so where a tap's bilinear footprint straddles the seam
  the result shows at most a one-texel step at the chosen level, not a line; a packed pyramid shows none (below).
- **Shared tap count:** the ratio `major / minor` does not change when both texel axes scale by the same factor, so
  textures of the same aspect ratio take the same `n`; the shipped maps and the live cloud maps are all 2 : 1, so a
  surface point takes the same `n` from each, and a map of twice the width has a level of detail higher by 1. The
  shader relies on it: `footprintTaps()` gives the taps and the texels per pixel of a map one texel wide, and each map
  multiplies the latter by its width. The cloud shell's entry point has its own footprint and tap count, `n_s`.
- **Conditional sampling:** `textureLod` with an explicit level of detail is valid in non-uniform
  control flow, so the shader samples a texture only where it can change the result (see below).

- **Packed pyramids** (in `sampleMap()`, the day, the night, and the relief and water map): the same footprint, taps and level
  of detail, with `lod` clamped to the pyramid's last level. Every fetch reads the texture's one level (`textureLod(…, 0.0)`):
  per tap one fetch at the map's level `lod` where that is a whole number (0 wherever the map is magnified), else one
  at each of the two nearest levels, mixed by the fraction. `levelTexel()` places a fetch in the level's
  rectangle ([Textures](#textures)) and keeps it at least half a texel inside, so neighbouring levels and the
  black rest never bleed in; at the poles that is the `v` clamp. Within half a texel of a level's left or right
  edge, the ±180° meridian, it fetches the last and the first column and mixes them as the GPU mixes neighbouring
  columns, so the map continues across the meridian without a step.
- **Ordinary pictures** in place of a pyramid (the tests' fixtures) take the same path as a pyramid of one level, whose fetches
  name the level of Qt's mip chain, `textureLod(…, lod)`. One path for both kinds keeps the shader small, because the compiler
  repeats `sampleMap()` for each of the three maps ([Shader variants](#shader-variants)).
- **The water's smaller levels** hold the value whose `smoothstep(0.25, 0.75)` is the share of water below the texel
  ([Textures](#textures)). A plain average would lose narrow rivers: one that fills a quarter of a texel would average to 0.25,
  where the step begins. With this rule a river one texel wide reflects as much light at 2 and at 4 texels a pixel as its area
  asks for.

- **Packed cloud maps** (`cloudTexel()`): a [packed map](#textures) holds the rows within 67.5° of latitude in three bands,
  the red, the green and the blue of its texture. Every fetch finds the row of its tap: beyond 67.5° the mirrored one, as
  the server's map has it. It reads the band that holds this row. Neighbouring bands share 24 rows, and the band changes in
  the middle of them, so up to level 3 the filter stays 12 rows away from the shared rows' ends and reads the same values as
  from the whole map; in a packed map decoded at half its size they share 12 rows, which is enough up to level 2. With the live server's saved map at half its size
  36 to 59 pixels of a 3840×2160 frame differ from the whole map by more than 8 of 255 in Far Out and 13 to 31 in Whole Earth, by at most 14, against
  2 to 23 with the packed 4096×2048 map. A sample is then faded towards the poles, to grey 232 by `smoothstep(76.5°, 87°, |latitude|)` of its own
  latitude, as the server fades every texel. An ordinary map takes the same path as a single band of all its rows without
  the fade, so one read serves both kinds.

- **Soft clouds** (`cloudSoftAt()`, the cloud shell alone): the bilinear filter would show the texels of an enlarged cloud
  map as a grid of facets with hard edges. Where the longer axis of the footprint is below one texel, so that the map is
  enlarged in both directions, a cubic B-spline takes over. Its share is `smoothstep(0, 1, −log2(major))`, with `major` in
  texels per pixel: 0 at 1 pixel per texel, 1 from 2 pixels per texel on. Per axis the weights of the four texels around the
  sample are mixed by that share from the bilinear filter's `(0, 1 − f, f, 0)` and the B-spline's
  `((1 − f)³, 4 − 6f² + 3f³, 4 − 6(1 − f)² + 3(1 − f)³, f³) / 6`. Each half of them is one bilinear fetch between two texels, so the
  4 × 4 texels take four fetches. The weights are never negative and add up to 1, so a uniform map stays uniform and
  nothing rings; the price is some of the finest detail.
  - Across ±180° the filter continues without a step: within half a texel of the edge a fetch reads the last and the
    first column and mixes them.
  - At exactly 1 pixel per texel a stretched footprint changes from its up to four taps to the four fetches of the filter.
    With live maps this changes the grey by 0.6 to 1.3 of 255 (root mean square, the 4096 and the 8192 map in Close-up and
    Horizon), where neighbouring pixels differ by 2.3 to 7.2. No line is seen.
  - The cloud shadow and the cloud cover over the glint and the lights keep the bilinear filter and its taps.

- **Detail tiles** (`sampleTile()`, inside a [detail window](#the-detail-window)): the same footprint and taps, one
  fetch a tap at the tile's only level. All taps of a pixel read the tile that holds the pixel: up to 2 texels per pixel
  after the taps, where a tile has a weight, the outermost tap and its bilinear neighbours reach less than 3.5 texels
  past the tile, into its gutter (past a night tile's gutter of 3 texels its last one repeats).

The `Image`s of the cloud maps provide a full mip chain to the `ShaderEffect` (`mipmap: true`); Qt generates it on the upload.

### Samples per pixel

The day map is sampled for every globe pixel (the night side keeps 1.2 % of it). The
relief and water map is sampled only where `dayAmt > 0`: where `dayAmt` is 0 the lit colour is
replaced entirely by the night colour and the glint is scaled by `dayAmt`, so relief and water
cannot show; there the shader uses `N` and no water. The night map is sampled only where
`dayAmt < 1`, because the lights are scaled by `1 − dayAmt`. `smoothstep` is exactly 0 below and
exactly 1 above its edges, so skipping a texture there changes no pixel. With `n` = 1 to 4 footprint
taps (1 wherever the footprint is within 1.25 : 1):

| Region | Condition | Textures sampled | Samples per pixel |
|---|---|---|---|
| Lit side | `sunN ≥ 0.14` (`dayAmt` = 1) | day, relief and water | `2n` (2 to 8) |
| Transition band | `−0.06 < sunN < 0.14` | day, relief and water, night | `3n` (3 to 12) |
| Night side | `sunN ≤ −0.06` (`dayAmt` = 0) | day, night | `2n` (2 to 8) |
| Antialiased limb pixels | `0 < coverage < 1` | as the region of their shaded point | as that region |
| Glow-only pixels | coverage 0, ray inside the shell | none | 0 |
| Pixels outside the shell | `tca ≤ 0` or `m ≥ ATMOSPHERE_RADIUS` | none | 0 |
| Background outside the effect rect | — | none (not drawn by the effect) | 0 |

A sample of the cloud map is one `textureLod` call, which the GPU filters between two mip
levels; a sample of the day map, the night map or the relief and water map is one or two calls, each within one level. Averages over the globe's
pixels for the day map, computed from the shader's footprint at 3840×2160 and, in brackets, at 2160×3840, 50.09° N:

| View | Taps `n` | `textureLod` calls |
|---|---|---|
| Far Out | 1.82 (1.82) | 3.63 (3.63) |
| Whole Earth | 1.83 (1.83) | 3.66 (3.66) |
| Side View | 1.72 (1.98) | 2.50 (2.90) |
| Close-up | 1.86 (2.08) | 2.85 (2.73) |
| Horizon | 1.81 (1.74) | 1.95 (1.79) |

Inside a [detail window](#the-detail-window) a pixel samples the tile alone where its weight is 1, the 8K map alone where
it is 0 and both in between, for the day and for the night map by the weight of each. A tile takes `n` calls. The night tile
holds the water too, so it is read on the lit side as well: a pixel under it takes `n` calls more by day than without tiles. It is
read once a pixel, also in the transition band, where the lights and the water both need it. Averages for
the day map, computed in the same way with NASA's tile sizes, and the share of the globe's pixels in each case:

| View | `textureLod` calls | Tile only | Both | 8K map only |
|---|---|---|---|---|
| Close-up | 3.28 (3.09) | 11 % (48 %) | 21 % (17 %) | 68 % (34 %) |
| Horizon | 2.28 (1.94) | 80 % (92 %) | 13 % (6 %) | 7 % (3 %) |

The table of regions is also the work with the cloud mode `off` (`cloudsOn` 0: no cloud sample anywhere). The
[solar eclipse](#solar-eclipse) term samples no texture, during an eclipse or outside one. The
[aurora](#auroras) term, with `auroraOn` 1, adds to every region whose ray meets the aurora shell
(globe, limb and glow-only pixels): no fetch on the day side (`sP ≥ 0.06`) and outside the cap, one
fetch of the aurora picture on the night side inside the cap, and three where the grid's brightness
is above the floor; with `auroraOn` 0 it adds none.

With clouds (`cloudsOn` 1) the cloud map is sampled up to three times per pixel, each time only where
it contributes:

- **Cloud shell:** wherever the shell covers the pixel (its alpha is never zero over cloud, on either side of the
  terminator), `n_s` samples at the shell's entry point: the footprint's taps, or 4 where the map is enlarged in both
  directions ([Filtering](#filtering)), and 2 more there where a fetch lies within half a texel of ±180°. A camera
  inside the cloud shell (`|camPos|` ≤ 1.006) has no shell and takes none.
- **Cloud shadow:** only where `dayAmt > 0`; where `dayAmt` is 0 the lit colour, which the shadow
  scales, is replaced by the night colour. `n` taps.
- **Cloud cover at the surface point:** only where the glint or the lights, evaluated without clouds
  first, are non-zero; the cover only scales those two terms. `n` taps.

| Region | Textures sampled | Samples per pixel with clouds |
|---|---|---|
| Lit side | day, relief and water, cloud shadow, cloud shell; cloud cover where the glint is non-zero (water) | `3n + n_s` (4 to 16), `4n + n_s` (5 to 20) over a glint |
| Transition band | day, relief and water, night, cloud shadow, cloud shell; cloud cover where the glint or the lights are non-zero | `4n + n_s` (5 to 20) to `5n + n_s` (6 to 24) |
| Night side | day, night, cloud shell; cloud cover where the night map passes the lights threshold | `2n + n_s` (3 to 12), `3n + n_s` (4 to 16) under lights |
| Antialiased limb pixels | as the region of their shaded point | as that region |
| Shell-only limb ring | Earth coverage 0, cloud shell coverage > 0: cloud shell | `n_s` (1 to 4) |
| Glow-only pixels, pixels outside the shell, background | none | 0 |

Averages of `n_s` over the shell's pixels, computed as those of the day map, and what the footprint's taps alone would take:

| View | Taps alone | 2048×1024 map | 4096×2048 map | 8192×4096 map |
|---|---|---|---|---|
| Whole Earth | 1.83 (1.83) | 3.39 (3.39) | 1.97 (1.97) | 1.83 (1.83) |
| Close-up | 1.86 (2.08) | 3.95 (3.99) | 3.69 (3.85) | 2.90 (3.42) |
| Horizon | 1.81 (1.74) | 3.99 (4.00) | 3.97 (3.99) | 3.86 (3.95) |

A packed map takes as many reads as the whole map it was made from.

## Colour

Upstream samples its colour textures as sRGB (the GPU decodes them to linear light), shades in
linear light and encodes the output to sRGB. Qt Quick does no colour conversion for a `ShaderEffect`, so the
shader encodes the output itself, with the exact piecewise sRGB curve:

- the day map is stored as sRGB BC1: the GPU decodes each texel to linear light before it filters, as it does
  upstream's sRGB texture, and the levels of its pyramid are averages of linear light;
- the night map is stored in linear light (`night-linear.ktx`) and used as it is, so the GPU's filtering and the
  levels of its pyramid average linear light, as upstream's sRGB texture does;
- an ordinary picture as the day map is uploaded as plain RGBA8: the shader decodes each filtered tap from sRGB, and
  the filtering and Qt's mip chain average encoded values. An ordinary night map holds linear light;
- the relief and water map holds linear data (normal x and y, and in alpha the water), as upstream's normal and
  specular textures do; its taps are averaged as they are. An ordinary picture in its place holds the water in blue;
- the cloud map holds coverage as data (upstream loads its cloud textures without sRGB decoding):
  the red channel of its taps is used as it is;
- shading happens in linear light;
- the result is encoded from linear light to sRGB;
- the cloud shell is blended over the encoded surface colour,
  `mix(encode(color · coverage), encode(cloudColour), alpha)`: upstream draws the clouds with normal
  blending into its sRGB-encoded framebuffer, so the blend happens on encoded values. The atmosphere
  glow is then added in linear light, as without clouds (where upstream adds it in the encoded
  framebuffer); for a fully covered globe pixel, which gets no glow, the result is upstream's blend
  exactly. Without cloud at a pixel the output is exactly that of the cloud mode `off`.

The night map would lose its small lights if it were stored in sRGB and averaged on the encoded values:
that darkens a small bright light against a dark surround (one white texel in a
2×2 block averages to encoded 0.25, which decodes to 0.051, against the linear 0.25), and the
city-lights threshold (`smoothstep(0.12, 0.45, nl)` in `cityLights()`) runs after filtering, so at
small globe sizes and grazing angles (coarse levels) sparse lights would drop out. On a
3840×2160 screen the Far Out view samples about level 2 of the 8192×4096 map at the globe's centre (four texels
span a pixel) and coarser levels towards the limb; the Earth & Moon view's Earth and the ground
towards the Horizon view's horizon use coarser levels still. `tools/night-lights-model.mjs` models
the light that passes the threshold at each level ([development.md](development.md#textures)): passing energy
(Σ nl · smoothstep(0.12, 0.45, nl) · 4^(L − 1), thousands) / passing count (texels with nl > 0.12):

| Model | L0 | L1 | L2 | L3 | L4 | L5 | L6 |
|---|---|---|---|---|---|---|---|
| the map before compression, levels averaged in linear light | 12.25 / 147823 | 10.20 / 39842 | 7.52 / 10123 | 5.02 / 2346 | 2.63 / 502 | 0.75 / 102 | 0.03 / 7 |
| the shipped pyramid (`night-linear.ktx`) | 12.17 / 148767 | 10.13 / 40271 | 7.42 / 10323 | 4.89 / 2406 | 2.48 / 506 | 0.64 / 98 | 0.01 / 7 |
| an sRGB map, levels averaged on encoded bytes | 12.25 / 147939 | 8.54 / 29580 | 4.96 / 5614 | 2.46 / 1026 | 0.77 / 157 | 0.06 / 14 | 0.00 / 0 |

BC1 costs the pyramid at most 2.6 % of the passing light at levels 0 to 3, 5.6 % at level 4 and 14.8 % at level 5; from
level 7 on nothing passes in any model. An sRGB map would keep 49.0 % at level 3 and 29.1 % at level 4. The light that
passes also grows with the map's own resolution: a small town fills a texel of the 8192×4096 map and would be averaged
below the threshold in a coarser one.

## Shading

Upstream's Earth fragment shader, in its order (`N` = geometric surface normal, `V` = unit vector
to the camera; `dayLinear`, `night` from the day and night maps in linear light; `ns` from the
relief and water map, `water` its alpha, or its blue for an ordinary picture; `cloud` and `shadow` from the cloud map, 0 with the cloud mode `off`;
`eclipse` is the [solar eclipse](#solar-eclipse) term at the surface, 1 outside an eclipse):

```
T        = normalize((−N.z, 0, N.x) + 1e-5)        // relief: tangent frame on the sphere
B        = N × T
nm       = ns.rg · 2 − 1
Nb       = normalize(N + 0.35 · (nm.x · T + nm.y · B))
ocean    = waterOfColour(dayLinear, water, enlarged)   // the detail window
sunN     = dot(N, sunDir)
lit      = dot(Nb, sunDir)
dayAmt   = smoothstep(−0.06, 0.14, sunN)
twilight = smoothstep(−0.18, 0.0, sunN) · (1 − smoothstep(0.0, 0.22, sunN))
day      = pow(dayLinear, 1.12) · 0.92
shadow   = cloudAt(uv + (sunDir.x, −sunDir.y) · 0.0015)   // cloud shadow
cloud    = cloudAt(uv)                                     // cloud cover at the surface point
color    = day · (0.04 + 0.95 · max(lit, 0)) · (1 − 0.35 · shadow) · eclipse
H        = normalize(sunDir + V)                   // sun glint
spec     = pow(max(dot(N, H), 0), 60) · ocean · (1 − cloud)
color   += (1.0, 0.92, 0.78) · spec · 0.55 · dayAmt · eclipse
color    = mix(color, color · (1.25, 0.75, 0.5) + (0.06, 0.02, 0.0), twilight · 0.6)
nl       = dot(night, (0.3, 0.5, 0.2))             // city lights
lights   = night · smoothstep(0.12, 0.45, nl) · (1.0, 0.8, 0.5) · 2.2 · (1 − 0.75 · cloud)
color    = mix(color, day · 0.012, 1 − dayAmt)
color   += lights · (1 − dayAmt)
fres     = pow(1 − max(dot(N, V), 0), 4)           // rim haze
color   += (0.30, 0.55, 1.0) · fres · 0.6 · smoothstep(−0.05, 0.4, sunN)
```

The day/night transition is soft over `sunN` from −0.06 to 0.14 (the Sun about 3.4° below to 8° above
the horizon); the twilight tint peaks at the terminator. The night side keeps 1.2 % of the day map.

- **Relief** bends only the lighting normal `lit`; `sunN`, the transition, the glint and the haze use
  the geometric `N`, as upstream does.
- **Detail tiles** change `dayLinear`, `night`, the water and the relief's 0.35 inside a [detail window](#the-detail-window), and `ocean`
  through the colour in `dayLinear`; nothing else.
- **Sun glint:** a Blinn-Phong highlight with exponent 60, only where the [water map](#the-water-map) and the ground's colour
  make water (`waterOfColour()`, [The detail window](#the-detail-window)), with and without tiles, fading out with `dayAmt`.
- **City lights:** the night map also holds faint terrain; the threshold on its weighted brightness
  (0.12 to 0.45 in linear light) lets only real lights through. The lights fade in across the
  day/night transition with `1 − dayAmt` and are warm-tinted.
- **Rim haze:** a Fresnel term towards the limb, blue, only on the lit side (`sunN` above −0.05).
- **Cloud shadow:** the cloud map sampled 0.0015 towards the Sun in `(u, v)` darkens the lit colour by
  up to 35 %. Upstream offsets by `vUv + (sunDir.x, sunDir.y) · 0.0015` with `v` growing northward;
  this renderer's `v` grows southward ([Coordinate conventions](#coordinate-conventions)), so the
  `v` offset changes sign and points the same way on the globe.
- **Clouds over the glint and the lights:** the glint vanishes under full cover (`1 − cloud`), the
  lights keep a quarter (`1 − 0.75 · cloud`), before the [cloud shell](#clouds) covers both.

## The detail window

With `EarthView.detailTiles` on and `detailTileBase` naming a folder of tiles, a close view of the Earth draws the ground
in view from NASA's full-resolution day and night maps, cut into tiles, over the 8K maps, and takes the water from them too. Both inputs are off by default;
the wallpaper sets them from its `DetailTiles` entry and the installed detail pack
([settings.md](settings.md#map-detail)). `DetailPack.qml` looks for the pack with `StandardPaths.locate`, and only
when `WallpaperView.qml` starts or the entry is switched on, so another entry's change does not try a folder again. The 2×2 tiles drawn are the detail window. `package/contents/ui/detail.mjs` decides which
window belongs to a view, `DetailTiles.qml` loads and holds it, `ReliefMap.qml` holds the small relief picture beside it,
`shaders/earth.frag` samples them. When it loads and what
that costs is in [pacing.md](pacing.md#the-detail-window).

**The tiles.** 6 columns × 3 rows of 60° × 60°. Column 0 begins at 180° W and the columns count eastward, row 0 begins at
90° N and the rows count southward. A folder holds 36 files, directly in it and with these names:

| File | Tile | Format | Side | Gutter |
|---|---|---|---|---|
| `day-<column>-<row>.ktx` | the day map | sRGB BC1 (`GL_COMPRESSED_SRGB_S3TC_DXT1_EXT`, 0x8C4C) | 3608 texels | 4 texels |
| `night-<column>-<row>.ktx` | the night map in linear light, the water in alpha | BC3 (`GL_COMPRESSED_RGBA_S3TC_DXT5_EXT`, 0x83F3) | 2256 texels | 3 texels |

Each is a square KTX 1.1 file with one level, north on top. The gutter around a tile holds the neighbouring tiles' texels: it
wraps at ±180° and repeats the edge row at the poles, so the bilinear filter and the taps never need a second tile. The
renderer takes the side from the file (all day tiles of a window alike, and all night tiles) and the gutter from
`DAY_GUTTER` and `NIGHT_GUTTER`, so the tests use tiles of 264 texels.

The alpha of a night tile holds the water of the exact map ([development.md](development.md#the-exact-water-map)) at the 13500
texels of the night map round the globe, with the gutter of its colours. Its values mean what those of
[the water map](#the-water-map) do: read bilinearly, the smooth step from 0.25 to 0.75 gives the share of water.

**When a window is shown** (`windowWanted()`): the tiles are switched on and have a folder, the Earth is drawn and its maps
are held, the view is neither Earth & Moon nor an ISS view, the zoom of the target camera is above 1.5 (`CLOSE_ZOOM`), and the motion is not an orbit faster than 1 °/s in either direction (`MAX_ORBIT_SPEED`).

**Which window** (`detailTarget()`, `windowFor()`):

- The centre is the mean direction of the ground hit by a grid of 9×9 rays over the frame, each point weighted by how
  large it is drawn: screen pixels per texel of the 8K maps, at most 4, less 0.5, so ground with 2 texels or more a pixel
  counts nothing. Without such ground it is the place below the camera. In Horizon it therefore lies ahead of the camera. The
  size is `pixelWidth` × `pixelHeight`, in device pixels.
- A window belongs to the centre nearest to it. The window shown stays until the centre is more than 8° beyond the midline
  to the next one, 38° from its own centre in longitude and 8° beyond the equator in latitude, so a centre that swings over a
  midline replaces nothing.
- The columns wrap at ±180°. There are two rows of windows, 90° N to 30° S and 30° N to 90° S, so a window never leaves the
  map and a place near a pole has one stable window.

**Weights.** The tile replaces the 8K map by the product of two weights:

- the window's: a `smoothstep` over 0.08 tile, 4.8°, inside each of its edges, and no ramp towards a pole, where the map ends;
- the resolution's: `1 − smoothstep(0.25, 1, log2 t)` with `t` the tile's texels per pixel after the footprint's taps: 1 up to
  2^0.25 texels, 0 from 2 texels on, because the tiles have no smaller levels and would alias. The day and the night tiles
  each have their own.

With `w` the day map's weight, the coarse relief under the tiles is `0.35 · (1 − 0.85 w)`, because the map shows the terrain
itself. That rule is upstream's. The relief comes from the relief and water map everywhere.

**Which relief picture is held.** Without tiles it is the fine one, `relief-water.ktx`. While tiles are wanted and their folder can be
used it is the small one, `relief-water-coarse.ktx`, 1536 texels wide, because graphics memory has no room for the fine one and
tiles ([Textures](#textures)). Under the tiles neither its coarser relief, of which 15 % is left, nor its coarser water shows. Around
the window and where the tiles have no weight, beyond 2 texels a pixel, the ground keeps the 8K maps' colours with this picture's
softer relief and banks. The two are never both held for longer than a change takes, and the fine one never together with a tile
([pacing.md](pacing.md#the-detail-window)). A picture that cannot be read gives one warning, and the other one stays or is
loaded in its place; without a readable small picture no tile is requested.

**Water.** How much of a point is water, and so reflects the Sun, is decided once for every lit pixel, with and without tiles, from
the water's value `m` there and the colour `c` in linear light of the ground drawn there: the 8K map, the tiles or
their mix (`waterOfColour()`). With `w_n` the night tiles' weight, `m` is `(1 − w_n)` of the
[water map](#the-water-map)'s value and `w_n` of the night tile's alpha:

```
m     = mix(water map, night tile's alpha, w_n)
B     = dot(c, (0.3, 0.5, 0.2))
dark  = 1 − smoothstep(0.2, 0.35, B)
red   = max(c.r, 0.4 c.g · (1 − smoothstep(0.35, 0.5, m)))
hue   = (c.b − red + 0.006 · min(1, 2 m)) / (c.b + red + 0.006)
sea   = smoothstep(0.4, 0.7, hue) · (1 − smoothstep(0.06, 0.1, c.r))
mixed = smoothstep(−0.2, 0, hue) · smoothstep(0.1, 0.2, B) · (1 − smoothstep(0.75, 1, m))
shore = mixed · min(max(0, 1 − B / 0.7), smoothstep(0.2, 0.75, m))
water = max(smoothstep(0.25, 0.75, m) · dark, shore, sea · min(1, 8 m) · enlarged)
enlarged = 1 − smoothstep(1, 2, texels of the 8K day map per pixel after the taps)
```

- **`m` decides,** not the colour: brown river water has the colour of bare soil, and dark green lakes that of forest. The
  step from 0.25 to 0.75 is the one that the values of the map and of the tiles are fitted to. It narrows the bilinear ramp between
  two texels to about half a texel, so a bank is soft over about 0.05° by the fine water map and 0.013° by the tiles. Half a value is
  half the glint.
- **Bright ground is no water,** whatever `m` says: snow, ice, salt and sand. Muddy river mouths are darker: the
  tiles' water off the Amazon, in the Río de la Plata and off the Yangtze stays below a brightness of 0.14. Bluish snow in shade is dark enough to count as water where `m`
  calls it water, and blue ice there would keep about a quarter of the glint; the map and the tiles are dry on the ice shelves.
- **At a shore of snow or ice the picture mixes both with the water** (`shore`), in texels that are too bright for water and darker than
  the snow; without a glint they would draw a closed dark line round every snowy shore in the reflection. Such ground is grey or
  bluish and lies where `m` is neither 0 nor 1. It glints by its share of water, the smaller one of two: what its brightness says, none from the
  0.7 of snow on, and what `m` says. The smaller one, because the snow in the forests of Siberia is dark enough by itself to pass for half water
  and would make the rivers in it twice as wide. Where `m` is 1 such ground is ice and stays without a glint, sand and soil are redder than grey, and
  dark rock is darker than a mix. The part does not depend on `enlarged`, because a small view has the line too. With the 8K maps it adds 172000 km²
  of reflection, 49000 of them on water of the exact map, with the tiles 37000 and 5000.
- **Blue ground beside water is water,** from an eighth of the range of `m` on in full, so a blue coast is as sharp
  as the picture draws it. The hue is a ratio, because deep ocean is almost black in NASA's day map, yet much bluer than dark
  land. Where the ground is almost black, `c.b + c.r` not much above 0.006, `m` takes the hue's place. The limit on red keeps
  blue ice out, whose hue is that of shallow sea but whose red is 0.1 and more, where shallow sea has about 0.01. With the
  fine water map this part adds 308000 km² of reflection, 260000 of them on water of the exact map, most along steep coasts and
  around islands.
- **Beside little water a part of the green counts as red** in the hue. The day map holds columns and rows of dark green texels without any
  red, whose hue would be that of the sea, and which between two texels with a little red would shine as a line one pixel wide. From `m` 0.35 to 0.5
  this ends, so that green shallows at a coast keep their glint.
- **The blue part only while the 8K map is enlarged:** in a smaller view one pixel holds an island and the sea around it, and its colour is
  blue as a whole, while the map's smaller levels know the share of water.

Over the real tiles, with the water of the night tiles and with that of the fine water map in its place:

| Figure | Night tiles | Water map | Exact map |
|---|---|---|---|
| Reflecting area, million km² | 363.0 | 363.2 | 362.9 |
| Too much, km² | 233000 | 744000 | – |
| Too little, km² | 122000 | 472000 | – |
| Mean of `water` where the exact map is all water, up to 66° latitude | 0.9999 | 0.9995 | 1 |
| Part of that area below one half | none | 0.02 % | – |
| Mean of `water` where the exact map has none, up to 66° latitude | 0.0004 | 0.003 | 0 |
| Part of that area above one half | 0.003 % | 0.08 % | – |

Means over boxes, with those of the fine water map alone (its step) and of the exact map:

| Place | Latitude | Longitude | Tiles | Water map | Exact map |
|---|---|---|---|---|---|
| Lake Victoria | 1.5° S to 0.5° S | 32.5° E to 33.5° E | 1.00 | 1.00 | 1.00 |
| Lake Superior | 47.4° N to 48.2° N | 88.5° W to 86.5° W | 0.98 | 0.98 | 0.98 |
| Lake Erie | 41.8° N to 42.4° N | 82° W to 80° W | 0.82 | 0.82 | 0.82 |
| Lake Albert | 1.2° N to 2° N | 30.6° E to 31.2° E | 0.55 | 0.55 | 0.55 |
| Lake Edward | 0.6° S to 0.1° S | 29.3° E to 29.8° E | 0.62 | 0.63 | 0.62 |
| Lake Kyoga, whose picture is dark green | 1.2° N to 1.7° N | 32.6° E to 33.3° E | 0.41 | 0.40 | 0.41 |
| Great Slave Lake, partly dark green, partly brown | 61° N to 62° N | 115° W to 113° W | 0.82 | 0.82 | 0.82 |
| South coast of Cuba | 19.8° N to 20.05° N | 77.5° W to 76° W | 0.53 | 0.52 | 0.52 |
| Río de la Plata, whose water is brown | 35.5° S to 34.5° S | 58° W to 56° W | 0.66 | 0.66 | 0.66 |
| Mouth of the Amazon, whose water is brown | 0° to 1° N | 50° W to 49° W | 0.87 | 0.87 | 0.87 |
| Mouth of the Yangtze, whose water is brown | 30° N to 32° N | 121.5° E to 123° E | 0.85 | 0.85 | 0.85 |
| Lake Chad's marsh with the open pool in it | 13° N to 13.5° N | 14.5° E to 15.2° E | 0.14 | 0.14 | 0.13 |
| Blue ice in the Transantarctic Mountains | 86° S to 85° S | 154° W to 153° W | 0.00 | 0.00 | 0.00 |
| North Greenland, in dark blue shade | 81° N to 82° N | 56° W to 55° W | 0.00 | 0.00 | 0.00 |

What the rule gets wrong:

- **Where the water map decides, banks are soft and narrow rivers pale:** without tiles, outside the window, and where a pixel has 2
  texels of a night tile and more; from 2^0.25 texels on it begins to take over. The map has 4096 texels round the globe, the
  small one beside tiles 1536, the night tiles 13500. With the fine map and with the tiles:

  | | Water map | Night tiles | The picture's own edge, the exact map |
  |---|---|---|---|
  | Coast of Mar del Plata, not blue: glint from 10 to 90 %, zoom 5 at 3840×2160 | 7.5 pixels | 4.3 pixels | 4.0 pixels |
  | The same at zoom 7 | 14.0 pixels | 8.0 pixels | 7.2 pixels |
  | Rivers up to 2 texels of the day tiles wide, between 12° S and 8° N in South America: glint on the river itself | 0.42 | 0.88 | 1 |
  | The same of 3 to 4 texels | 0.71 | 0.99 | 1 |
  | Light of the narrower and the wider ones, summed within 8 texels | 0.98 and 0.89 | 1.02 and 1.01 | 1 |

- **What the exact map holds wrongly** ([the water map](#the-water-map)) shows with and without tiles, because the ground's colour can
  only take the glint from bright ground.
- **Along ice and snow** a soft line darker than both sides stays, up to one texel of the 8K map wide. On eight cuts through shores of Siberia,
  Svalbard, Greenland and Antarctica its darkest light is 0.64 to 0.90 of that of the darker side with the 8K maps, and with the
  tiles 0.51 to 0.78 on seven of them. The eighth, through the front of the Filchner-Ronne Ice Shelf at 47° W, keeps a line of 0.30, because the exact map's water ends
  there before the ice begins.
- **Snow and ice beside water** glint in a strip along the shore by more than a tenth, on 354000 km² with the 8K maps and 78000 km² with the tiles. The strip is mostly
  one texel of the exact map wide, and at most 7, which are 2.7 of the 8K map: on an island in the Kara Sea at 79.54° N 76.89° E. On pale ground
  without snow it is at most 3, at salt lakes in Tibet (34.92° N 90.61° E) and in the Caspian's dead bay (45.46° N 53.46° E).
- **Scraps of water** much smaller than a texel show as soft faint spots of one or two texels ([the water map](#the-water-map)). Where one lies close to other water,
  and in the middle of narrow rivers and islets, the bilinear reading leaves a crest one pixel wide in the soft band. Where `m` is above 0.5, a column of dark
  texels without red inside a lake or river can still be a line a little brighter than the water, such as in a lake in Tibet at 35.57° N 91.18° E.
- **Along steep coasts** a shore that the picture draws dark blue or almost black glints where `m` still has an eighth of its
  range, less than one texel of the water map or of the night tiles inland.

**Uniforms.** `detailWindow` is the west column, the width in columns, the north row and 1, or 0 without a window; the width is
1 while only the column is drawn that the last window and the coming one share. `detailTile` is the side without the gutter
and the gutter, for the day and the night tiles. A tile's sampler is `(column mod 2) + 2 (row mod 2)`, so it keeps its sampler
in every window it belongs to. With `detailWindow.w` 0 the shader reads no tile and its result is the one without tiles.

**Coverage.** The share of the pixels that magnify the 8K map which the window covers, over 168 places at seven latitudes
from 60° S to 65° N (3840×2160 and, in brackets, 2160×3840):

| View | Mean | Worst place |
|---|---|---|
| Close-up | 88 % (95 %) | 27 % (66 %) |
| Horizon | 100 % (100 %) | 95 % (99 %) |
| Pitch 0, zoom 1.51 | 90 % (93 %) | 74 % (78 %) |
| Pitch 0, zoom 4 | 100 % (100 %) | 100 % (100 %) |

The low values are Close-up at high latitudes, where the view spans more longitude than two tiles: in landscape 97 to 100 %
from 60° S to 35° N, 92 % at 50° N and 34 % at 65° N. The rest shows the 8K maps.

**The folder.** `DetailFolder.qml` lists the folder once before the files of each window are requested and is destroyed with
its answer, so nothing watches the folder. It is the only user of the QML module `Qt.labs.folderlistmodel` and is created
dynamically: where the module is missing, the view logs one warning and shows the 8K maps.

`detailTileBase` is a URL: the `#`, `?` and `%` of the path are percent-encoded in it, and the path may hold any character.
The module's `FolderListModel` turns that URL into a local path and parses the path as a URL again, where `#` and `?` end it
and `%` before two hexadecimal digits is decoded. It would then list nothing, without an answer, or another folder. So
`DetailFolder.qml` gives it the address with its percent signs encoded once more wherever that one leads to a folder. An
address without a percent sign is listed once, another one up to twice.

After each of these the fine relief picture is held; as long as files are missing it is never given up.

| Folder | Picture | Log | Afterwards |
|---|---|---|---|
| none given, or it does not exist | 8K maps | nothing | not asked again until `detailTiles` or `detailTileBase` changes or the view is created anew |
| some of the 36 files are missing | 8K maps, no file requested | one warning with the number found | the same |
| it exists but cannot be listed | 8K maps, no file requested | one warning that names the folder | the same |
| all are there, but one of the window cannot be read or has another size | 8K maps; the other loads are given up | one warning, and Qt's own lines about a file it cannot read | the same |
| removed after a window was loaded | the window stays, the next one falls back to the 8K maps | nothing | the same |

Until every tile of a window is loaded, the 8K maps show in its place, with the small relief picture once that is loaded, so there is
never a gap.

## Solar eclipse

Upstream's eclipse shading (`occult()` and `moonShadow()`), with its geometry made precise enough for
the shadow to fall where it falls on the Earth ([decisions.md](decisions.md#planets-and-moon)). The
positions come from `package/contents/ui/shadow.mjs` ([development.md](development.md#shadow-module));
`P` is the unit normal of the shaded point, `k` = 0.2725076 the Moon's radius in Earth equatorial
radii:

```
Pe      = (P.x, (1 − e²) · P.y, P.z) / sqrt(1 − e² · P.y²)   // the point on the WGS 84 ellipsoid
u       = normalize(moonPos − Pe)                             // to the Moon's centre
s       = normalize(sunPos − Pe)                              // to the Sun's centre
sep     = atan(|u × s|, u · s)                                // their separation
ab      = asin(min(k / |moonPos − Pe|, 1))                    // the Moon's angular radius
total   = min(1, ab² / sunRadius²)
t       = clamp((ab + sunRadius − sep) / max(ab + sunRadius − |ab − sunRadius|, 1e−6), 0, 1)
hidden  = sep ≥ ab + sunRadius ? 0 : total · t² · (3 − 2t)   // occult(): the Sun's hidden fraction
eclipse      = hidden > 0 ? 1 − 0.985 · hidden^0.6 : 1        // at the surface
eclipseCloud = 1 − 0.985 · hidden                             // at the cloud shell
```

- **Look:** upstream's shading: the umbra keeps 1.5 % of the light (`ECLIPSE_DEPTH` 0.985), and the
  surface takes the hidden fraction with the exponent 0.6 (`ECLIPSE_SURFACE_EXPONENT`, one named
  constant), which widens the dark core around the umbra; the cloud shell takes it linearly. The
  surface term scales the lit colour and the glint ([Shading](#shading)), the cloud term the shell's
  light ([Clouds](#clouds)). Martin confirms the look on the 4K screens
  ([hardware-checklist.md](hardware-checklist.md)).
- **Geometry:** the separation from the cross and the dot product, because in float32
  `acos(u · s)` next to 1 steps by about 3.5·10⁻⁴ rad (`acos(1 − 2⁻²⁴)`), more than the umbra's
  angular radius; the
  direction to the Sun's centre from the point rather than the parallel `sunDir` (the Sun's parallax
  moves the shadow by tens of kilometres); the point lifted to the WGS 84 ellipsoid (`e²` =
  0.00669437999014), because the maps are geodetic and the sphere would move the shadow by tens of
  kilometres; the Moon's `k` and the Sun's true angular radius instead of upstream's 0.2727 and
  0.004653. Upstream's `occult()` and its constants are kept as they are.
- **Flag and pre-test:** `eclipseOn` is 0 outside an eclipse, and both terms return 1.0 before any
  other work. During an eclipse, `u · s < eclipseCos` means the point is outside the penumbra and
  nothing is hidden. Where nothing is hidden the surface term is exactly 1.0, not `pow(0, 0.6)`.
- **Limb pixels** shade the sphere point closest to their ray, as the surface does; the cloud shell
  uses its own unit normal `Ns`. A camera inside the cloud shell draws no shell and so no cloud term.
- **Precision:** the separation and the positions need `highp`: in a 16-bit `mediump` float `moonPos`
  (about 56 to 64 Earth radii) would step by 0.03 Earth radii, about 200 km. The term is `highp` in every compiled target ([Shader
  variants](#shader-variants)).

**Cost per pixel**, static counts of the compiled SPIR-V (`qsb -x spirv.100`, disassembled with
`spirv-dis`): `occult` 17 arithmetic operations and 4 library calls, `sunHidden` 12 and 8
(InverseSqrt, two Length, Normalize, Cross, Atan2, FMin, Asin), `eclipse` 6 and Pow, `eclipseCloud`
4. Outside an eclipse each term costs one uniform comparison and branch. During an eclipse, outside
the penumbra the pre-test stops each term after 10 operations and 3 calls; inside the penumbra a
globe pixel with the cloud shell does 68 operations and 25 calls for both terms. No texture is
sampled. The size of the compiled shader is in [Shader variants](#shader-variants).

## Auroras

Upstream's flat aurora on the Earth (`auroraMat` as `applyAurora` sets it up for the Earth: one shell,
its front faces, additive blending, the colour `colorLow` of layer 0), drawn by `earth.frag`
`auroraFlat()` from NOAA's OVATION grid ([aurora-data.md](aurora-data.md)). The grid and the ridge of
both ovals come in one 4096×19 picture of `aurora.mjs`, bound to the sampler `auroraMap` (binding 5):
the grid's 181 rows in ten blocks side by side, each 361 columns wide and 18 steps of latitude high (19
rows, neighbouring blocks share a row), and the ridge right of them
([aurora-data.md](aurora-data.md#the-grid-picture)).
`d`, `tca` and `m` are the pixel's ray and its closest approach ([Per-pixel work](#per-pixel-work)),
`t` in the noise arguments is `auroraTime`, and `noiseₙ` is upstream's value noise with its lattice
wrapped in x after `n` cells:

```
R       = AURORA_RADIUS = 1.010                      // upstream's SphereGeometry(1.010, …)
X       = camPos + (tca − sqrt(R² − m²)) · d          // the ray's near intersection with the shell
P       = X / R,  sP = P · sunDir
row     = clamp(90 − lat, 0, 180),  b = min(floor(row / 18), 9)                            // block
grid    = auroraMap at u = (361 b + lon + 0.5) / 4096, v = (row − 18 b + 0.5) / 19          // bilinear
I       = smoothstep(0.04, 0.45, grid)
pole    = P · poleN > 0 ? poleN : poleS
c       = acos(P · pole),  q1 = normalize(pole × (|pole.y| < 0.99 ? ŷ : x̂))
φ       = atan(P · (pole × q1), P · q1)               // magnetic longitude
mid, w  = ridge(φ), max(width, 0.012)                // two fetches of the ridge row, 16-bit mid
s       = (φ + 0.004 t) / 2π                          // magnetic longitude in revolutions
fold    = (noise₂₅(25 s + 0.04 t, 3.1) − 0.5) · 0.08 + (noise₆₉(69 s − 0.10 t, 7.7) − 0.5) · 0.014
x       = c + fold − mid
g1      = smoothstep(0.15, 0.45, noise₁₆(16 s + 1.7, 0.03 t))
k1      = 0.45 + 1.2 · noise₁₂₆(126 s − 0.25 t, 0.4 t)²
g2      = smoothstep(0.55, 0.8, noise₁₃(13 s + 5.3, 0.025 t))
arc     = exp(−((x + 0.25 w) / 0.0016)²) · g1 · k1 + exp(−((x + w) / 0.0016)²) · g2 · 0.7
diffuse = exp(−((x − 0.2 w) / (1.1 w))²)
a       = I^0.7 · (0.12 · diffuse + 1.7 · arc) · (1 − smoothstep(−0.24, 0.06, sP))
            · (1 + 0.8 · (1 − max(P · normalize(camPos − X), 0))³)   // night only, grazing boost
aurora  = encode((0.08, 1.0, 0.32) · a · 0.55)        // upstream's colour and strength
out     = min(encoded composite + aurora, 1)
```

- **Composition:** the term is added to the encoded output after the surface, the cloud shell and the
  glow are composed, as upstream's additive blending adds the shell's sRGB-encoded colour to the
  framebuffer. Both output sites carry it: globe pixels, antialiased limb pixels and glow-only pixels
  (rays passing the Earth inside the shell), so the auroras cover the limb at full strength as
  upstream's depth-tested front faces do. The shell lies inside `ATMOSPHERE_RADIUS`, so the globe's
  item rectangle and the black early exit are those without auroras.
- **Uniforms:** `auroraOn`, `poleN`, `poleS`, `auroraCapCos` and `auroraTime` come from `aurora.mjs`
  `auroraUniforms`, evaluated by `EarthView` for the auroras input and the body as latched by the last
  scheduler update, the committed grid (`AuroraLayer`, changed only by `commit()` in an update) and
  the scheduler's instant, so no uniform changes outside a scheduler update. `auroraOn` is 1 only with
  the auroras on, the Earth shown, a grid committed whose cap bound is not −2 (it has a cell of at
  least 4 %) and which is fresh (the scheduler's clock at most 30 minutes past its Forecast Time; a
  local test picture, without a Forecast Time, counts as fresh). Otherwise the term is skipped by one
  uniform comparison at each output site: the instruction stream of every other pixel is the one
  without auroras, so the picture is identical. `poleN` and `poleS` are `aurora.mjs`'s `POLE_N` and
  `POLE_S` (upstream's geomagnetic poles, 80.8° N 72.6° W and 80.8° S 107.4° E), the poles the ridge is
  computed around. `auroraCapCos` is the grid's cap bound while on, −2 while off.
- **Early exits,** each before any fetch and each exact (the term is 0 there in upstream's shader
  too): the ray misses the shell (`tca ≤ 0` or `m ≥ R`) or the camera is inside it (`|camPos| ≤ R`;
  upstream draws the shell's front faces only, and `MIN_DISTANCE` 1.004 lets a camera come that close,
  at `zoom · tan(fov / 2)` above 7.04); the day side, `sP ≥ 0.06`, where `dark` is exactly 0
  (smoothstep's upper edge; upstream discards there); outside the cap, `max(P · poleN, P · poleS) <
  auroraCapCos`: the cap bound includes `CAP_MARGIN_DEG` = 1.5°, one cell diagonal, so no bilinear
  lookup outside it reaches a cell of at least 4 %, and below that byte (10) `I` is exactly 0. After
  the grid fetch, `I < 0.002` returns 0, upstream's discard floor.
- **Per pixel:** with the term off, one uniform comparison and no fetch. Rays that miss the shell, a
  camera inside it, the day side and points outside the cap: no fetch. Below the floor: one fetch.
  Above it: three fetches (the grid and the two ridge texels) and five noise calls of four hashes
  each. Every fetch is a `textureLod` at level 0 (the picture has no mip chain).
- **Deviations from upstream** ([decisions.md](decisions.md#auroras)): the pattern's noise is
  periodic in magnetic longitude: each noise takes `n · s`, with `n` the integer nearest to upstream's
  frequency per revolution (4, 11, 2.5, 20 and 2 per radian give 25, 69, 16, 126 and 13; the shader's
  `AURORA_FOLD1_N`, `AURORA_FOLD2_N`, `AURORA_GAP1_N`, `AURORA_KNOT_N`, `AURORA_GAP2_N`), and its lattice
  wraps after `n` cells, so magnetic longitude −180° and +180° give the same value; upstream's
  `phi · 4` jumps there. Longitudes are looked up at texel centres, so cell L is sampled at longitude
  L and column 360 (column 0 repeated) closes the 0°/360° seam; upstream's `fract(lon / 2π)` is half
  a texel off. The phase `auroraTime` is the file's Observation Time modulo 3600 s (0 for a local
  test picture), so the pattern stands still between two files and each file shows a new
  arrangement; upstream advances it with the clock. Upstream draws the Earth's flat auroras on one
  shell too (`applyAurora` shows only layer 0).
- **Other views:** the Earth & Moon view draws the same term on its Earth with the same uniforms.
  With another body or the Sun shown, the globe's effect is hidden, `auroraOn` is 0 and the layer holds
  no grid; nothing is drawn.
- **Precision:** the term is `highp` in every compiled target, as the whole shader is ([Shader
  variants](#shader-variants)); the hash's `sin` takes arguments up to about 5·10⁵ (with `auroraTime`
  up to 3600), which a `mediump` `sin` would destroy.

**Cost per redraw.** Pixels and fetches of the term for one redraw, at 2026-12-22 01:30 UTC, from
rays cast every fourth pixel in each direction over the globe's item and scaled up (a scratch model
of the shader's exits, lookup and floor on `camera.mjs` and `aurora.mjs`; the counts are estimates at
that resolution). The strong grid is upstream's `synthOvation(7)`, the weak one `synthOvation(2)`
(peak 40 %). Landscape is 3840×2160, portrait 2160×3840; where one figure is given both orientations
agree. Fetches per item pixel = (one-fetch pixels + 3 × pattern pixels) / item pixels:

| View | Globe item | Shell pixels | One fetch, k = 7 | Fetches and pattern, k = 7 | Fetches per item pixel, k = 7 | k = 2 |
|---|---|---|---|---|---|---|
| Whole Earth over 52° N 75° W | 1386×1386 | 1437552 | 364720 | 195184 | 0.495 | 0.272 |
| Whole Earth over Prague | 1386×1386 | 1437552 | 294960 | 162144 | 0.407 | 0.218 |
| Horizon at Prague, landscape | 3840×1104 | 3391168 | 578256 | 2812912 | 2.127 | 0.265 |
| Horizon at Prague, portrait | 2160×1944 | 3895072 | 1224576 | 2670496 | 2.200 | 0.186 |
| Horizon at Tromsø (69.65° N 18.96° E), landscape | 3840×1104 | 3391168 | 3391168 | 0 | 0.800 | 0.897 |
| Horizon at Tromsø, portrait | 2160×1944 | 3895072 | 3895072 | 0 | 0.928 | 0.928 |
| Close-up at Tromsø, landscape | 3840×1527 | 4589120 | 3573968 | 647136 | 0.941 | 0.819 |
| Close-up at Tromsø, portrait | 2160×2367 | 4823648 | 4445648 | 305568 | 1.049 | 1.259 |
| Side View at Prague, landscape | 2262×2160 | 4463872 | 1109024 | 642768 | 0.622 | 0.316 |
| Side View at Prague, portrait | 1422×2796 | 2987408 | 1142304 | 441040 | 0.620 | 0.415 |
| Far Out at Prague | 672×672 | 336768 | 65216 | 36144 | 0.385 | 0.207 |
| Earth & Moon, landscape | 678×678 | 341376 | 656 | 1888 | 0.014 | 0.000 |
| Earth & Moon, portrait | 383×383 | 107984 | 192 | 576 | 0.013 | 0.000 |

The worst case is Horizon looking at the lit oval: 2.2 fetches per item pixel and the pattern on up
to 2.8 million pixels; from Tromsø, inside the strong oval's polar cap, the view looks into the cap,
where the grid is below the floor, so every night-side pixel takes its one fetch and none the
pattern. Compiled the same way without the term's functions and calls, `earth.frag.qsb` would be
26991 bytes; most of the difference to its size ([Shader variants](#shader-variants)) is compression.

## Lunar eclipse

During a lunar eclipse the Earth's shadow darkens the Moon and lights it with a reddish glow, on the
night sky's Moon ([The Moon and the planets](#the-moon-and-the-planets)) and on the
[Earth & Moon view's Moon](#the-earth--moon-views-moon) alike: both are drawn by `shaders/body.frag`
with the same uniforms. The term is upstream's (`planetMat`'s `shadowR` block,
`reference/earth-now/web/index.html` 589–595, with `occult()` as for the [solar
eclipse](#solar-eclipse)); the geometry comes from `shadow.mjs` `lunarShadowGeometry`
([development.md](development.md#shadow-module)), whose Moon and Sun are the solar eclipse's
positions. Per surface point `P` of the Moon (Moon radii, the Moon's body frame), with `mu0` the
Sun's cosine of the lighting:

```
toE    = shadowPos − P                                         // to the Earth's centre
u      = toE / |toE|
sep    = atan(|u × shadowSunDir|, u · shadowSunDir)            // the Earth's and the Sun's centres apart
hidden = occult(asin(clamp(shadowRadius / |toE|, 0, 1)), shadowSunRadius, sep)
glow   = (0.55, 0.16, 0.06) · smoothstep(0.85, 1, hidden) · max(mu0 + 0.15, 0) · 0.22
colour = albedo · (light · (1 − hidden) + night + glow)
```

- **Uniforms** (`skybodies.mjs` `moonEclipseUniforms`, turned to the Moon's body frame with the same
  matrix as its orientation): `lunarEclipseOn` (the flag), `shadowPos` (the Earth's centre seen from
  the Moon's centre, Moon radii), `shadowSunDir` (the unit direction to the Sun from the Moon's
  centre), `shadowRadius` (the Earth's radius times `DANJON_ENLARGEMENT` = 1 + 1/85, Moon radii) and
  `shadowSunRadius` (the Sun's angular radius seen from the Moon, radians).
- **Danjon's enlargement:** the Earth's atmosphere makes the shadow larger than the solid Earth's;
  as NASA's lunar-eclipse figures, the Earth's radius is enlarged by 1/85, here as seen from each
  point of the Moon. The shading's umbra edge passes the point nearest the shadow's axis within 4.7 s
  of the info line's rule ([settings.md](settings.md#info-line)).
- **Flag:** `lunarEclipseOn` is 1 while `lunarShadowGeometry(t).penumbral` holds: the Moon on the
  anti-solar side with its centre less than the penumbra's radius, the Moon's radius and 0.01 Earth
  radii (`LUNAR_FLAG_MARGIN`) from the shadow's axis. The Node test finds no shaded point outside the
  flag (the farthest lies 0.0001 Earth radii beyond penumbra plus Moon radius). Outside it the term
  does not run and the colour is exactly the one without it: every Moon reference image stays
  byte-identical.
- **Where the disc is and where the shadow is:** the disc's place, size and orientation come from
  `astronomy.mjs`'s Moon, the shadow's geometry from the shadow module's Moon and Sun (at TT); the two
  Moons agree within the bound of the shadow module's frame-consistency test.
- **Precision:** the separation from the cross and the dot product (float32 `acos` next to 1 steps by
  more than the Sun's angular radius); `highp` in every target, as for `earth.frag`.

**Cost per pixel**, static counts of the compiled SPIR-V (`spirv-dis`): with the flag off one uniform
comparison and branch; `lunarShadow` 8 arithmetic operations and 8 library calls (two Length, Cross,
Atan2, FClamp, Asin, SmoothStep, FMax) plus `occult` 17 and 4, inside the penumbra and in the umbra
alike, and no texture fetch. The compiled `body.frag.qsb` also holds the halo and the rings of
[other bodies](#other-bodies); its size is in [Shader variants](#shader-variants).

**Measured** by `tests/render/tst_earthmoon.qml` on a grey Moon map at the greatest eclipse of
2025-03-14: the mean linear luminance of the view's Moon in totality is 0.0434 (landscape) and 0.0445
(portrait) of the same Moon without the term, reddish (linear R, G, B in portrait 0.0234, 0.0068,
0.0025), the night sky's Moon 0.0419; at the full Moon of 2025-04-13 the term changes no pixel.

## Clouds

Upstream draws the clouds as a sphere of radius 1.006 (`SphereGeometry(1.006, …)`, front faces only,
normal blending, no depth writes) between the Earth and the atmosphere. Here the same shell is
intersected in the same pass, `cloudShell()`, with `CLOUD_RADIUS` = 1.006, wherever its silhouette
coverage is above 0 (step 2 of [Per-pixel work](#per-pixel-work)):

```
t       = tca − sqrt(R² − m²)                 // the ray enters the shell (R = CLOUD_RADIUS)
Ns      = (camPos + t · d) / R                 // for m ≥ R (limb pixels): the shell point closest to the ray
a       = cloudSoftAt(uv(Ns))                  // footprint-filtered at the shell point, soft where the map is enlarged
sunNs   = dot(Ns, sunDir)
light   = smoothstep(−0.12, 0.25, sunNs) · eclipseCloud(Ns)   // the solar eclipse at the shell
col     = mix((0.02, 0.025, 0.04), (1, 1, 1), light)
tw      = smoothstep(−0.12, 0.02, sunNs) · (1 − smoothstep(0.02, 0.2, sunNs))
col     = mix(col, (1.0, 0.62, 0.38), tw · 0.7)   // clouds at the terminator lit warm
alpha   = a · mix(0.25, 0.95, light) · shellCoverage
```

The clouds are white in sunlight and nearly opaque there (alpha up to 0.95), dark blue-grey and at
most a quarter opaque on the night side, and warm-tinted where the Sun is just below to just above
the horizon. The shell is composited over the surface, and the glow over both (see
[Colour](#colour) for the blend space).

- **Map:** an ordinary picture, or one packed by `cloudpack.mjs` ([Textures](#textures)); both are drawn alike. Where the map is
  enlarged the shell is drawn through a soft filter ([Filtering](#filtering)).
- **Camera inside the cloud shell** (`|camPos|` ≤ 1.006, very close views): upstream's front faces
  are then behind the camera and its back faces culled, so no shell is drawn; the shader takes no
  shell sample. The surface's cloud shadow and cover remain.
- **Solar eclipse:** the shell's light is scaled by `eclipseCloud(Ns)`, the hidden fraction of the Sun
  at the shell point taken linearly ([Solar eclipse](#solar-eclipse)).
- **No drift:** upstream lets its static clouds drift slowly in longitude; the bundled clouds here stand
  still over the map ([decisions.md](decisions.md#bundled-clouds)), so nothing in the cloud layer
  depends on time and the clouds never cause a redraw of their own.

## Atmosphere

Upstream draws the atmosphere as a second sphere of radius `ATMO` = 1.03 (back faces, additive,
depth-tested against the opaque Earth, without depth writes). Here the same glow is computed in the
same pass, `atmosphereGlow()`, for every pixel whose ray passes within `ATMOSPHERE_RADIUS` = 1.03 of
the centre but does not fully cover the Earth (the shader's constant has the value of `camera.mjs`
`ATMOSPHERE_RADIUS`, which sizes the effect rect to the shell). For the ray `d` from `camPos`:

```
t      = max(tca, 0)                          // closest approach along the ray
closest = camPos + d · t
h      = (|closest| − 1) / (ATMOSPHERE_RADIUS − 1)
glow   = pow(clamp(1 − h, 0, 1), 3) · smoothstep(0.0, 0.08, t)
s      = dot(normalize(closest), sunDir)
lit    = smoothstep(−0.2, 0.25, s)
col    = mix((1.0, 0.42, 0.18), (0.32, 0.6, 1.0), smoothstep(−0.06, 0.18, s))
glowColor = col · glow · lit · 1.5
```

The ray's deepest point above the surface sets the strength, falling off cubically to zero at the
shell's outer radius; the Sun's elevation there sets the colour, blue over the day side and warm at
the terminator, and the brightness, dark over the night side.

- **Composition:** upstream's back faces lie behind the Earth wherever the ray hits it, so a fully
  covered pixel gets no glow. A pixel that misses the Earth shows the glow alone over the black
  background; an antialiased limb pixel shows `color · coverage + glowColor · (1 − coverage)`.
- **Camera inside the shell** (close views, `|camPos|` < 1.03): the effect rect is the whole item.
  Rays that point away from the Earth (`tca ≤ 0`, every ray above the local horizontal) have
  `t = 0` and no glow, as upstream's `smoothstep(0, 0.08, t)` makes them; the shader returns black
  for them before any other work. Rays between the horizon and the horizontal glow, fading in over
  the first 0.08 Earth radii of `t`.

## Night sky

With `nightSky` on (the default; the settings page's [Night sky](settings.md#night-sky) switch,
configuration entry `NightSky`, [camera.md](camera.md#configuration-entries)), `EarthView` loads `NightSky.qml` above the globe item. It is the container of the night-sky items and
holds their shared inputs: the camera uniforms for the whole view (`camera.mjs` `shaderUniforms()`
with the item's full rect), the sky matrix of the instant (`sky.mjs` `skyMatrix()`: precession from
J2000.0 to the date, then the rotation by −GMST) and upstream's exposure for the camera (`sky.mjs`
`exposure()`: `dark`, `deep`, the star exposure, 2.2 on the day side and up to 60.2 in deep night, and
the Milky Way strength `0.085 · deep`). Its items are `MilkyWay.qml`, the [Milky Way](#milky-way),
above it `StarField.qml`, the stars, above them `SkyBodies.qml`, [the Moon and the
planets](#the-moon-and-the-planets) (loaded only while the Earth is shown, `NightSky.bodiesOn`), and, while the constellations are on, `SkyLabels.qml` over them,
the [constellations and deep-sky objects](#constellations-and-deep-sky-objects) with the names of the
Moon and the planets. `shaders/earth.frag` and `earthEffect` are the same with the night sky on or
off.

**Composition.** The night-sky items draw with `blending: true` and output alpha 0, so Qt Quick's
premultiplied blending adds their colour to what lies below: the globe item's opaque black outside the
disc, the atmosphere glow next to the limb, and for the stars the Milky Way, which is declared first
and so drawn first. The one exception is the Moon's disc: it is drawn over what lies below
(premultiplied alpha equal to its coverage), so it hides the stars, the planets, the Milky Way and the
atmosphere glow behind it; apart from the Moon's disc the night sky never darkens a pixel. Another
body shown instead of the Earth is drawn by `bodyEffect` above the night sky in the same way
([Other bodies](#other-bodies)). The Earth
hides a
star with the renderer's own limb coverage: for the ray through the pixel's centre,
`coverage = tca > 0 ? clamp(0.5 + (1 − m) / (pixelAngle · tca), 0, 1) : 0` with
`pixelAngle = planePerPixel / |q|`, exactly as `earth.frag` antialiases the limb, and the star's
light is multiplied by `1 − coverage`. A pixel fully on the Earth's disc therefore gets nothing, a
star setting behind the limb fades continuously, and a star just outside the lit limb adds onto the
glow.

**Star records.** `contents/textures/star-table.png` holds 9096 stars, sorted by V magnitude, in an
opaque 8-bit RGB image of 4096×7 texels: 1365 records per row, 3 texels each — RA as
`round(RA / 360° · 2^24) mod 2^24` and Dec as `round((Dec + 90°) / 180° · (2^24 − 1))` (24 bits, red
the high byte), then `[round((V + 2) · 25), round((B−V + 0.5) · 100), 0]`; the positions are at the
epoch J2030.0 in the J2000.0 equinox (`data/sky-tables.mjs`, [development.md](development.md#night-sky-data)).
The width keeps the image out of Qt Quick's texture atlas ([Textures](#textures)).
The image is loaded with `smooth: false` and `mipmap: false` and sampled at texel centres, so the
vertex shader reads the bytes exactly.

**Meshes.** A `GridMesh` has 16-bit indices, so one mesh holds at most 65,536 vertices. Each star
takes 4 vertex columns of a grid of resolution `(4·N − 1, 1)`, 8 vertices: column 0 collapses onto
the quad's top-left corner, columns 1 and 2 are its left and right edges and column 3 collapses onto
its bottom-right corner, so the cells between quads have no area. The 9096 stars make two meshes of
8192 and 904 stars. `shaders/stars.vert` reads a star's record from the table (three
nearest-filtered `textureLod` fetches per vertex), decodes it and places the quad;
`shaders/stars.frag` shades its pixels. Both declare the same uniform block, which `ShaderEffect`
requires.

**Star image.** Upstream draws each star as a point sprite of size
`1.7 + log2(1 + max(lum − 0.6, 0))` pixels with the peak `min(lum^0.7, 1)` and the colour ramp from
B−V (blue-white at −0.3 to orange-red at 1.7), where `lum = exposure · 10^(−0.4 · V)`. Here the
sprite's flux, `peak · 1.4977488 · (size / 2)²`, is spread as a Gaussian of the sprite's full width
at half maximum, `0.675 · size`, with a sigma of at least `minSigmaPx` = 0.7 logical pixels
(`StarField.qml`), and each pixel gets the Gaussian integrated over its area (the normal CDF from
Abramowitz–Stegun 7.1.26). A star's summed brightness is therefore the same wherever it falls on the
pixel grid, so stars neither twinkle nor step as the sky turns. The size and the minimum sigma are
multiplied by `sizeScale`, which is the screen's device pixel ratio, so the whole image scales with
the ratio and its flux with the area. A quad covers the star out to where its Gaussian falls below
1/1024 of the peak, plus one pixel. A star is not drawn (its quad lies outside the item) when it is
behind the camera, when the ray to it passes inside the Earth by more than twice its drawn radius,
or when its flux is below 10⁻⁴; at the exposures of upstream's rule every star has more flux than
that, so all 9096 are drawn wherever the Earth does not hide them.

**Positions.** A star's direction is `latLonToVec(Dec, RA)` mapped by the sky matrix to the
Earth-fixed frame. Stars are at infinity: only the direction is projected, so they keep their place
as the camera moves (upstream places them on a sphere of radius 400 around the Earth).

**Updates.** The star items change what they draw only on the scheduler's updates. `EarthView`
activates the loader from the `nightSky` value latched in `onFrameRequested`, and `NightSky` latches
whether it is shown (star table and globe textures loaded, inputs present) in its `update()`, which
the same handler calls; the meshes' uniforms follow the time and camera that the scheduler writes. A
change of `nightSky` while paused therefore draws nothing until the next update, and the star table
reaching `Image.Ready` asks the scheduler for one update. The night-sky items own no timer,
animation or clock read. With `nightSky` off there is no `NightSky` item, and neither the star table,
the Milky Way map nor the Moon map is loaded.

**Cost per frame**, computed from the shipped table and the mesh layout (at the fallback place,
2024-12-21 00:00 UTC; fragments counted as the quad area on screen):

| | Value |
|---|---|
| Vertices, draw calls | 72,768 in 2 draw calls |
| Vertex texture fetches | 218,304 (3 per vertex); none per fragment |
| Stars on screen, Whole Earth 3840×2160 / 2160×3840 | 292 / 297 (day), 292 / 298 (night) |
| Fragments, Whole Earth 3840×2160 / 2160×3840 | 8,270 / 8,416 by day, 13,186 / 13,920 by night |
| Fragments, Horizon 3840×2160 / 2160×3840 | 16,302 / 17,225 by day, 25,585 / 27,289 by night |

The globe item shades its whole bounding box on every frame, 8,294,400 pixels at most at
3840×2160; the stars add well under 1 % of that. How often frames are drawn with the night sky on is
in [pacing.md](pacing.md#the-schedulers-sky-term).

**Measured** by `tests/render/tst_starfield.qml` ([Render tests](#render-tests)) in 960×540 and
540×960 frames on Mesa llvmpipe:

- No pixel of the Earth's disc changes (84,848 disc pixels in each orientation) and no pixel gets
  darker; in the camera-inside-the-shell view none of 292,644 ground pixels changes.
- A V 3.96 star 1.5 px outside the lit limb turns the glow's (132, 176, 221) into (183, 226, 255).
- A V 2.56 star setting behind the dark limb keeps 0.503 of its light with its centre on the limb,
  changes by at most 0.080 of its light per 0.25 px step and keeps 0.0006 four pixels behind the limb.
- Over sub-pixel rotations of the sky a faint star's summed brightness varies by a median of 0.52 %
  (landscape) and 0.56 % (portrait); the 95th percentiles are 0.85 % and 0.97 %.
- Faint stars have a per-axis RMS radius of 0.755 px (a pixel-integrated Gaussian of sigma 0.7 gives
  0.757); with `sizeScale` 2, 1.426 px and 4.00 times the flux.
- Star centroids lie within 0.002 px (95th percentile) of the precessed direction; the unprecessed
  direction lies 6.65 px away on average.
- From deep night to the day side the flux ratio is 10.23 against upstream's 10.14
  (`(60.2 / 2.2)^0.7`).
- A red star (B−V 1.58) has a linear red-to-blue ratio of 2.12, a blue one (B−V −0.23) 0.71.

### The Moon and the planets

`SkyBodies.qml`, between the star field and the constellations in `NightSky`, draws the Moon and the
seven planets at their directions as seen from the camera. Its computations are in the pure module
`skybodies.mjs` ([development.md](development.md#sky-bodies-module)); the positions, rotations, radii
and distances come from `astronomy.mjs`'s "Other bodies" functions.

**Directions from the camera.** The camera stands several Earth radii out, so the Moon's direction
from the camera differs from its direction from the Earth's centre: the Moon is placed at
`M − P` (its centre `M` from `moonPositionEarthFixed`, the camera position `P`), a planet at
`skyMatrix(t) · planetGeocentricJ2000(t) − P`. Over January 2026 (every 10 minutes, at Prague Castle,
0° N 0° E and Sydney, both 4K orientations) the Moon's parallax from the camera reaches 5.95° in Far
Out, which moves its image by up to 579 px against its direction from the Earth's centre (Whole Earth
274 px, Side View 225 px, Close-up 140 px, Horizon 69 px); for the planets it stays below 0.011°.

**The Moon.** A lit, textured disc drawn by `shaders/body.frag` on a `ShaderEffect` sized to the
Moon's screen rectangle (the sphere-rect rule of `globeScreenRect` with a 2 px pad, clamped to the
item): per pixel the view ray against the unit sphere in Moon radii, with the limb coverage of
`earth.frag`; the hit point mapped to the equirectangular Moon map (longitude 0 at the
centre, east to the right), read at the level of detail of the pixel's footprint;
the colour decoded to linear light and lit with upstream's body material (Earth Now `planetMat` with
the Moon's values of `moonMat`): Minnaert light with `rough` = 0.55 and the night-side ambient
(0.0045, 0.006, 0.009), without earthshine. The uniforms (`skybodies.mjs` `skyMoon()`) are in Moon
radii in the Moon's body frame: `R = skyMatrix(t) · bodyToIcrf("moon", t)` turns the body frame to the
Earth-fixed frame, and the camera, its axes, the renderer's Sun direction and the Earth's centre are
turned back by `Rᵀ`. The Moon therefore shows its true phase as seen from the camera and its true
face turned the right way: from the Earth's centre its disc centre lies within 0.02° in longitude and
0.01° in latitude of JPL Horizons' sub-observer point, and the position angle of its north pole within
0.01° (`astronomy.mjs` turns the Moon with the IAU lunar rotation model and its periodic terms).
The Earth in front hides the Moon per pixel: along the same ray the shader computes the Earth's limb
coverage (`earthPos`, `earthRadius` in Moon radii) and draws
`vec4(colour · a, a)` with `a = coverage · (1 − earthCoverage)`, so no pixel of the Earth's disc
changes and the Moon sets behind the limb with an antialiased edge. The Moon is drawn by day too.

**The Moon map.** `contents/textures/moon-sky.jpg` holds a 1024×512 map as its northern and its southern
half side by side, 2048×256 pixels, which keeps the picture out of Qt Quick's texture atlas
([Textures](#textures)) with the map's own texels at every mip level. `body.frag` reads it with the
uniform `mapHalves` 1 (`mapTexSize` is the whole map's size; the maps of the other bodies are whole
maps, `mapHalves` 0): one `textureLod` tap where both mip levels it blends lie clear of the halves'
edges. Within a texel of the equator the rows to blend lie in different halves, so it takes one tap per
half and level at the rows' centres and blends them with the filter's weights; on the levels with a
single row it averages the two halves. Measured against the whole map in one picture, on discs of 4 to
1300 px from three sides, no pixel differs by more than 2 of 255. The map is an invisible
mipmapped `Image`, bound to the body sampler only; the ring sampler holds Qt's dummy texture
([Other bodies](#other-bodies), Samplers). It is requested in the first update at which the Moon is in frame and visible (any
part of its disc not hidden by the Earth) and kept from then on while the night sky is on; reaching
`Image.Ready` asks the scheduler for one update, from which the Moon is drawn (latched in `update()`).
A map that ends in `Image.Error` logs one warning ("SkyBodies: the Moon map failed to load") and is
not retried; the Moon is then not drawn.

**The planets.** Each planet is a point with the star image of `stars.vert` for its visual magnitude
at the stars' exposure (`skybodies.mjs` `starImage()`, the same `lum`, `peak`, size, flux, sigma and
radius, `sizeScale` the device pixel ratio). The magnitudes are geocentric, from the distances and the
phase angle of `bodyState` with Astronomy Engine's models (within 0.18 mag of Horizons' `APmag`). Each
point is a small `ShaderEffect` (`shaders/skypoint.frag`) that integrates the Gaussian over each device
pixel as `stars.frag` does and multiplies it by `1 − coverage` with the Earth's limb coverage of the
pixel's ray through the whole view, so a planet setting behind the limb fades like a star. A point is
not drawn by the stars' rule: behind the camera, passing inside the Earth by more than twice its
drawn radius, or with a flux below 10⁻⁴ (no planet falls below it in 2026, Neptune by day has a flux
of 0.011). Its linear colour is warm white for Mercury (1, 0.95, 0.88), Venus (1, 0.97, 0.9), Jupiter
(1, 0.95, 0.85) and Saturn (1, 0.92, 0.75), orange for Mars (1, 0.72, 0.5) and blue-white for Uranus
(0.8, 0.95, 1) and Neptune (0.7, 0.8, 1). In 2026, Venus at its brightest (−4.87) is a point of
9.3 px with a flux of 32 by day and 14.1 px with 74 in deep night, Jupiter at its brightest (−2.68)
6.4 px (flux 15) and 11.2 px (flux 47); the planets' discs are at most 0.91 px wide.

**Drawing order** inside `NightSky`: the Milky Way, the stars, the planets, the Moon (declared after
the planets, so its disc hides a planet behind it), then the constellations and the names. The names
of the Moon and the planets are laid out with the constellations' texts
([Constellations and deep-sky objects](#constellations-and-deep-sky-objects)).

**Updates.** `SkyBodies` computes only in its `update()`, which `NightSky.update()` calls on each
scheduler update before the constellations lay out: the Moon (`skyMoon()`), the planets
(`planetPoints()`) and the anchors of their names (`bodyLabelAnchors()`), 0.24 ms per update on the
development computer (AMD Ryzen 9 5900X, an hour of a night orbit). No binding computes geometry, and
the item owns no timer, animation or clock read. The Moon's motion by day enters the scheduler's
interval ([pacing.md](pacing.md#the-moons-day-term)).

**Cost per frame.** The Moon's `ShaderEffect` shades its rectangle: about 41×40 pixels in Whole Earth
at 3840×2160 (20.8 to 37.8 px across in the built-in views), one texture fetch per pixel of the
disc. Each drawn planet shades a square of twice its drawn radius plus one pixel, for Venus in deep
night at 3840×2160 34×34 pixels; the planet items hold no texture.

**Measured** by `tests/render/tst_skybodies.qml` ([Render tests](#render-tests)) in 960×540 and
540×960 frames on Mesa llvmpipe:

- The Moon at the limb (Whole Earth over 0° N 0° E, 2026-01-23 02:45 UTC): 97 pixels of the Moon's
  rectangle lie on the Earth's disc (m² < 0.995) and none of the 87,592 disc pixels changes; 48 pixels
  of the Moon change outside the disc.
- The Moon's phase on a uniform grey map: a crescent (phase angle 136.6°) has a lit share of 0.110
  of its disc against an illuminated fraction of 0.137 (the Minnaert light fades towards the
  terminator), a gibbous Moon (46.2°) 0.847 against 0.846; the bright limb points within 0.38° of
  the projected Sun direction.
- Venus over Sydney (2026-05-19 17:00 UTC): its light's centroid lies within 0.001 px of its place,
  its summed light is 0.9997 of its flux, and 4.11 times that at `sizeScale` 2.
- A planet behind the Earth changes no pixel.

### The Earth & Moon view's Moon

In the [Earth & Moon view](camera.md#the-earth--moon-view) a second `ShaderEffect` in `EarthView`
(`viewMoon`) draws the Moon with `shaders/body.frag` at its true distance, size, phase and orientation
for the view's camera. Its rectangle and uniforms are those of the night sky's Moon: `EarthView` calls
`skybodies.mjs` `skyMoon()` with the view's camera parameters once per scheduler update, so there is
one Moon geometry for both. The globe is drawn by `earth.frag` with the same camera parameters.

- **Above the night sky:** the item is declared after the night sky's loader, so its disc covers the
  stars, the Milky Way, the planets, the constellation lines and the names behind it; outside the
  disc its premultiplied output is transparent. The night sky's Moon is not drawn in this view and its
  map is not requested there (`SkyBodies.moonSuppressed`); the Moon's name, with the constellations
  on, stays and is anchored to the same Moon.
- **Its map:** the night sky's Moon map, `moon-sky.jpg` (its halves side by side, with mipmaps), in an invisible
  `Image` (`viewMoonImage`) whose source is set only while the last scheduler update showed the view
  and is cleared on leaving it, bound to the body sampler only; the ring sampler holds Qt's dummy
  texture ([Other bodies](#other-bodies), Samplers). Reaching `Image.Ready` asks for one update, from which the Moon is
  drawn (latched once per update); `Image.Error` logs one warning ("EarthView: the Moon map failed to
  load") and the view shows no Moon. When the night sky's Moon already holds the map, both `Image`s
  share one GPU texture ([Textures](#textures)).
- **Drawn:** only while the view is active, the map is ready and the Moon's rectangle is in frame and
  not empty; during a [lunar eclipse](#lunar-eclipse) with the Earth's shadow on it.

**Measured** by `tests/render/tst_earthmoon.qml` at 1920×1080 and 1080×1920 (the grey fixture maps):
the circles fitted to the limbs of the Earth and the Moon lie within 0.5 px (centres) and 1 px (radii)
of `camera.mjs` `projectToScreen` of the view's camera, at a gibbous Moon (2026-01-29 18:00 UTC: the
Earth 162.1 px and the Moon 32.4 px in radius in landscape, 91.6 px and 18.1 px in portrait) and at a
crescent; the Earth's limb shows no step at 160 Earth radii. With the night sky on and off at the
crescent in deep night (a white Milky Way map), none of the 2738 (landscape) and 793 (portrait) pixels
fully on the Moon's disc changes, while 4312 of 4323 and 2474 of 2474 sky pixels around it do.

**Cost per frame** at 3840×2160 over the synodic month around the eclipse of 2025-03-14 (the Node
test's month): the Moon is 59.1 to 66.2 px in radius (a rectangle of at most 137×137 pixels, one
texture fetch per pixel of the disc), the Earth 302.7 to 327.8 px; at 2160×3840 33.2 to 37.2 px and
170.3 to 184.4 px.

## Milky Way

`MilkyWay.qml` is the first item of `NightSky`, under the star field: one `ShaderEffect` over the whole
view with `shaders/milkyway.frag`, and an invisible `Image` of `contents/textures/milkyway.ktx`
([Textures](#textures)). It takes the night sky's camera uniforms, the stars' sky matrix
(`skyToEarth`, the same uniform the star shaders get), `dark`, `deep` and the Milky Way strength.

**Per pixel**, `shaders/milkyway.frag`:

1. The view ray through the pixel centre, `q = camForward + a · camRight + b · camUp` with
   `(a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw`, and `d = q / |q|`.
2. The Earth's coverage of the pixel, exactly as in [Per-pixel work](#per-pixel-work) step 2 and as the
   stars use it. A pixel the Earth covers fully returns `vec4(0)` before any texture sample, so no
   pixel of the Earth's disc changes.
3. The J2000.0 sky direction `s = (vec4(d, 0) · skyToEarth).xyz`, the transpose of the stars'
   rotation, so the map turns with the stars and is precessed like them;
   `RA = atan(−s.z, s.x)`, `Dec = asin(s.y)`.
4. One `textureLod` at level 0 at `u = fract(RA / 360°)`, `v = 0.5 − Dec / 180°` (the map convention:
   RA grows to the right, north at the top); `fract` wraps `u` because a `ShaderEffect` texture is
   clamped to its edges. Linear filtering, no derivatives.
5. The texel decoded from sRGB, then
   `texel · MILKY_WAY_SCALE · strength · (1 − coverage)` with `MILKY_WAY_SCALE` from
   `data/sky-tables.mjs` (the linear value of a full texel) and `strength = 0.085 · deep`
   (`sky.mjs` `exposure().milkyWayStrength`, upstream's rule), encoded to sRGB with alpha 0 and added
   to the pixel below. A full texel in deep night adds `0.0084608` in linear light, 23 of 255 encoded.

**Lifecycle**, changed only in `MilkyWay.update()`, which `NightSky.update()` calls on each scheduler
update before the stars:

- The map is requested (the `Image`'s source set) in the first update whose `dark` exceeds 0.01, and
  kept from then on through day and night. Before that, and on a view that never gets dark (the
  default `sun` motion stays on the day side), nothing is loaded.
- The map reaching `Image.Ready` asks the scheduler for one update (`boost(0)`). Whether the loaded
  map is shown is latched in `update()`, so the load finishing never changes the picture outside a
  scheduler update. While the view is paused, the arrival costs one frame of Qt Quick's that repeats the
  picture shown ([pacing.md](pacing.md#pause)), and the map shows from the update on resume.
- The effect is drawn while the map is shown and `deep` exceeds 0.01.
- A map that ends in `Image.Error` logs one warning, `MilkyWay: the Milky Way map failed to load:
  <url>`, asks for no update and is not loaded again; the stars and everything else are unchanged.
- The item exists only while the night sky is on: switching it off releases the map, switching it on
  again requests it at the next dark update.

Qt Quick uploads the map as a BC1 (`GL_COMPRESSED_RGB_S3TC_DXT1_EXT`) texture. Whether an RHI on a
given GPU accepts BC1 is a real-hardware question
([hardware-checklist.md](hardware-checklist.md#9-the-milky-way-map)): Qt Quick reports the `Image` as
ready once the file is read, and a texture it cannot create logs a Qt warning
(`qsgcompressedtexture.cpp`) instead of ending the `Image` in an error.

**Cost per frame** while drawn, from the item size and the renderer's coverage
(`camera.mjs`, at 3840×2160 and 2160×3840):

| View | Fragments | Texture samples (coverage < 1) |
|---|---|---|
| Whole Earth, 3840×2160 / 2160×3840 | 8,294,400 / 8,294,400 | 6,887,940 / 6,887,940 |
| Horizon, 3840×2160 / 2160×3840 | 8,294,400 / 8,294,400 | 5,107,126 / 4,505,058 |

That is one more full-view pass of the size of the globe item's largest one, with one texture sample
per pixel off the Earth's disc. While `deep` is at most 0.01 or the map is not shown, the effect is not
drawn and costs nothing.

**Measured** by `tests/render/tst_milkyway.qml` ([Render tests](#render-tests)) in 960×540 and
540×960 frames on Mesa llvmpipe:

- With the shipped map against an all-black map, no pixel of the Earth's disc changes (85,908 disc
  pixels in Whole Earth, 197,360 and 235,808 in Horizon) and no pixel gets darker.
- A white spot of 3° radius in the map lands within 0.27 px of `sky.mjs` `skyDirection()` (also 20
  minutes later, after the sky has turned by 44.5 px); in 1800 within 0.24 px of the precessed direction
  and 17.0 px from the unprecessed one.
- A full texel adds 23 of 255 in deep night and 14 at `deep` 0.501, as `0.085 · deep` predicts.

## Constellations and deep-sky objects

With `skyLabels` on (the settings page's
[Show constellations & deep-sky objects](settings.md#constellations-and-deep-sky-objects) switch,
configuration entry `SkyLabels`, off by default, [camera.md](camera.md#configuration-entries)) and the night sky on, `NightSky` loads `SkyLabels.qml`
over the stars (a synchronous `Loader`, `skyLabelsLoader`, declared after the Milky Way and the star
field, so it draws on top). It draws the constellation figures, the constellation names and the
deep-sky objects as Earth Now draws them (`web/index.html` lines 1668–1811, `buildSkyLabels` and
`updateSkyLabels`). With either switch off no `SkyLabels`, `SkyNames`, line table, `Text` or `Shape`
object exists and `skylayout.mjs` is not evaluated.

**Figure lines.** `contents/textures/sky-lines.png` holds the 743 segments of the figures in an opaque
8-bit RGB image of 4096×1 texels: 1024 segments per row, 4 texels each, RA and Dec of the start and of the
end (J2000.0) in the star records' 24-bit form ([development.md](development.md#night-sky-data)). One
`ShaderEffect` (`skyLines`) draws them as one `GridMesh` of resolution `(4·743 − 1, 1)`, 5,944
vertices in one draw call, with `shaders/skylines.vert` and `shaders/skylines.frag`:

- The vertex stage reads both ends of its segment from the table (four nearest-filtered `textureLod`
  fetches at texel centres), maps each J2000.0 sky vector through the stars' sky matrix (`skyToEarth`,
  the same uniform as the stars, so the lines stay on their stars and turn with them) and projects the
  directions at infinity. An end closer than 0.02 to the plane through the camera (as the component of
  its direction along the view direction) is moved along the chord between the two directions to 0.02
  in front of it; the chord projects onto the same image line as the great circle between the stars. A
  segment with both ends behind that plane gets a quad outside the item. Columns 1 and 2 of a segment's
  4 vertex columns are the quad's start and end, half the line width plus one pixel beyond each end and
  on each side; columns 0 and 3 collapse, so the cells between quads have no area.
- The fragment stage box-filters the line at the pixel centre,
  `cover = clamp(0.5 · lineWidth + 0.5 − distance, 0, 1)`, with `lineWidth` = `sizeScale` device pixels
  (one logical pixel), and multiplies it by `1 − coverage`, the Earth's coverage of the pixel exactly as
  in [Per-pixel work](#per-pixel-work) step 2. It outputs `vec4(rgb · a, a) · qt_Opacity` with
  `a = cover · alpha · (1 − coverage)`: normal premultiplied blending over what lies below, as
  upstream's transparent `LineBasicMaterial`, with upstream's colour `0x7f9bd0` and alpha `0.34 · k`.
  No pixel of the Earth's disc changes.

**Names and objects.** One `Text` per text item (218: the 89 constellation names, then the text of each
of the 130 objects that has a designation or a common name) and one `Shape` per object (130), in
upstream's construction order. Sizes are upstream's CSS pixels times the label scale
`s = NightSky.sizeScale / devicePixelRatio`, in logical pixels, which follow the desktop's scale factor
by themselves; in the wallpaper `sizeScale` is the device pixel ratio, so `s` is 1, and the tests set
`sizeScale` 2 at ratio 1 to stand in for a 200 % desktop.

- Names: the Latin name from `SkyNames.qml` with `font.capitalization: Font.AllUppercase`, weight 600
  (`Font.DemiBold`), letter spacing `0.16 · 9.5 · s`, colour `(0.56, 0.68, 0.92)` with alpha 0.95,
  0.8 and 0.62 for ranks 1, 2 and 3, centred on the anchor.
- Object texts: `[designation, common name]` joined by a space, the common name from `SkyNames.qml`
  (designations are not messages), weight 500 (`Font.Medium`), letter spacing `0.03 · 9.5 · s`, colour
  `(0.9, 0.82, 0.66)` with alpha 0.85 with a common name and 0.6 for a designation only, starting
  `8 · s` right of the object.
- Every text: `font.pixelSize` `round(9.5 · s)` (10 at `s` 1, 19 at `s` 2), a box `14.5 · s` high
  (upstream's `ceil(9.5 · 2 · 1.5) / 2`) and `implicitWidth + 1 · s` wide, centred vertically on the
  anchor.
- Symbols (`Shape` with `Shape.CurveRenderer`, stroke `1.1 · s`, colour `(0.9, 0.82, 0.66)` at 0.85,
  in a box of side `15 · s` centred on the object), with `r = 4.2 · s`: open cluster a circle of radius
  r as 14 dash arcs, each 1.1/1.9 of its 360°/14 pitch (upstream's dash pattern 2.2, 1.6 at its atlas
  scale), globular cluster a circle with a cross of half-length r, galaxy an ellipse of 1.25 r × 0.6 r
  turned by −0.5 rad, nebula a square of side 1.7 r, the position marker a cross. The dashes are explicit
  arcs, so every Shape renderer draws them.

**Layout.** `skylayout.mjs` decides what shows, with upstream's rules, from the camera, the item size,
the sky matrix, the label scale and each `Text`'s `implicitWidth`:

- Texts in order of priority: names `rank · 10`, objects with a common name `15 + 0.1 · mag`,
  designation-only objects `35 + 0.1 · mag`; ties keep the construction order.
- A text is hidden, by the first rule that applies: its anchor is behind the camera; its box padded by
  `4 · s` horizontally and `2 · s` vertically lies entirely off the item; the Earth's edge would cut it,
  that is the view ray of the left end, the middle or the right end of the padded box's middle line hits
  upstream's sphere of radius² 1.03 (`b < 0` and `b² − (|P|² − 1.03) > 0` with the unit ray and the
  camera position `P`); its padded box overlaps one already taken. Otherwise it shows and takes its
  padded box. The box around the [space station's marker and label](#the-space-stations-marker-label-and-path),
  while they are shown, is taken before any text (`layoutLabels`' argument `taken`): constellation names,
  object texts and the names of the Moon and the planets give way to it, and a text whose rival gives way
  can take its place.
- Symbols have no overlap rule. A symbol shows when its object is in front of the camera, its box
  meets the item and none of the box's four corners and its centre lies on the solid Earth (radius²
  1). This is the one deviation from upstream, which depth-tests its symbol quads and so cuts a symbol
  at the limb per pixel: a `Shape` cannot be cut per pixel, so a symbol the Earth's edge would cut is
  dropped whole, as a text is. Symbols and lines therefore never change a pixel of the Earth's disc.
- Everything stands at infinity: only directions are projected, as for the stars (upstream places the
  labels on its sphere of radius 400).

**Opacity.** `k = 0.5 + 0.5 · dark` with `dark` from `sky.mjs` `exposure()` (upstream: more restrained
over the day side, where only the brightest stars show): every `Text` and `Shape` has `opacity` k, the
lines alpha `0.34 · k`.

**Updates.** `SkyLabels.update()`, which `NightSky.update()` calls after the stars on each scheduler
update, is the only place that changes what it draws: it latches whether it is shown (frame and sky
matrix present) and whether the line table is loaded, runs the layout once, assigns the placements and
`k`, and redraws the lines. Nothing lays out from a change handler, a timer or `Qt.callLater`; a resize
and a camera flight reach the layout through the updates they cause. `EarthView` latches `skyLabels` in
`onFrameRequested` next to `nightSky`, so a change while paused draws nothing until the update on
resume. The line table (`asynchronous`, `smooth: false`, `mipmap: false`) reaching `Image.Ready` asks
the scheduler for one update; the texts and symbols show from the first update, the lines from the one
after the table has loaded.

**Cost per redraw**, measured in night Horizon (2024-12-21 00:00 UTC, lat 45, lon 10) at 1920×1080
with 13 texts and 8 symbols shown:

| | Value |
|---|---|
| `SkyLabels.update()` (layout, placements, redraw request) | 1.65 and 1.80 ms mean over 20 calls in two runs, best 1 ms (AMD Ryzen 9 5900X; `Date.now()` resolution 1 ms) |
| Lines | 5,944 vertices, 5,946 indices, one draw call; 4 vertex texture fetches per vertex |
| Scene graph (`QSG_RENDERER_DEBUG=render`) | 22 more nodes in 6 more batches: the line mesh, the 8 symbols merged into one batch of 1,572 vertices, the 13 texts in 4 merged batches |

The layout runs only on scheduler updates, so it adds nothing to a settled view; a running view lays
out once per redraw.

**Measured** by `tests/render/tst_skylabels.qml` ([Render tests](#render-tests)) in 960×540 and
540×960 frames on Mesa llvmpipe:

- No pixel of the Earth's disc outside the shown texts changes with the constellations on (85,908 disc
  pixels in Whole Earth in each orientation, 294,100 ground pixels with the camera inside the shell),
  while 7,173 and 8,934 pixels outside the disc change in Whole Earth and 3,647 inside the shell.
- Across a figure line the summed gain of 7 pixels varies by 5.5 % (coefficient of variation) along
  the line, every profile has a partly covered pixel, and at `sizeScale` 2 the sum grows by 1.89.
- The brightest pixel of each profile lies within 0.38 pixels of the segment projected from its stars'
  directions, also half an hour later when the line has moved 126.7 pixels.
- From deep night to the day side the texts and symbols go from opacity 1 to 0.5 and the line gain
  falls by 2.01.
- Name texts have `font.pixelSize` 10 at `sizeScale` 1 and 19 at 2, widths grow by 1.92 (median), the
  symbol boxes from 15 to 30 pixels; at `sizeScale` 2 the open-cluster circle shows 14 separate dashes.

## The space station's marker, label and path

With `EarthView.iss` on (the component's input, false unless set; the wallpaper passes its `Iss` entry, on by
default), the International Space Station is drawn over every Earth view and over Earth & Moon as Earth Now draws it
(`web/iss.js` lines 29–62 and `placeIssLabel` in `web/index.html`): a marker at its place, the label "ISS" beside it
and, with `issPath` (on by default; the wallpaper's `IssPath` entry), its path from 45 minutes back to 95 minutes
ahead. Where the station is comes from [iss.md](iss.md), its elements from [iss-data.md](iss-data.md).

**When it exists.** Each scheduler update takes the orbit to show, after it has committed new elements:
the one of `issElements` while `iss` is on, the Earth is the body drawn and the
globe's maps are loaded (`texturesReady`), otherwise `null`. Elements more than 14 days from the instant
give `null` too (`iss.mjs` `orbitInAge`), and `issWanted` alone draws nothing. The orbit is made once per set of
elements, and everything that is drawn or computed from it shares the object.

**In the [ISS views](camera.md#the-iss-views)** the model stands for the marker and the label. `issChase` has no
`IssLayer`. In `issAbove` it has the orbit the view flies, live or fallback, whatever `iss` says, and draws only
the path (`markerOn` false, no taken boxes). `issLayerLoader` holds `IssLayer.qml` only while
there is an orbit; without one no item, mesh, text or texture of it exists. The item draws above the
night sky and the Earth & Moon view's Moon, and below the [info line](pacing.md#info-line).

**Updates.** `IssLayer.update()` is the only place that changes what is drawn. `EarthView` calls it in
each scheduler update, before the night sky's, so that the names of the sky give way to the marker of the
same instant ([Constellations and deep-sky objects](#constellations-and-deep-sky-objects), Layout). It
has no timer, animation, clock read or change handler; the marker's motion is a term of the [redraw
interval](pacing.md#the-iss-markers-term). During a camera flight marker and path follow the flying camera.

**The marker** (`shaders/issmarker.frag`): a square of 16 logical pixels around the station's place,
colour (1, 0.86, 0.55), added to the picture. The core falls from full at 0.12 to nothing at 0.40 of the
half side, and a ring stands at 0.78 with 45 % of the brightness. Upstream's ring grows and fades all the
time; this one stands still, so it costs no redraw. The marker is shown while the station is in front of
the camera, its square meets the frame and the globe does not hide the station's place (`iss.mjs`
`markerAt`).

**The label:** 11 logical pixels, `Font.DemiBold`, letter spacing 0.88, rgba(255, 232, 190, 0.9) with a
black outline at 60 % in place of upstream's text shadow. It starts 11 pixels right of the marker's centre.
Where its text would come nearer than 4 pixels to the right edge it ends 11 pixels left of the centre, and
vertically it is centred on the marker and kept inside the frame (`iss.mjs` `labelPlace`). Marker, label,
gaps and line width are logical pixels: `IssLayer.sizeScale` device pixels each, by default the device
pixel ratio.

**The path** (`shaders/isspath.vert`, `isspath.frag`): one `ShaderEffect` with a `GridMesh` of resolution
(420, 1), 842 vertices in one draw call.

- **Points:** `iss.mjs` `pathPoints` gives 32 points in the Earth-fixed frame, 140/29 minutes apart, the
  first and the last one step beyond the drawn ends. `pathMatrices` packs them into the eight `matrix4x4` uniforms
  `p0` to `p7`: each column holds a point's x, y and z and its distance from the Earth's centre.
- **Curve:** between the points runs a Catmull-Rom curve, put back on the interpolated distance from the Earth's
  centre. The vertex stage gives every point its weight at the vertex's place, 0 for all but the nearest four, and adds
  up the eight matrices times the weights. The same pass with the weights' derivatives gives the curve's direction. So
  nothing is read with a computed index ([Shader variants](#shader-variants), Scratch memory). Choosing the numbers a vertex
  needs among the uniforms with `?:` would make a program that llvmpipe takes seconds to compile. The curve stays
  within 3.5 km of the propagated orbit (`tests/node/iss.test.mjs`; at most 9.5 km is required). The mesh draws it as
  420 straight pieces of 20 s, about 150 km. The path is the way over the turning globe, as the ground sees it, so it
  does not close.
- **Line:** half width 0.6 logical pixels, box-filtered, colour (1, 0.85, 0.55), added to the picture, with
  upstream's brightness: 0.12 rising to 0.37 behind the station, 0.75 falling to 0.225 ahead. Both ends fade
  over 3 % of the path.
- **Behind the globe:** where a point lies beyond the nearest approach of its line of sight to the Earth's
  centre, it is drawn only as far as that approach clears the globe: nothing at 1.000 Earth radii, full at
  1.004. A line of sight that leads away from the Earth hides nothing, so a camera below the station's
  height sees the path pass above it.
- **Across the camera's plane:** the vertex stage hands the depth on as `w`, and the ribbon's width and
  direction are set in homogeneous coordinates. A piece with one end behind the camera is clipped at the
  camera's plane and keeps its width up to the frame's edge, and the points are interpolated in space.

**Cost.** The path has 842 vertices and 844 indices; at 1920×1080 it lights 4,900 to 5,100 pixels in Whole
Earth and at most 7,400 in the views and instants of the render tests. Memory: [Textures](#textures). An
update of the layer takes 0.2 ms in Whole Earth and in Earth & Moon, with the marker shown and with it hidden
(Qt's JavaScript engine, mean of 200 in one run of `tests/pacing/tst_issmarker.qml`, on the 16-CPU development
host at a load average of 4).

The first frame that draws the path also compiles its shader. On llvmpipe, at 960×540, showing the path costs 0.17 to
0.25 s of CPU time, that compilation and the redrawn globe included; the start of the view with the globe and the
marker costs 0.81 to 1.09 s (`tests/pacing/tst_isspathcost.qml`, 20 runs one after another on the 16-CPU development
host at a load average of 5 to 10).

## The space station's model

`IssModel.qml` draws the station itself for the two [ISS views](iss.md#cameras): NASA's model as a mesh of
10847 triangles, with solar arrays that face the Sun and the light of its place on the orbit. `EarthView`'s
`issModelLoader` creates the item with the update that shows such a view, whatever clouds it holds, and destroys it on leaving. One
exception keeps the model and a [detail window](#the-detail-window) from being held together: while released tiles still have
their textures (`DetailTiles.releasing`, until the frame that gives them up has been swapped), an update creates no model. The end of
that state asks for one update, which creates it and requests the fine relief picture, also when the clock stands still. How NASA's file becomes the mesh is in
[development.md](development.md#the-stations-model), what the model shows in [iss.md](iss.md#the-model).

**The table.** The triangles are in a picture, `contents/textures/iss-model.png`: 2048 texels wide, 170 triangles
a row, 12 RGB texels a triangle, 4 a corner. A corner holds x, y and z as 16 bits each over ±64 m (steps of
2 mm), its normal as two bytes of the octahedral map, its joint times 20 and its sRGB colour. The mesh has no
other texture. `contents/data/iss-model.mjs` tells the number of triangles, the layout, the wings' pivots
(`WINGS`), the radius of the sphere around the mesh (`MODEL_RADIUS`) and where the model can lie in the picture
(`MODEL_BOX`).

**The mesh.** One `ShaderEffect` with a `GridMesh` of resolution (3N − 1, 1) for N triangles: three columns of
vertices are one triangle, and the cells between two triangles have no area. `shaders/issmodel.vert` reads the
corner's four texels, turns it with its joint and places it with the camera of the view. The joints' matrices
come from `iss.mjs` `jointMatrices`, the camera from `modelCamera`: it is the same at every instant, because the
station stands still in the picture. The focal length and the picture's centre are bindings on the item's size.

**Depth.** Qt Quick draws opaque items with depth test and depth write, and its matrix scales the z of an item's
vertices into the item's own slice of the depth range (qtdeclarative
`src/quick/scenegraph/coreapi/qsgbatchrenderer.cpp`). The vertex shader therefore writes the distance along the
view direction, scaled so that the model's sphere spans 0 to 0.999, and with `blending: false` the item sorts its own
triangles. In every pose the corners lie between 0.10 and 0.80 of that range. `cullMode:
ShaderEffect.FrontFaceCulling` drops the triangles seen from behind; the name is that of the mesh's vertex order.

**The layer.** The window has no multisampling, so the mesh is drawn in a `layer` of its own, `issModelLayer`,
with `layer.samples: 4` and a depth buffer, one texel per device pixel. Its rectangle (`iss.mjs` `modelRect`) is
`MODEL_BOX` scaled with the shorter side of the item, with one device pixel to spare, on whole device pixels: it
holds the model for every direction of the Sun, so it moves only with the item's size. On a 4K screen in either
orientation it is 939×637 pixels in ISS Chase and 568×370 in Above the ISS. The shaders interpolate normal and
colour at the centroid of the samples a triangle covers (`centroid`): taken at the pixel's centre, which a triangle
at an edge may not reach, they run past the corners' values and tint edge pixels red or cyan.

**Light** (`iss.mjs` `stationLight`, `shaders/issmodel.frag`): matt surfaces under four lights with Earth Now's
strengths: the Sun, a little light from everywhere, light from below that grows with the Sun's height over the
ground, and a soft one from the camera's side. The Sun's share is `sunlit` at the station, so the station dims over
the 20 s in which it crosses the soft edge of the Earth's shadow. In the shadow the last three keep it a dim shape.
The station casts no shadow on itself.

**When it changes.** `IssModel.update()` is the only place that changes what is drawn; `EarthView` calls it on
each `RedrawScheduler.frameRequested`, after it has set `orbit`, `timeMs`, `view` and `devicePixelRatio`, and asks for
one update on `loaded()`. A change inside a layer costs a second frame of the window: the layer is drawn, and it
marks the window dirty again. So an update draws a new pose of the arrays and the light only

- when the pose drawn is 2700 ms (ISS Chase) or 4700 ms (Above the ISS) of clock time away, in either direction,
- when the Sun's share differs from the pose's by more than 0.02,
- or for another orbit or view, or when there was no pose.

Every other update leaves the item as it is. An orbit counts as another one when its elements differ, so the
owner may initialise it anew for each update. Without an orbit, a view, a position on the orbit or a loaded table
the update hides the item. `shown`, `poseMs` and `poseCount` tell the state. In one step a corner of a wing moves
at most 1.02 pixels on a 4K screen on 2026-12-23, and at most 1.28 on the day the Sun stands farthest
(77°) from the fallback orbit's plane (`tests/node/issmodel.test.mjs`).

**Cost.** An update takes 0.015 ms without a new pose and 0.15 ms with one (Qt's JavaScript engine, mean of 200 in
one run of `tests/pacing/tst_issmodel.qml`, on the 16-CPU development host at a load average of 4). At 10 updates a
second, 10 s of ISS Chase draw 3 poses and 104 frames for 102 updates. The mesh is 65082 vertices in one draw
call, each with 4 texel fetches, drawn only for a new pose. Memory: [Textures](#textures).

**Limits.**

- A `GridMesh` has 16-bit indices, so one item holds at most 10922 triangles.
- Two items do not sort their triangles against each other, so the mesh cannot be split over two.
- Qt Quick's depth buffer must be on: with the environment variable `QSG_NO_DEPTH_BUFFER` set the triangles are
  drawn in the table's order.
- The table is read in the vertex stage, which needs vertex texture fetch, as the star field does
  ([Shader variants](#shader-variants)).
- The depth buffer and the samples are checked on Mesa llvmpipe with OpenGL, and on one Nvidia card (GTX 1080) with OpenGL ES and, in a window
  of its own, with Vulkan, and on one AMD card (RX Vega 64) with OpenGL and with Vulkan. Intel is open
  ([hardware-checklist.md section 26](hardware-checklist.md#26-iss-the-stations-mesh-on-amd-and-nvidia)).

## Other bodies

`EarthView.body` (configuration entry `Body`, [camera.md](camera.md#views-for-another-body)) shows the
Moon, Mercury, Venus, Mars, Jupiter, Saturn, Uranus or Neptune instead of the Earth, as upstream's
`applyBody` (`reference/earth-now/web/index.html`) does. One more `ShaderEffect`, `bodyEffect`, draws
it with `shaders/body.frag` in a single pass; `earth.frag` is not involved and its item is hidden.

**Item and frame.** The body's frame is its IAU frame in the `latLonToVec` layout, in body radii
(`astronomy.mjs` `bodyState`, [development.md](development.md#astronomy-module)); the camera
parameters are read in it, so the camera stands over a place on the body, and the Sun is
`latLonToVec` of the body's sub-solar point. `bodyEffect` covers `camera.mjs` `globeScreenRect` of
the body's bounding sphere, `bodylook.mjs` `boundRadius`: 1.03 (the 1.025 halo shell inside the
Earth's atmosphere radius) for the ringless bodies and 2.33 (the rings' outer edge 2.32 plus 0.01) for
Saturn. Its uniforms are `camera.mjs` `shaderUniforms` for that rect, as for the Earth, and the
body's look from `bodylook.mjs` `BODY_LOOK` (upstream's `planets.js` `BODIES`).

**Composition.** The item is declared after the night sky and draws with `blending: true` and
premultiplied output: the disc with alpha equal to its limb coverage, the rings blended over it (or
under it where they pass behind) with the ring map's opacity, and the halo added with alpha 0. So the
disc and the opaque parts of the rings hide the stars and the Milky Way behind them, the gaps of the
rings let them through, and the halo adds light. The stars and the Milky Way keep the Earth's
orientation, as upstream draws them for another body: `NightSky` reads the same camera parameters as
Earth-fixed. Their exposure (`sky.mjs` `exposure`) is taken with the body's camera and Sun, the Sun
of the motion's state (`bodylook.mjs` `bodyStateForMotion`: with the light-time in `fromEarth`).

**Shading**, upstream's `planetMat`, `haloMat` and ring material:

- **Light:** Minnaert, `pow(mu0, rough) · pow(max(mu, 0.05), rough − 1)` × `smoothstep(−0.02, 0.06,
  mu0) · 1.08`, capped at 1.4, with the body's `rough` (0.55 the Moon and Mercury, 0.7 Mars, 0.85
  Venus, Jupiter and Saturn, 0.9 Uranus and Neptune).
- **Night side:** `ambient · 2.5 · (1 − smoothstep(0, 0.2, mu0))` with the body's ambient (the Moon's
  bluish 0.0045, 0.006, 0.009, the planets' 0.0006, 0.0006, 0.0007). In `fromEarth`, while less than
  6 % of the disc is lit as seen from the Earth (`bodylook.mjs` `litFromEarth`, `(1 + e · s) / 2` of
  the state's sub-Earth and sub-solar directions), the ambient of every body but the Moon is raised by
  0.012 per channel (`nightAmbient`, upstream's `frame()`), so the silhouette stays visible instead of
  a black screen; in practice Venus and Mercury near inferior conjunction (Mars and the outer planets
  never drop below 89 %). The value follows the scheduler's instant and motion, so it adds no redraw.
  The night sky's Moon and the Earth & Moon view's Moon keep their ambient.
- **Limb haze** of the bodies with a halo (Venus, Mars and the giant planets):
  `haloColor · (1 − mu)³ · haloAmt · 0.6 · smoothstep(−0.1, 0.35, mu0)`.
- **Halo:** for a ray that passes the disc within 1.025 radii, `haloColor · haloAmt ·
  pow(1 − h, 2.5) · smoothstep(0, 0.08, t)` with `h` the closest approach above the surface in units
  of the shell's 0.025 radii, lit by `smoothstep(−0.15, 0.3, n · sunDir)` at the closest point, and
  weighted by `1 − coverage` at the limb.
- **Saturn's rings:** the view ray against the plane `y = 0`; between 1.22 and 2.32 radii the ring
  strip is sampled at its radius (one tap at level 0; the strip is uploaded premultiplied, so its
  colour is divided by its alpha). The lit side shows `0.25 + 0.95 · |sy| / (|sy| + 0.05)` of it
  (`sy` the Sun's height above the ring plane), the unlit side the light passing through,
  `0.35 · (1 − 0.6 · alpha)`. The planet's shadow on the rings: where the ray from the ring point
  towards the Sun meets the sphere, × 0.04. The rings' shadow on the planet: where the ray from the
  surface point towards the Sun crosses the rings, the light × `1 − 0.8 · alpha`. Rings in front of
  the disc are drawn over it; rings behind it only where the disc does not cover.
- **The Moon:** during a lunar eclipse the Earth's shadow darkens it as on the night sky's Moon
  ([Lunar eclipse](#lunar-eclipse)): the uniforms come from `skybodies.mjs` `moonEclipseUniforms` in
  the Moon's frame, with no Earth in front of it.

**Samplers.** `body.frag` has two samplers, the body map and the ring strip. Each of its three
`ShaderEffect`s binds its map to the first and its own `Image` to the second: `bodyEffect` binds
`bodyMapImage` and `ringMapImage`, Saturn's ring strip or for the other bodies an `Image` without a
source; the Earth & Moon view's Moon (`viewMoon`) binds `viewMoonImage` and `viewMoonRingImage`, and
the night sky's Moon (`skyMoon`) `skyMoonImage` and `skyMoonRingImage`, both ring `Image`s without a
source. For an `Image` without a source Qt binds its 128×128 transparent dummy texture (the shader
reads the ring sampler only for Saturn). None binds one texture to both samplers: OpenGL keeps a
texture's filtering with the texture, so the sampler bound last would set it for both, and Qt
Quick's batch renderer recomputes a sampler binding only when the binding's texture object changes
or the texture's filtering changed since its last use, which the first of the two bindings
consumes. Where a new map's texture object takes the memory of a freed one that the ring binding
held, for example Saturn's ring strip after a switch to Jupiter, the ring binding would keep the
freed texture's filtering, the strip's without mipmaps, and the map would be drawn from its
full-resolution level only. The two Moons' map `Image`s load the same file and share one texture
with any other `Image` of it, so another effect's sampling of that texture must not reach them
([Render tests](#render-tests)).

`earth.frag`'s aurora sampler binds only the aurora layer's own `Image`s (`AuroraLayer.front`): the
committed grid picture, which no other sampler binds and whose textures all have the same filtering
(`smooth: true`, `mipmap: false`), or, while no grid is committed, the never-loaded
`auroraImageNone`, for which Qt binds its dummy texture. Qt creates that dummy once per material
(`qsgrhishadereffectnode.cpp` `updateSampledImage`, `m_dummyTexture`) and gives it to every sampler of
the material without a texture, so in the cloud mode `off` the aurora and the cloud sampler hold the
same dummy. That cannot set a wrong filtering: its filtering (nearest, repeat) is set once, both
bindings ask for it, and it is freed only with the material, so no freed texture's memory can come
back under another filtering in one of the two bindings. A grid picture released by a commit or by
leaving is no longer bound by any sampler when its texture is freed ([Textures](#textures)).

### The band flow

With the band animation on (`EarthView.bandAnimation`, configuration entry `BandAnimation`,
[settings.md](settings.md#band-animation)), the cloud bands of Jupiter and Saturn flow against each
other and Jupiter's Great Red Spot turns: upstream's `albedoAt` (`reference/earth-now/web/index.html`)
with its `STORMS` amounts and vortices, in `body.frag`'s `albedoAt`:

- the band term along u: `(sin(13·lat) · 0.65 + sin(6·lat + 1.3) · 0.35) · 0.0035`;
- the vortex: `d = (uv − vortex.xy) · (2, 1)`, `w = exp(−|d|² / vortex.z²)`, the swirl
  `(−d.y, d.x · 0.5) · w · 0.35` added; the whole flow times `flowAmt` (Jupiter 1, Saturn 0.6, whose
  vortex of radius 0.001 at the pole changes nothing visible);
- two phases half a cycle apart, `p0 = fract(flowTime)` and `p1 = fract(flowTime + 0.5)`, each tap
  shifted by `flow · (p − 0.5)` and the two cross-faded with `|p0 − 0.5| · 2`, so the map never
  stretches beyond half a cycle's flow and the weighted tap is unshifted at the phases 0 and 0.5.

The package's map convention has v = 0 at the north pole, where upstream's three.js sphere has v = 1.
So the latitude is `(0.5 − v) · π`, the swirl's v component changes sign, and the vortex is stored in
`bodylook.mjs` as `v = 1 − upstream's v`: Jupiter's centre (0.369, 0.611) lies at 20° S, upstream's
place "Great Red Spot" (−20, −47) (`tests/node/bodylook.test.mjs` computes `sphereUv` of that place;
`tests/render/tst_bodies.qml` finds the vortex's motion there and not at 20° N). `flowTime` is
`pacing.mjs` `bandPhase` of the scheduler's instant, latched per update with the other uniforms;
the scheduler paces it by the one-pixel rule ([pacing.md](pacing.md#band-term)).

The flow applies to the planet's map only, not to the ring strip. With the animation on, a pixel
reads the map twice instead of once, both taps at the single tap's analytic level of detail. Off
(`flowAmt` 0, the default, and always for the other bodies and the night sky's and the Earth & Moon
view's Moon), `albedoAt` returns the single tap exactly as before and no flow uniform changes between
frames.

**Earth-only parts.** With another body there are no clouds (the cloud layer's `wanted` is false: no
cloud map in an `Image`, no live-cloud request), no night map and so no city lights, no solar-eclipse geometry,
no night-sky Moon and planets (`NightSky.bodiesOn` false: `SkyBodies.qml` is not loaded) and no Earth
& Moon view.

**The switch.** Only the shown body's maps are held. A change of the body is latched by a scheduler
update, like the night-sky inputs, and works in two phases. Phase 1, in that update: every map source
is cleared (the Earth's day and night maps, its relief and water map in either size and its cloud map, or the body's map and
ring strip), both globe items hide, and a frame of the window is requested. Phase 2 starts only after
that frame without a globe has been synchronised and swapped: the view waits for the window's
`afterAnimating` (emitted on the GUI thread just before it hands the frame to the render thread, so
the synchronisation that follows sees phase 1), then `afterSynchronizing`, then `frameSwapped`, and
then sets the new body's sources. A synchronisation or a swap already in flight at phase 1 belongs to
an earlier frame and is not taken. Each map reaching `Image.Ready` asks for one update, and the body
item is shown from the first update that finds its maps loaded. So one frame without a globe is drawn,
the old and the new maps are never requested at the same time, and the GPU peak of a switch is the
larger of the two sets, not their sum ([Textures](#textures)); the same holds on the way back to the
Earth. Phase 1 also holds the cloud layer's readiness latch, and phase 2 releases it on the way back to
the Earth only after the Earth's sources, the cloud map of the cloud mode among them, are set: the Earth
is shown only once its three maps are loaded and the clouds of the cloud mode are shown, as at start-up,
however the loads finish. Of the two relief and water pictures phase 2 requests only the one the view needs, by the inputs of that
moment: the small one for a close view with detail tiles, else the fine one. With the cloud mode `off` it waits for the three maps only. A further change
while a switch is pending only changes the body drawn. While paused nothing happens; the resume update
makes the switch. The camera does not fly: the switch is a cut
([camera.md](camera.md#when-there-is-no-flight)).

**Pixels shaded per redraw** (`globeScreenRect` areas, re-measured with `camera.mjs`; the same in
both orientations except Close-up):

| View | 3840×2160: ringless body | Saturn | 2160×3840: ringless body | Saturn |
|---|---|---|---|---|
| Whole Earth | 1386×1386 = 1,920,996 (23.2 %) | 1590×1590 = 2,528,100 (30.5 %) | 1,920,996 (23.2 %) | 2,528,100 (30.5 %) |
| Close-up | 3840×1527 = 5,863,680 (70.7 %) | the whole frame, 8,294,400 (100 %) | 2160×2367 = 5,112,720 (61.6 %) | 2160×3108 = 6,713,280 (80.9 %) |
| Far Out | 672×672 = 451,584 (5.4 %) | 762×762 = 580,644 (7.0 %) | 451,584 (5.4 %) | 580,644 (7.0 %) |

A ringless body covers the Earth's rect (the same radius). Saturn's zoom is halved, so its rect is
larger than the Earth's only by the rings' extent; in Close-up at 3840×2160 the camera stands inside
its bounding sphere and the rect is the whole frame. Per pixel the body shader makes one map tap (and
for Saturn up to two ring taps; Jupiter and Saturn two map taps with the [band flow](#the-band-flow)
on); what that costs on real hardware is in
[measurement.md](measurement.md).

**Measured** by `tests/render/tst_bodies.qml` ([Render tests](#render-tests)) with the grey fixture
maps: the Moon's night side keeps 15 in blue from its ambient where Mars's is 1; Venus's halo just
outside the lit limb reaches 133 where the Moon's is 0; Saturn's opaque ring over the disc is white,
the rings' shadow halves the planet's brightness there (52 against 127 at a lit place), the planet's
shadow takes a ring point from 105 to 17, and the half-transparent strip gives 128 against the opaque
strip's 255. Venus at inferior conjunction as seen from the Earth (2026-10-24 14:00 UTC, 0.6 % lit)
shows 20 in luminance at the centre of its night side (19.6 from the formula) where the same view in
`fixed` shows 1; the Moon around new Moon keeps 15 in blue in both motions.

## The Sun

`EarthView.body` `sun` (configuration entry `Body`, [camera.md](camera.md#views-for-the-sun)) shows
the Sun instead of the Earth, as upstream's `sunMat` (`reference/earth-now/web/index.html`) does. One
more `ShaderEffect`, `sunEffect`, draws it with `shaders/sun.frag` in a single pass; `earth.frag` and
`body.frag` are not involved and their items are hidden. It holds no map.

**Item and frame.** The frame is the Sun's, in solar radii with the centre at the origin; the camera
parameters are read in it as for another body, so the camera stands over the Sun's single place
(0, 0) in `fixed` and circles it in `orbit`. `sunEffect` covers `camera.mjs` `globeScreenRect` of the
corona's bounding sphere, `bodylook.mjs` `boundRadius("sun")` = `SUN_EXTENT` = 3.2 (upstream's quad of
±3.2 radii); its uniforms are `camera.mjs` `shaderUniforms` for that rect. Per pixel the shader builds
the view ray and takes its closest approach to the centre (the camera's own position for a ray that
points away), written in the camera's right and up axes: `vP`, with `r = |vP|`. So the picture faces
the camera from every side, as upstream's camera-facing quad.

**Composition.** The item is declared after the night sky and next to `bodyEffect`, with
`blending: true` and premultiplied output, as upstream draws the Sun after the stars
(`renderOrder 5`) with alpha blending: the disc with alpha 1 hides the stars, and the corona is
blended over them with upstream's alpha, so the stars show through its faint outer part. The colour
is encoded to sRGB before the blend, as three.js does. With the Sun the night sky is always "day"
(upstream's `cd = 1`, `sky.mjs` `SUN_EXPOSURE` through `NightSky.alwaysDay`): only the bright stars,
no Milky Way (its map is never requested), the constellation figures faded as by day, no Moon and
planets.

**Shading**, upstream's `sunMat`:

- **Limb darkening** for `r < 1`: `μ = sqrt(1 − r²)`, `limb = 1 − 0.78 (1 − μ) − 0.12 (1 − μ)²`.
- **The disc** (`discColour`): `mix((0.62, 0.09, 0.004), (1.0, 0.66, 0.24), pow(limb, 0.75))` in
  linear light, times `0.93 + 0.12 · gran`.
- **Granulation:** `q = vP / max(μ, 0.15) · 60`, `gran = noise(q + phase · 0.02) · 0.6 +
  noise(2.1 q − phase · 0.015) · 0.4` with upstream's value noise (`hash` from `sin`). `phase` is
  `bodylook.mjs` `sunPhase` of the scheduler's instant: its seconds modulo 100 000 s, computed in
  double precision, so the uniform changes only with an update and stands still while paused. The
  pattern jumps once when the phase wraps, every 27.8 hours of simulated time.
- **Corona** for `r ≥ 1`: `ang = atan(vP.y, vP.x)`, `streak = 0.55 + 0.45 · noise(7 ang, 1) ·
  noise(23 ang, 3)`, `glow = exp(−9 (r − 1)) · 0.45 + exp(−2.2 (r − 1)) · 0.13 · streak`, colour
  `(1, 0.45, 0.14) · glow`, alpha `clamp(1.4 glow, 0, 1) · (1 − smoothstep(2.4, 3.2, r))`. Over black
  it is about 59 in luminance just outside the disc, about 5 at 1.3 radii and below one level from
  2 radii on. Upstream's `atan` wraps at ±180° to the left of the disc; the streak pattern may show a
  seam there ([hardware-checklist.md](hardware-checklist.md#17-the-sun)).

**The live image.** The same item and pass read the disc from a picture instead while one is shown:
NASA's latest SDO picture of the disc with the live image on ([sun-image.md](sun-image.md)), or a
local test picture (`EarthView.sunImage`). `SunImageLayer.qml` holds the picture in two `Image`s
without mipmaps (a double buffer: a new picture loads outside the window into the one not shown and is
committed by the next scheduler update, which releases the old one), finds its disc on the middle row
by upstream's limb rule (the first pixel with R + G ≥ 60 from either side; plausible when the span
exceeds 40 % of the width) and gives `EarthView.sunImageDisc` (`{ center, radius, maxV, plausible,
width, height }`; radius 0 while none is shown). The sampler `sunImage` is bound to the shown `Image`,
and the uniforms `hasImage`, `imageCenter`, `imageRadius` and `imageMaxV` come from that disc, latched
with each update. With `hasImage` 1 (a plausible disc shown, its `Image` ready) the disc is
`srgbToLinear(textureLod(sunImage, (u, min(v, imageMaxV) · imageShare), 0)) · 1.08` with `(u, v) = imageCenter +
(vP.x, −vP.y) · imageRadius` (upstream's SDO branch), the corona stays, and the granulation's pacing
term is off. `imageMaxV` is the centre of the disc's last texel row (994.5 / 1024 on SDO's picture,
whose disc ends at row 994), so bilinear filtering never reaches the caption SDO burns into rows
995–1005. The texture is 2048 rows high, with the picture in its upper rows, which keeps it out of Qt
Quick's texture atlas ([Textures](#textures), [sun-image.md](sun-image.md#the-texture)); `imageShare` is
the picture's share of that height (0.5 for SDO's picture). A picture without a plausible disc is not shown: the procedural disc is drawn. While no
picture is shown the sampler is bound to an `Image` that never loads, and Qt binds its 128×128
transparent dummy texture (qtdeclarative `qsgrhishadereffectnode.cpp` `updateSampledImage`); the
procedural branch samples no texture.

**Pixels per redraw.** All of the item is blended; per pixel the disc makes two noise calls (eight
hashes) and the corona two noise calls, one `atan` and two `exp`. The item's size per view
(`globeScreenRect` with radius 3.2) and the disc's share of it:

| View | 3840×2160: item, disc | 2160×3840: item, disc |
|---|---|---|
| Whole Earth | 8,294,400 (100 %), disc 17.5 % | 8,294,400 (100 %), disc 17.5 % |
| Close-up | 8,294,400 (100 %), disc 58.3 % | 8,294,400 (100 %), disc 58.9 % |
| Horizon | 8,294,400 (100 %), disc 38.6 % | 8,294,400 (100 %), disc 45.7 % |
| Side View (either side) | 8,294,400 (100 %), disc 56.2 % | 8,294,400 (100 %), disc 40.3 % |
| Far Out | 2144×2144 = 4,596,736 (55.4 %), disc 7.2 % | 4,596,736 (55.4 %), disc 7.2 % |

In Whole Earth the camera stands 6.1 solar radii from the centre and the corona's box is larger than
the screen; in Close-up (1.97), Horizon (1.12) and Side View (3.15) it stands inside the corona. What
that costs on real hardware is in [measurement.md](measurement.md).

**Measured** by `tests/render/tst_sun.qml` ([Render tests](#render-tests)) in Whole Earth at 320×180:
the disc's centre is 216 in luminance and a pixel at 0.9 radii 185; over 600 s the granulation changes
about 90 % of the disc's pixels and none of the corona's; with the night sky on no disc pixel changes
while 2534 pixels around it gain light.

## Extension points

Functions in `shaders/earth.frag` that carry an upstream term and return a neutral value outside it:
the eclipse terms scale the light and return 1 and read no textures; the aurora term is added to the
output, returns 0 and reads only the aurora sampler.

| Function | Value outside the term | Upstream term it carries |
|---|---|---|
| `eclipse(P)` | 1 (no eclipse) | `moonShadow(vPos)`, the Moon's umbra and penumbra at the surface (scales the lit colour and the glint) |
| `eclipseCloud(N)` | 1 (no eclipse) | upstream's `occult()` term in the clouds' light, at the cloud shell |
| `auroraFlat(d, tca, m)` | `vec3(0)` (day side, outside the cap, below the floor, ray off the shell; not called with `auroraOn` 0) | `auroraMat` on the Earth's shell of radius 1.010, as `applyAurora` sets it up ([Auroras](#auroras)), added to the encoded output |

## Shader variants

`shaders/earth.frag` is one shader: the [solar eclipse](#solar-eclipse) is switched by the uniform
`eclipseOn`, the [auroras](#auroras) by the uniform `auroraOn` and the [detail window](#the-detail-window) by
`detailWindow.w`, not by compiled variants, so no pipeline is compiled when an eclipse starts or ends, a forecast is shown or
removed or a window appears. It has 13 samplers: five maps and eight tiles. OpenGL 3.0 and later, OpenGL ES 3.0 and Vulkan
guarantee at least 16 per fragment stage; OpenGL ES 2.0 guarantees only 8, so a context of that version may not run it.

**The first frame.** The first frame that draws the globe compiles `earth.frag` and is held until that is done. On
llvmpipe this is most of its work: at 960×540 the frame costs 0.66 to 0.77 s of CPU time with the tests' small maps and 0.67
to 0.78 s with the shipped ones, of which 0.12 to 0.15 s and 0.10 to 0.12 s remain with a shader that writes one colour
(8 runs each on the development host). Reading the shipped maps before that frame costs 0.1 s more than reading
the small ones.
Mesa inlines every function at every call and writes a loop with a constant bound out pass by pass (llvmpipe up to 32
passes), so a function costs as much compile time as it has call sites, times the taps of the loop it is called in.
Therefore `main()` calls `composite()` and `auroraFlat()` once, for pixels on and beside the globe alike, and
`tileTexel()` gets the constant `first`, which leaves four of the eight tile fetches in each of its calls. For the same
reason a point has one footprint for all its maps, `sampleMap()` reads pyramids and ordinary pictures in one loop and through one
fetch (`levelTexel()`), `main()` calls `waterOfColour()` once, for tiles and 8K maps alike, and
`cloudSoftAt()` has the footprint's taps and the B-spline's fetches in one loop. A loop bound
too large to be written out would shorten the compilation further but makes every later frame dearer on llvmpipe: by 24 to
28 % in Close-up with a detail window at 3840×2160 when all tap loops have it. A later frame there costs 1.03 to 1.10 s of CPU time by
day and 1.03 s with the day-night line through the picture, with NASA's tiles and without clouds. `tests/pacing/tst_globecost.qml` keeps the compile cost from growing.

On a real GPU the driver compiles the shader once and keeps the result on disk, as does Qt (the OpenGL program binaries or
the Vulkan pipeline cache), until the shader, the driver or Qt changes; the upload of the maps (25, 25 and 13 MB) comes with every
start. Decoding BC1 and BC3 on the CPU while sampling is llvmpipe's alone. This follows from the sources of Mesa and Qt; how long
the first frame takes there is measured by hand
([hardware-checklist.md section 38](hardware-checklist.md#38-8k-maps-stalls-while-a-map-uploads)).

**Scratch memory.** No shader of the package writes a local or global array or matrix and reads it with a computed index.
Such a variable cannot stay in registers. AMD's drivers, radeonsi for OpenGL and RADV for Vulkan, put it into scratch
memory, sized for all the waves the card can run at once: 384 to 400 bytes a vertex are 50 MiB on a Radeon RX Vega 64,
for each window, and the driver keeps them until the process ends. Uniforms may be indexed, and a matrix
times a vector of weights chooses among its columns without an index. `tests/node/shaders.test.mjs` checks the SPIR-V of every built
shader, from which the GLSL variants are made; what a card holds is checked by hand
([hardware-checklist.md section 30](hardware-checklist.md#30-iss-gpu-memory-of-the-views)).

`shaders/body.frag`, next to it, is the body shader: it draws [the Moon of the night
sky](#the-moon-and-the-planets), [the Earth & Moon view's Moon](#the-earth--moon-views-moon) and
[another body shown instead of the Earth](#other-bodies) (the disc, its map, its light, the Earth in
front, the [lunar eclipse](#lunar-eclipse), the limb haze, the halo and Saturn's rings). The lunar
eclipse is switched by the uniform `lunarEclipseOn`, the haze and the halo by `haloAmt > 0`, the rings
by `ringOuter > 0`, none by a compiled variant; `earth.frag` stays the Earth's shader alone.
`shaders/sun.frag` draws [the Sun](#the-sun): the procedural disc and the picture of the disc are
switched by the uniform `hasImage`, not by a compiled variant. `shaders/skypoint.frag` draws a planet
as a point. These are
fragment shaders with Qt Quick's default vertex stage; `body.frag` samples its map with `textureLod`,
so its GLSL 100 es variant carries `GL_EXT_shader_texture_lod`, as `earth.frag`'s does
(`qsb -d build/package/contents/shaders/body.frag.qsb`).

`tools/build.sh` compiles every shader to SPIR-V, GLSL 150, GLSL 120 and GLSL 100 es; the star
field's vertex shader `shaders/stars.vert` is compiled with `-b` (the batchable variant Qt Quick needs
for vertex shaders), and so are the constellation figures' `shaders/skylines.vert`, with
`shaders/skylines.frag`, and the [space station's path](#the-space-stations-marker-label-and-path)
`shaders/isspath.vert`, with `shaders/isspath.frag`; `shaders/issmarker.frag` draws the station's marker
with the default vertex stage. The path's stages and the marker read no texture and have no variants.
[The space station's model](#the-space-stations-model) has the vertex shader `shaders/issmodel.vert` and
`shaders/issmodel.frag`, without variants of their own; both use `centroid` interpolation, which GLSL 100 es does
not have, so `tools/build.sh` compiles them to GLSL 300 es too. An OpenGL ES 2.0 context cannot run them.
The star field, the figure lines and the station's model read their tables in the vertex stage, so
they need vertex texture fetch: OpenGL 3.0 and later and OpenGL ES 3.0 require at least 16 vertex texture units, while an
OpenGL 2.x or OpenGL ES 2.0 context may offer none. `textureLod` in
a fragment shader becomes `texture2DLod` with `GL_ARB_shader_texture_lod` in the GLSL 120 variant
and `texture2DLodEXT` with `GL_EXT_shader_texture_lod` (and `highp`) in the GLSL 100 es variant; an
OpenGL ES 2.0 context without that extension cannot run the shader. The headless render test runs on
Mesa llvmpipe in an OpenGL 4.6 compatibility-profile context, where Qt selects the GLSL 150
variant.

`body.frag.qsb` is `highp` too: its GLSL 100 es variant declares `precision highp float` and `precision highp int` for
the whole shader, so the lunar-eclipse term, the ray–sphere and the ray–plane intersections all run at full precision;
it carries `GL_EXT_shader_texture_lod` (`texture2DLodEXT` for the body map and the ring strip), and its GLSL 120
variant `GL_ARB_shader_texture_lod`. The compiled file is 13920 bytes. `earth.frag.qsb` is 47607 bytes, 177057
unpacked: a `.qsb` file is compressed with a window of 32 KiB, and every GLSL variant of this shader is longer than
that (about 36 KB), so the variants, almost equal, do not compress against each other. A shader that crosses that
length changes its file by far more than its content. `sun.frag.qsb` (5209 bytes) is `highp` in the same way: its GLSL
100 es variant declares `precision highp float` and `highp int`, so the granulation's phase (up to 1e5 s) and the
arguments of the hash's `sin` keep full precision (a `mediump` `sin` of such arguments would destroy the hash); it
carries `GL_EXT_shader_texture_lod` (`texture2DLodEXT` for the picture of the disc), its GLSL 120 variant
`GL_ARB_shader_texture_lod`. The eclipse and aurora terms are `highp` in every target of `earth.frag.qsb`: the GLSL
100 es variant declares `precision highp float` (and `highp int`), the GLSL 120 and 150 variants carry no precision
qualifiers (their floats are full precision), and the SPIR-V has no `RelaxedPrecision` decoration. To repeat the check
after `tools/build.sh`:

```sh
nix develop --command qsb -d build/package/contents/shaders/earth.frag.qsb | grep -n "precision"
nix build --inputs-from . nixpkgs#spirv-tools -o .scratch/spirv-tools
nix develop --command qsb -x spirv.100 -o .scratch/earth.spv build/package/contents/shaders/earth.frag.qsb
.scratch/spirv-tools/bin/spirv-dis .scratch/earth.spv | grep -c RelaxedPrecision   # prints 0
```

## Textures

The package ships the v1 texture set in `package/contents/textures/`. The directory also holds the
night-sky data textures `star-table.png`, `sky-lines.png` and `milkyway.ktx`
([development.md](development.md#night-sky-data)) and the Moon map `moon-sky.jpg`; the [star
field](#night-sky) loads `star-table.png` while the night sky is on, the [Milky Way](#milky-way) loads
`milkyway.ktx` once the view has been dark with the night sky on, [the Moon](#the-moon-and-the-planets)
loads `moon-sky.jpg` once it has been in view with the night sky on and while the [Earth & Moon
view](#the-earth--moon-views-moon) is shown, and the
[constellations](#constellations-and-deep-sky-objects) load `sky-lines.png` while they and the night
sky are on. The day map, the night
map and one of the relief and water maps are always loaded while the Earth is shown: `relief-water.ktx`, or beside
[detail tiles](#the-detail-window) `relief-water-coarse.ktx`; `clouds.jpg`, the bundled cloud map, is loaded in
the cloud mode `bundled`, and in `live` while no live map is held ([clouds.md](clouds.md)).

| File | Bytes | Pixels | Channels | Source |
|---|---|---|---|---|
| `day.ktx` | 25165892 | 8192×6144: the packed pyramid of an 8192×4096 map | RGB, BC1 (sRGB) | NASA's *Blue Marble: Next Generation*, October 2004, 21600×10800, its pale stripe beside 180° north of 83.6° N given the colour of the sea ([development.md](development.md#the-ground-pictures-stripe)), resized in linear light (Lanczos) |
| `night-linear.ktx` | 25165892 | 8192×6144: the packed pyramid of an 8192×4096 map | RGB, BC1 (linear light) | NASA's *Black Marble 2016*, 13500×6750, converted to linear light and resized in it (Lanczos) |
| `relief-water.ktx` | 12582980 | 4096×3072: the packed pyramid of a 4096×2048 map | R = normal x, G = normal y, B = their mean (no data), alpha = water, BC3 (linear) | relief: Earth Now's `normal.jpg` (red, green), read bilinearly; water: the exact water map `tools/water/water-2004.png`, 21600×10800, fitted ([development.md](development.md#the-exact-water-map)) |
| `relief-water-coarse.ktx` | 1769540 | 1536×1152: the packed pyramid of a 1536×768 map | as `relief-water.ktx` | as `relief-water.ktx`, the relief averaged by area |
| `clouds.jpg` | 671893 | 2048×1024 | grey = cloud coverage | the alpha channel of Earth Now's `clouds.png`, greyscale JPEG quality 90 |
| `moon-sky.jpg` | 160629 | 2048×256 | RGB (sRGB) | Solar System Scope's `8k_moon.jpg` (CC BY 4.0, not Earth Now's), 8192×4096, resized to 1024×512 in linear light (Lanczos), the northern and the southern half side by side, JPEG quality 86 |

**The packed pyramid.** Qt Quick uploads only level 0 of a compressed texture and never builds mip levels for
one, so the day map, the night map and the relief and water map carry their smaller levels in the same picture, and the shader picks the level
([Filtering](#filtering)). In the pyramid of a map of `W` × `W/2` texels level 0 lies at (0, 0) and level `l` ≥ 1, of
`W/2^l` × `W/2^(l+1)` texels, at `x = W (1 − 2^(1−l))`, `y = W/2`; the rest is black. The last level is `floor(log2 W) − 4`, 16 to
31 texels wide: level 9 of an 8192-texel map, 16 texels wide. Every level of the day and the night map is the 2×2 average of the one above in linear
light. Their files are KTX 1.1 files of one BC1 image: the day map as `GL_COMPRESSED_SRGB_S3TC_DXT1_EXT` (0x8C4C), which the GPU decodes to
linear light, the night map as `GL_COMPRESSED_RGB_S3TC_DXT1_EXT` (0x83F0). A GPU whose largest texture side is below
8192 pixels cannot hold them: Qt then reports the map as loaded and, under OpenGL, draws it black. There is no
fallback; the [README](../README.md) names the requirement.

BC1 against the uncompressed levels, peak signal-to-noise ratio in dB (`tools/bc1.mjs`; the encoder of the
Milky Way map, which takes a block's bounding box, reaches 36.7 and 42.3 dB at level 0):

| Map | L0 | L1 | L2 | L3 | L4 | L5 | L6 | L7 | L8 | L9 |
|---|---|---|---|---|---|---|---|---|---|---|
| `day.ktx` | 38.5 | 38.5 | 37.9 | 36.8 | 35.0 | 32.9 | 30.9 | 28.6 | 27.3 | 24.1 |
| `night-linear.ktx` | 43.8 | 44.2 | 44.6 | 45.1 | 45.7 | 46.0 | 46.4 | 46.3 | 45.9 | 44.4 |

**The relief-and-water pictures** `relief-water.ktx` and `relief-water-coarse.ktx` are packed pyramids too, in KTX 1.1 files
of one BC3 image (`GL_COMPRESSED_RGBA_S3TC_DXT5_EXT`, 0x83F3): red and green hold the relief, and alpha, which has blocks of
its own with eight values for 4×4 texels, holds the water. The wallpaper holds one of them: the fine `relief-water.ktx` without
[detail tiles](#the-detail-window), the small `relief-water-coarse.ktx` with them, whose texels are 0.23° wide. The last level of the fine picture is level 8, 16 texels wide, that of the coarse
one level 6, 24 texels wide. In the relief every level is the 2×2 average of the one above. The water is not a share but a value
for the step `smoothstep(0.25, 0.75, alpha)`: in level 0 the values whose step, after the bilinear reading, comes closest to the
exact map, so that a shore is sharper than a texel, with [scraps of water](#the-water-map) spread, and in every smaller level the value whose step is the share of water below
the texel, 0 where there is none. Both pictures come from `tools/build-textures.sh`, like `clouds.jpg`
([development.md](development.md#textures)).

### The water map

Where the Sun is reflected, the alpha of the relief and water map says, and under [detail tiles](#the-detail-window) that of the
night tiles, by their weight; what the shader makes of it is in [the detail window](#the-detail-window). All of them hold the exact
water map `tools/water/water-2004.png` ([development.md](development.md#the-exact-water-map)): `relief-water.ktx` at 4096 texels
of 0.088°, the night tiles at 13500 of 0.027°, and `relief-water-coarse.ktx`, which stands beside tiles where they have no weight,
at 1536 of 0.23°.

**Scraps of water** are spread when a map is made. A scrap is a group of touching texels above 0.25 that stays below 0.65 and holds less
water than half a texel, such as a pond or a piece of a side river: only the tips of its values reach over 0.25, and read bilinearly a tip is a bright line or star far narrower than a
texel. The dry texels around a scrap get the value 0.25, and its own values are lowered until it reflects as much light as before, so it shows as a faint
spot at least half a texel wide. Longer rivers stay as they are, and so do dry texels that also touch other water.

**The source** is NASA's MODIS land-water mask MOD44W of 2004 at 1/240° (about 460 m at the equator), corrected by the picture of
October 2004 that the day map and the tiles show.

**What counts as water:** connected waters of 50 km² and more, and pieces of 3 km² and more within 4 km of a river line of Natural
Earth, so rivers wherever NASA's mask holds them. Ground that is bright in the picture is not water, and what is blue in the
picture is water where the mask has water close by. South of 60° S, where the
mask calls the ice shelves water, the picture alone decides: blue is water north of 79° S, in patches of at least 10 km².
A strip of at most 2 km beside 180° with water on both sides is water, because the mask lacks texels in the sea there, nearly all of
them between 56° and 60° S. The gaps are one texel of the exact map wide, at most 1.2 km; the narrowest land that ends
at 180° with water across it, on Fiji, is 5.3 km wide.
In ten places the colour of the picture takes the dry ground out that is left. In "any" ground is land that is not water by its
colour; in "dry" its red must be at least its green too, so green water stays:

| Place | Latitude | Longitude | Land |
|---|---|---|---|
| Aral Sea | 43.3° N to 46.9° N | 58° E to 62° E | dry |
| Lake Chad, northern pool | 13.55° N to 14.4° N | 13° E to 14.2° E | any |
| Lake Chad, between the pools | 13.2° N to 13.5° N | 13° E to 13.88° E | any |
| Rann of Kutch | 23.85° N to 24.8° N | 68.2° E to 71.5° E | dry |
| Little Rann of Kutch | 23.15° N to 23.72° N | 70° E to 71.7° E | dry |
| Salt lakes of Australia | 33.5° S to 20° S | 115.5° E to 141° E | dry |
| Lake MacLeod | 24.9° S to 23.5° S | 113.4° E to 114.2° E | dry |
| Southern Thule | 59.65° S to 59.35° S | 27.5° W to 26.9° W | any |
| Visokoi Island | 56.8° S to 56.6° S | 27.4° W to 27° W | any |
| Zavodovski Island | 56.4° S to 56.2° S | 27.7° W to 27.4° W | any |

A day texel of the colour `c` in linear light is water by its colour where

```
smoothstep(0.4, 0.7, (c.b − c.r + 0.006) / (c.b + c.r + 0.006)) · (1 − smoothstep(0.3, 0.5, dot(c, (0.3, 0.5, 0.2))))
```

is above one half.

**A correction is made in the build of the exact map,** never in the shader: a row in the list of places of
`tools/water/target.py`, then `tools/build-water-map.sh` and `tools/build-textures.sh`. `tests/node/watermap.test.mjs` checks the
shipped picture at such places and at the water beside them.

**What stays wrong,** in the tiles as in the map unless it is said otherwise:

- **It is the water of 2004.** The eastern basin of the Aral Sea, dry today and green water in the picture, reflects (13272 km²),
  and so do the shallow north-east of the Caspian Sea, the flooded wetlands of Bangladesh and Mar Chiquita in Argentina at their
  extent of that year.
- **Lakes below 50 km² and small rivers** are missing, and a river of the map breaks off where NASA's mask loses it. So are
  islands and channels narrower than about 1/240°.
- **A texel of `relief-water.ktx` is 0.088° wide,** 9.8 km at the equator, so narrow rivers and small islands keep only their share of
  it where no tile is drawn.
  Niue, 18 km across, keeps a quarter of the glint, all of it along its shore.

The maps of [the bodies shown instead of the Earth](#other-bodies) are in
`package/contents/textures/planets/`, with upstream's file names; each is loaded only while its body
is shown. Sources: Solar System Scope's textures (CC BY 4.0, [`CREDITS.md`](../CREDITS.md)), all JPEG
quality 86 with 4:2:0 chroma subsampling, metadata stripped:

| File | Bytes | Pixels | Source and derivation |
|---|---|---|---|
| `planets/moon.jpg` | 2853379 | 4096×2048 | `8k_moon.jpg`, 8192×4096, resized in linear light (Lanczos) |
| `planets/mars.jpg` | 1345581 | 4096×2048 | `8k_mars.jpg`, 8192×4096, resized in linear light (Lanczos) |
| `planets/jupiter.jpg` | 848872 | 4096×2048 | `8k_jupiter.jpg` (4096×2048), re-encoded |
| `planets/saturn.jpg` | 331757 | 4096×2048 | `8k_saturn.jpg` (4096×2048), re-encoded |
| `planets/mercury.jpg` | 537458 | 2048×1024 | `2k_mercury.jpg`, re-encoded |
| `planets/venus.jpg` | 133843 | 2048×1024 | `2k_venus_atmosphere.jpg` (the cloud tops, as upstream), re-encoded |
| `planets/uranus.jpg` | 26508 | 2048×1024 | `2k_uranus.jpg`, re-encoded |
| `planets/neptune.jpg` | 61973 | 2048×1024 | `2k_neptune.jpg`, re-encoded |
| `planets/saturn-ring.png` | 5600 | 2048×4 | `8k_saturn_ring_alpha.png`, 8192×500, rows averaged (box filter) into an RGBA strip: `u` is the radius from the inner (1.22) to the outer (2.32) edge, alpha the rings' opacity |

Together the nine files are 6144971 bytes.

The mesh of [the space station's model](#the-space-stations-model) is a data texture too, loaded in the two ISS
views:

| File | Bytes | Pixels | Source and derivation |
|---|---|---|---|
| `iss-model.png` | 136502 | 2048×64 | NASA's model of the station, reduced to 10847 triangles of 12 RGB texels each by `tools/build-iss-model.mjs` ([development.md](development.md#the-stations-model)), lossless PNG without colour chunks |

The normal map's blue channel is dropped because the shading reads only its x and y. The
bundled cloud map is a one-component greyscale JPEG; the [live maps](clouds.md#live-map) are JPEGs that
carry their grey values in three equal components.

**Packed cloud maps.** A live cloud map has four bytes per texel on the GPU for one grey value, and a quarter of its rows
hold no data: beyond 67.5° of latitude the server's map is the mirror image of the rows below, faded to grey 232 between
76.5° and 87°. `package/contents/ui/cloudpack.mjs` turns the server's JPEG into one a quarter as high, without decoding a
pixel ([development.md](development.md#cloud-packer-module)): the rows within 67.5° are cut into three bands, which become
the red, the green and the blue of one picture as wide as the map. Neighbouring bands share 24 rows. For a map `W` texels wide:

| | Formula | 4096×2048 | 8192×4096 |
|---|---|---|---|
| Rows of the packed picture | `W / 8 + 16` | 528 | 1040 |
| The map's row that is row 0 of the red band | `W / 16` | 256 | 512 |
| Rows from the start of one band to that of the next | `W / 8 − 8` | 504 | 1016 |
| GPU memory, all levels | RGBA8 | 11534012 bytes (11.5 MB), 13 levels | 45437628 bytes (45.4 MB), 14 levels |
| GPU memory of the whole map | RGBA8 | 44739244 bytes (44.7 MB) | 178956972 bytes (179.0 MB) |

Within the data rows a packed picture holds exactly the texels of the whole one; the shader mirrors and fades the rest
([Filtering](#filtering)). Only a file of the server's form can be packed, because the shader replaces the rows beyond
67.5° by what that form has there; any other is refused with a reason. The `Image` of a packed map keeps its mip levels. The
wallpaper packs the live maps and shows the bundled map and [a live map that cannot be packed](clouds.md#live-map) whole; the
shader takes both forms.

A view that wants the 4096×2048 map shows the packed 8192×4096 one decoded at half its size when that is the one held
([clouds.md](clouds.md#sharing-between-views)). The JPEG library scales while it decodes (`sourceSize`), each block of 8×8 pixels to
4×4, so neighbouring blocks do not mix. The picture has 4096×520 texels and every figure of the table halved: 520 rows, 508 from
one band to the next, which share 12. That is not the layout of the packed 4096×2048 map, so `pictureBands()` of `cloudpack.mjs`
takes it from the picture's size.

GPU memory: Qt uploads each loaded image texture that is not compressed as RGBA8 (4 bytes per texel) with a full
mip chain, down to 1×1. Qt Quick holds these pictures at four bytes per pixel before the upload:
`QQuickDefaultTextureFactory` (qtdeclarative `src/quick/util/qquickpixmapcache.cpp`) keeps `Format_RGB32` and
`Format_ARGB32_Premultiplied` images as they are and converts every other integer format, such as the bundled cloud map's
`Format_Grayscale8`, to `Format_ARGB32_Premultiplied`. The maps load asynchronously, so this happens on Qt's reader
thread. The live cloud maps decode to `Format_RGB32` and need no conversion. `QSGPlainTexture`
(`src/quick/scenegraph/util/qsgplaintexture.cpp`) uploads the 32-bit image, so the bundled and the live cloud maps
cost 4 bytes per texel on the GPU too. Each screen's view holds its own copy:

| Texture | Pixels | Format, levels | Bytes |
|---|---|---|---|
| `day.ktx` | 8192×6144 | BC1, 1 level | 25165824 (24.0 MiB) |
| `night-linear.ktx` | 8192×6144 | BC1, 1 level | 25165824 (24.0 MiB) |
| `relief-water.ktx` | 4096×3072 | BC3, 1 level | 12582912 (12.0 MiB) |
| The three maps, per screen | | | 62914560 (60.0 MiB, 62.9 MB) |
| Beside a detail window `relief-water-coarse.ktx` in place of `relief-water.ktx` | 1536×1152 | BC3, 1 level | 1769472 (1.7 MiB) |

A compressed texture is uploaded in its own format, BC1 with 8 bytes per 4×4 block, BC3 with 16, and only its level 0
(qtdeclarative `src/quick/scenegraph/compressedtexture/qsgcompressedtexture.cpp`); its size equals the KTX header's
`imageSize`. Measured with apitrace traces on llvmpipe at 3840×2160, 2160×3840, 1920×1080 and 1080×1920: the day and
the night map are each one `glCompressedTexImage2D` of 8192×6144 pixels and 25165824 bytes, the relief and water map one of
4096×3072 pixels and 12582912 bytes. One Nvidia driver allocates the same, 24 MiB for each of the two and 12 MiB
([measurement.md](measurement.md#gpu-memory-on-nvidia)). AMD's radeonsi allocates exactly these three sizes too, for a picture with mip levels 13 % more when its sides are powers of two, for the
packed 8192×1040 cloud map 56.50 MiB, 30 % more, for a day tile of the detail pack 7.50 and for a night tile 5.06 MiB, and small buffers and textures in blocks of 2 MiB
([measurement.md](measurement.md#gpu-memory-on-amd)). What Intel's drivers allocate is to be measured with
[hardware-checklist.md section 37](hardware-checklist.md#37-8k-maps-gpu-memory).

A [detail window](#the-detail-window) adds, while it is shown, eight compressed textures of one level:

| Texture | Pixels | Format, levels | Bytes |
|---|---|---|---|
| Day tile | 3608×3608 | sRGB BC1, 1 level | 6508832 (6.5 MB) |
| Night tile | 2256×2256 | BC3, 1 level | 5089536 (5.1 MB) |
| A window, four of each, per screen | | | 46393472 (44.2 MiB, 46.4 MB) |
| The small relief picture in place of the fine one | | | −10813440 (−10.8 MB) |
| What a window adds to a view, per screen | | | 35580032 (33.9 MiB, 35.6 MB) |

Measured with apitrace traces of Close-up and Horizon on llvmpipe at 3840×2160 and 2160×3840, with the tiles of the detail pack: the
eight tiles and the small relief picture are `glCompressedTexImage2D` uploads of the sizes above, and none enters an atlas. Replacing a
window by one column, by one without a common tile, and leaving a close view and entering it again before a frame was drawn: the frame
that uploads the new tiles begins by deleting the old ones, or comes later, so the tiles held never exceed one window. Tiles that are
wanted no more are deleted with the frame after the update that releases them.

**The change of the relief picture** in the same traces. Tiles coming: one frame uploads the small picture, the next one begins by
deleting the fine one, and this frame or a later one uploads the eight tiles after that. Tiles going: a frame begins by deleting the
tiles, this frame or a later one uploads the fine picture after that, and the next one deletes the small picture. So no OpenGL call
finds the fine picture and a tile together. The view asks for files only when the scene graph has given the textures of the other
kind up and that frame has been swapped; the driver's texture goes with the first calls of the next frame, before the first new
upload. For one frame of each change both relief pictures are held, 1769472 bytes (1.8 MB) more than without a window.

The night sky adds, while it is on, the star table (loaded without mipmaps) and the two star meshes,
and, once the view has been dark, the Milky Way map. A `GridMesh` of resolution `(w, h)` holds
`(w + 1)(h + 1)` vertices of 16 bytes (position and texture coordinate, two floats each) and
`2h(w + 2)` 16-bit indices (qtdeclarative `src/quick/items/qquickshadereffectmesh.cpp`,
`QQuickGridMesh::updateGeometry`). The Milky Way map is a compressed texture too:

| Night-sky item | Size | Bytes |
|---|---|---|
| `star-table.png` | 4096×7, RGBA8, 1 level | 114688 (0.11 MB) |
| Star meshes, vertices | 65,536 + 7,232 | 1164288 (1.16 MB) |
| Star meshes, indices | 65,538 + 7,234 | 145544 (0.15 MB) |
| Night sky before the first dark update, per screen | | 1424520 (1.36 MiB, 1.42 MB) |
| `milkyway.ktx` | 4096×2048, BC1, 1 level | 4194304 (4.00 MiB, 4.19 MB) |
| Night sky with the Milky Way map, per screen | | 5618824 (5.36 MiB, 5.62 MB) |

The Moon adds, once it has been in view, its map with a full mip chain and, once drawn, Qt's
128×128 dummy texture in the ring sampler of its `ShaderEffect` ([Other bodies](#other-bodies),
Samplers; the planets hold no texture):

| Night-sky item | Size | Bytes |
|---|---|---|
| `moon-sky.jpg` | 2048×256, RGBA8, 12 levels | 2796220 (2.67 MiB, 2.80 MB) |
| Ring sampler's dummy texture | 128×128, RGBA8, 1 level | 65536 (0.07 MB) |
| The Moon, per screen | | 2861756 (2.73 MiB, 2.86 MB) |

Qt creates the dummy texture on the effect's material the first time the material is drawn with a
sampler that has no texture, and deletes it with the material, that is with the item's scene-graph
node (qtdeclarative `src/quick/scenegraph/qsgrhishadereffectnode.cpp` `updateSampledImage` and
`~QSGRhiShaderEffectMaterial`). Hiding the item keeps its node (`src/quick/items/qquickwindow.cpp`
`updateDirtyNode`); the node is deleted when the item's width or height becomes zero
(`src/quick/items/qquickshadereffect.cpp` `handleUpdatePaintNode`) or with the item. Computed from
these sources, the night sky's Moon keeps its dummy texture while its rectangle is not empty, also
while it is hidden behind the Earth or in the Earth & Moon view, and releases it once the Moon leaves
the frame, the night sky is switched off or another body is shown; its map stays loaded when the Moon leaves the frame. An
apitrace trace on llvmpipe shows the night sky's Moon uploading its dummy texture with its first frame
and keeping it in the Earth & Moon view (below).

The Earth's `ShaderEffect` (`earthEffect`) has ten samplers that can be without a texture: the cloud
sampler, bound to a cloud `Image` without a source in the cloud mode `off`, the aurora sampler,
bound to the never-loaded `auroraImageNone` while no aurora grid is committed (always with the
auroras off, [Auroras](#auroras)), and the eight tile samplers, bound to the never-loaded `detailTileNone` while no
[detail window](#the-detail-window) is shown. Qt gives all of them the material's one 128×128
dummy texture, one level of RGBA8, 65536 bytes (0.07 MB). Measured with apitrace traces of 3840×2160 views on
llvmpipe: with the auroras off, in the cloud mode `off` the view uploads the three maps and one
128×128 texture with its first globe frame, in `bundled` the three maps, the cloud map and one 128×128 texture, and in
`bundled` with a grid committed by the first globe frame the grid too and still one 128×128 texture. The Earth's dummy
texture is therefore created with the first frame that draws the Earth without a detail window and, computed from the
sources above, kept until the Earth's item has an empty rectangle or the view is destroyed. Measured, the traces keep it
after a change from `off` to `bundled`, after a change from `bundled` to `off` and back, while Mars
and then the Sun are shown after the Earth was drawn with `off`, after a grid is committed and while a detail window is
shown. In the wallpaper every view that has drawn the Earth holds it. Once the view holds the Earth's
dummy texture, every total below that holds a cloud map, and every total of another body and of the
Sun, is 65536 bytes (0.07 MB) higher. The dummy textures of the other bodies' and of the Sun's `ShaderEffect` are likewise kept
after their body is left (below): once the view has drawn a body without rings, and once it has
drawn the Sun without a picture, every total below that holds the Earth's maps is 65536 bytes
(0.07 MB) higher for each, 131072 bytes (0.13 MB) with both.

The cloud map adds, per cloud mode:

| Cloud mode | Cloud texture | Cloud bytes | Total per screen, night sky off | Night sky on, before the first dark update | Night sky on, Milky Way map loaded |
|---|---|---|---|---|---|
| `off` | Qt's dummy texture, 128×128, 1 level | 65536 (0.07 MB) | 62980096 (63.0 MB) | 64404616 (64.4 MB) | 68598920 (68.6 MB) |
| `bundled`, or `live` before the first live map | `clouds.jpg`, 2048×1024, 12 levels | 11184812 (10.7 MiB) | 74099372 (74.1 MB) | 75523892 (75.5 MB) | 79718196 (79.7 MB) |
| `live`, zoom up to 1 | packed 4096×2048 live map, 4096×528, 13 levels | 11534012 (11.0 MiB) | 74448572 (74.4 MB) | 75873092 (75.9 MB) | 80067396 (80.1 MB) |
| `live`, zoom up to 1, from the larger file | packed 8192×4096 live map at half its size, 4096×520, 13 levels | 11358908 (10.8 MiB) | 74273468 (74.3 MB) | 75697988 (75.7 MB) | 79892292 (79.9 MB) |
| `live`, zoom above 1, also the ISS views (without their model) | packed 8192×4096 live map, 8192×1040, 14 levels | 45437628 (43.3 MiB) | 108352188 (108.4 MB) | 109776708 (109.8 MB) | 113971012 (114.0 MB) |
| `live`, a map that cannot be packed | whole live map, at most 4096×2048, 13 levels | 44739244 (42.7 MiB) | 107653804 (107.7 MB) | 109078324 (109.1 MB) | 113272628 (113.3 MB) |

[decisions.md](decisions.md) sets two budgets of GPU memory per screen: at most 125 MB in views up to
zoom 1.5 and at most 155 MB in close views (zoom above 1.5); the night sky with the Milky Way map
and the Moon map counts toward them. With the Moon map loaded too the totals are 82.6 MB (82579952 bytes) with
the bundled map, 71.5 MB without clouds, 82.9 MB (82929152 bytes) with the packed 4096×2048 map and 116.8 MB (116832768 bytes)
with the packed 8192×4096 one. The Earth's, the bodies' and the Sun's dummy textures, when held (above), add 65536 bytes
(0.07 MB) each: at most 83.1 MB (83125760 bytes) up to zoom 1 and 117.0 MB (117029376 bytes) above it. Side View, with zoom 1.25,
holds the 8192×4096 map within the 125 MB budget. With the wallpaper's switch of the finest live clouds off
([clouds.md](clouds.md#the-switch-of-the-finest-map)) a view above zoom 1 holds the packed 4096×2048 map, or the larger file's picture at half its size, so
its totals are those of a view up to zoom 1, at least 33903616 bytes (33.9 MB) smaller. The larger file at half its size takes 175104 bytes (0.2 MB) less than the packed
4096×2048 map, so the totals with that map are the larger ones. A view up to zoom 1 with a map that cannot be packed holds with
everything at most 117237906 bytes (117.2 MB), Earth & Moon 117303442 (117.3 MB), within 125 MB by 7.7 MB. The largest totals, with everything a view can hold, are in the
tables of the auroras and of the space station below.

In the [Earth & Moon view](#the-earth--moon-views-moon) the Moon map is loaded for the view's Moon,
with the night sky on or off, and the live cloud map is the packed 4096×2048 one or the larger file at half its size (the view's own zoom stays
far below 1, [clouds.md](clouds.md)). When the night sky's Moon already holds the map, the view's
Moon `Image` of the same file uses the same GPU texture, so the map counts once: measured with an
apitrace trace on llvmpipe of a Whole Earth view whose night-sky Moon was drawn, switched to the
Earth & Moon view, which uploads one texture of the map, as many as a run that starts in the view. The
view's Moon adds its own dummy texture in its ring sampler (65536 bytes). The same trace uploads one
128×128 texture with the view's Moon's first frame, keeps the night sky's Moon's, and deletes the
view's Moon's on the return to Whole Earth; a run that starts in the view uploads one for the Moon.
The view's totals per screen, with one Moon dummy texture:

| Cloud mode | Night sky off | Night sky on, before the first dark update | Milky Way map loaded | Milky Way map and constellations |
|---|---|---|---|---|
| `off` | 65841852 (65.8 MB) | 67266372 (67.3 MB) | 71460676 (71.5 MB) | 72036120 (72.0 MB) |
| `bundled` | 76961128 (77.0 MB) | 78385648 (78.4 MB) | 82579952 (82.6 MB) | 83155396 (83.2 MB) |
| `live` | 77310328 (77.3 MB) | 78734848 (78.7 MB) | 82929152 (82.9 MB) | 83504596 (83.5 MB) |

After a switch from a view whose night-sky Moon was drawn, both Moons' dummy textures are held with
the night sky on, 65536 bytes more: at most 83570132 bytes (83.6 MB) with the live map, the Milky Way map and the
constellations. With the Earth's, the bodies' and the Sun's dummy
textures held too (above) it is at most 83766740 bytes (83.8 MB), within the 125 MB budget by 41.2 MB. Leaving the view
clears its map's source and releases its Moon's dummy texture.

The constellations add, while they and the night sky are on:

| Constellations item | Size | Bytes |
|---|---|---|
| `sky-lines.png` | 4096×1, RGBA8, 1 level | 16384 (0.02 MB) |
| Line mesh, vertices and indices | 5,944 and 5,946 | 95104 + 11892 (0.11 MB) |
| Glyph cache | two single-channel textures, one per font weight | 452064 (0.45 MB) |
| Constellations, per screen | | 575444 (0.58 MB) |

The glyph cache is Qt Quick's distance-field cache (qtdeclarative
`src/quick/scenegraph/qsgrhidistancefieldglyphcache.cpp`): one `RED_OR_ALPHA8` texture (one byte per
texel) per font, sized to the bounding rectangle of the glyph cells allocated in it and re-created
larger when a new glyph does not fit. Measured with apitrace traces of the night Horizon view at
1920×1080 (45° N 10° E, 2024-12-21 00:00 UTC) on llvmpipe, six runs with and without the eight names
of the Moon and the planets drawn: two textures, 1026×120 and 1869×176 texels in the largest run and
777×174 and 877×221 in the smallest (0.33 to 0.45 MB; the packing order varies between runs and
outweighs the names' glyphs), the larger total given above. With the constellations on, the totals
with the Milky Way and Moon maps loaded become 72.0 MB without clouds, 83.5 MB (83504596 bytes) with
the packed 4096×2048 live map and 117.4 MB (117408212 bytes) with the packed 8192×4096 one; with the
Earth's, the bodies' and the Sun's dummy textures held too (above) 83.7 MB (83701204 bytes) and 117.6 MB (117604820 bytes).

With [another body](#other-bodies) shown, the view holds that body's map instead of the Earth's
three maps and its cloud map (the body map with a full mip chain, the ring strip as one level of
RGBA8, `mipmap: false`; without rings, Qt's 128×128 dummy texture in the ring sampler, one level of
RGBA8, 65536 bytes); the night sky's items are those above, without the Moon map (the night sky
draws no Moon and planets then). The bodies' `ShaderEffect` (`bodyEffect`) creates its dummy
texture with the first frame that draws a body without rings and, computed from the sources above,
keeps it until its item has an empty rectangle or the view is destroyed. Measured with apitrace traces
of a Whole Earth view on llvmpipe: Mars uploads one 128×128 texture right after its map with its
first frame; Saturn shown first uploads none; Jupiter after Mars uploads no second one; Saturn after
Mars holds the dummy texture next to its ring strip; the Sun and the Earth shown afterwards keep it,
and the view's destruction deletes it. Once the view has drawn the Earth without a cloud map or without an
aurora grid it also keeps the Earth's dummy texture, and once it has drawn the Sun without a picture the Sun's (below),
each 65536 bytes (0.07 MB) more than each total below; Saturn's totals are 65536 bytes higher too
once a body without rings has been drawn. With all of them held, the totals with the Milky Way map
and the constellations are at most 51130120 bytes (51.1 MB) for the Moon, Mars and Jupiter,
51162888 bytes (51.2 MB) for Saturn and 17575688 bytes (17.6 MB) for Mercury, Venus, Uranus and
Neptune:

| Body | Maps | Night sky off | Night sky on, before the first dark update | Milky Way map loaded | Milky Way map and constellations |
|---|---|---|---|---|---|
| Moon, Mars, Jupiter | 4096×2048, 13 levels, and the dummy texture (65536) | 44804780 (44.8 MB) | 46229300 (46.2 MB) | 50423604 (50.4 MB) | 50999048 (51.0 MB) |
| Saturn | 4096×2048, 13 levels, and the ring strip 2048×4, 1 level (32768) | 44772012 (44.8 MB) | 46196532 (46.2 MB) | 50390836 (50.4 MB) | 50966280 (51.0 MB) |
| Mercury, Venus, Uranus, Neptune | 2048×1024, 12 levels, and the dummy texture (65536) | 11250348 (11.3 MB) | 12674868 (12.7 MB) | 16869172 (16.9 MB) | 17444616 (17.4 MB) |

With [the Sun](#the-sun) shown the view holds no map: without a picture the item's sampler is bound
to Qt's 128×128 transparent dummy texture, one level of RGBA8, 65536 bytes (0.07 MB) per screen; with
the night sky on before the first dark update 1490056 bytes (1.49 MB), with the constellations too
2065500 bytes (2.07 MB). The Sun's sky is never dark, so the Milky Way map is never loaded. The Sun's
`ShaderEffect` (`sunEffect`) creates its dummy texture with the first Sun frame drawn without a
picture and, computed from the sources above, keeps it until its item has an empty rectangle or the
view is destroyed. Measured with apitrace traces of a Whole Earth view on llvmpipe: the Sun uploads
one 128×128 texture with its first frame, shown first or after Mars; Mars and the Earth shown
afterwards keep it, and the view's destruction deletes it. Once the view has drawn the Earth without a
cloud map or without an aurora grid, the Earth's dummy texture, and once it has drawn a body without rings, the
bodies' (above), each add 65536 bytes (0.07 MB) to each of the Sun's totals: with both, at most
196608 bytes (0.20 MB) with the night sky off, 1621128 bytes (1.62 MB) before the first dark update
and 2196572 bytes (2.20 MB) with the constellations. [The live image](sun-image.md) is not waited
for, so the Sun's first frame is drawn without it and creates the dummy texture; the picture is
held next to the dummy texture, only while the Sun is shown with it. Measured: the picture is
uploaded after the procedural frames without deleting the dummy texture, and leaving the Sun deletes
the picture and keeps the dummy texture. The local picture `sunImage` (a test input) is waited for,
so a Sun shown with it from its first frame creates no dummy texture (measured). With the live image
and the Sun's dummy texture:

| Sun item | Size | Bytes |
|---|---|---|
| SDO picture (1024×1024 in the upper half) | 1024×2048, RGBA8, 1 level | 8388608 (8.39 MB) |
| The Sun with the picture and its dummy texture, night sky off, per screen | | 8454144 (8.45 MB) |
| Night sky on, before the first dark update | | 9878664 (9.88 MB) |
| Night sky on, with the constellations | | 10454108 (10.45 MB) |

The Earth's and the bodies' dummy textures, when held, add 65536 bytes each: at most 8585216,
10009736 and 10585180 bytes (8.59, 10.01 and 10.59 MB). At a commit the old and the new picture exist
together around that scene-graph synchronisation: 16842752 bytes (16.84 MB) with the Sun's dummy
texture and the night sky off, 18842716 bytes (18.84 MB) with the night sky and the constellations,
and up to 131072 bytes (0.13 MB) more with the Earth's and the bodies' dummy textures. In main
memory Qt Quick's pixmap cache keeps the decoded picture as a 32-bit image, 8388608 bytes (8 MiB) once per process, and another while a new one loads; its 8 MiB is above Qt
Quick's 2 MiB cache of unreferenced pixmaps, so a released picture is not kept.

Every body and the Sun are within the 125 MB budget in every view, by 73.8 MB at the least (Saturn
with all three dummy textures held, 125000000 − 51162888 = 73837112 bytes), and well below the
Earth's totals. A switch between the Earth and a body never holds both sets (the two-phase switch of
[Other bodies](#other-bodies)): measured with an apitrace trace of a switch to Mars and back, the textures of the
maps left are deleted with the frame before the one that uploads the new maps. The peak is the larger set, the
Earth's, whose totals are given above
(at most 117604820 bytes, 117.6 MB, above zoom 1 with the packed 8192×4096 live map, the Milky Way and
Moon maps, the constellations and the Earth's, the bodies' and the Sun's dummy textures held); the
night-sky items and the held dummy textures stay loaded across the switch and count in both. When the GPU
memory is actually released depends on the driver: one Nvidia driver gives it back after one to two minutes, or not while
plasmashell runs ([measurement.md](measurement.md#gpu-memory-on-nvidia)). On one AMD card the map of a left body was still allocated a minute after the return to the
Earth, so the process can hold more than one set there although the wallpaper uses one ([measurement.md](measurement.md#gpu-memory-on-amd)). Intel is open.
In main memory, Qt Quick's pixmap cache keeps the decoded body map as a 32-bit image while it is shown
(4096 × 2048 × 4 = 33554432 bytes, 32 MiB, or 8 MiB for a 2048×1024 map).

During a swap the old and the new cloud map exist together until the old one is released. Qt Quick
creates an `Image`'s texture when a consumer first asks for it, here the shader after the update that commits the map, and
that update clears the old map's image source. The peaks per screen, and how far they are from the budget of the views they occur in:

| Swap | Night sky off | Milky Way and Moon maps loaded | Everything held |
|---|---|---|---|
| Bundled to packed 4096×2048 (the first live map, zoom up to 1) | 85633384 (85.6 MB) | 94113964 (94.1 MB) | 95197312 (95.2 MB), within 125 MB by 29.8 MB |
| Packed 4096×2048 to packed 4096×2048 (a new live map, zoom up to 1) | 85982584 (86.0 MB) | 94463164 (94.5 MB) | 95546512 (95.5 MB), within 125 MB by 29.5 MB |
| Packed 8192×4096 at half its size to the same (a new live map, zoom up to 1, while another view needs the larger file) | 85632376 (85.6 MB) | 94112956 (94.1 MB) | 95196304 (95.2 MB), within 125 MB by 29.8 MB |
| Packed 4096×2048 to the same in the Earth & Moon view | 88844340 (88.8 MB) | 94463164 (94.5 MB) | 95612048 (95.6 MB), within 125 MB by 29.4 MB |
| Packed 4096×2048 to packed 8192×4096 (into a view above zoom 1) | 119886200 (119.9 MB) | 128366780 (128.4 MB) | 129450128 (129.5 MB): Side View above 125 MB by 4.5 MB, close views within 155 MB by 25.5 MB |
| Packed 8192×4096 to the same picture at half its size (back into a view up to zoom 1) | 119711096 (119.7 MB) | 128191676 (128.2 MB) | 129275024 (129.3 MB), above 125 MB by 4.3 MB |
| Packed 8192×4096 to packed 8192×4096 (a new live map above zoom 1) | 153789816 (153.8 MB) | 162270396 (162.3 MB) | 163353744 (163.4 MB): Side View above 125 MB by 38.4 MB, close views above 155 MB by 8.4 MB |

"Everything" is the night sky with the Milky Way map, the Moon and the constellations, an aurora grid and the Earth's,
the bodies' and the Sun's dummy textures (in the Earth & Moon view both Moons' too). A swap from the 8192×4096 map to a packed
4096×2048 one, which a view up to zoom 1 makes only when that one is the newer, has the same sum as the way there and exceeds its
budget by 4.5 MB. The ISS views have a table of their own below. In Side View the swap of two
8192×4096 maps lies above the budget in every configuration, in close views once the Milky Way map or the Moon map is loaded: without the Moon map
159.4 MB (159408640 bytes), without the Milky Way map 158.1 MB (158076092 bytes). A map that cannot be packed takes 0.7 MB less than the packed 8192×4096 one, in the swaps too. Traced on
llvmpipe in both orientations, in Whole Earth, Side View, Close-up, Horizon and the ISS views: the frame
of the swap uploads the new map, and the next frame deletes the old one, so a peak lasts one redraw interval, and in a view paused
right after the swap until the resume. When the driver releases the GPU memory is another
matter ([measurement.md](measurement.md#gpu-memory-on-nvidia)).

The [auroras](#auroras) add, while a grid is committed, its picture; without a grid the aurora
sampler holds the Earth's dummy texture (above), shared with the cloud sampler in the cloud mode
`off`:

| Aurora item | Size | Bytes |
|---|---|---|
| Grid picture (`aurora.mjs`, `mipmap: false`) | 4096×19, RGBA8, 1 level | 311296 (0.31 MB) |
| Without a grid: the Earth's dummy texture | 128×128, RGBA8, 1 level | 65536 (0.07 MB) |

When a newer grid is committed or the grid is released (auroras off, another body shown), the old
picture is freed at once and its texture with the window's next frame after the commit's. The grid
`Image`s load without Qt Quick's pixmap cache (`cache: false`), so clearing the source destroys the
picture (`qquickpixmapcache.cpp` `QQuickPixmapData::release`). The scene graph gives the texture up at the
end of the commit's synchronisation (`qsgcontext.cpp` `QSGRenderContext::endSync`), and Qt's rendering
layer deletes it when the next frame begins (qtbase `qrhigles2.cpp` `executeDeferredReleases`). With
`cache: true` the pixmap cache would hold the released picture and its texture until its 30 s expiry
timer. Measured with apitrace traces on llvmpipe, at 3840×2160 with the night sky off and on, at
2160×3840, and for a forecast fetched from a loopback server: the commit's frame uploads the new grid
and samples only that, and the following frame deletes the old grid's texture before it draws anything;
with no frame for 20 s after the commit, the old texture stays for those 20 s. A grid released by
switching the auroras off or by showing Mars is deleted in the same way. No draw samples a deleted grid
texture.

The commit peak is therefore 2 × 311296 = 622592 bytes (0.62 MB) from the commit's frame to the next
one, once per file (every 30 minutes at the most). That is one redraw interval
([pacing.md](pacing.md#redraw-interval)): at 3840×2160 in `fixed` 1.07 s in Horizon, 3.44 s in
Close-up and 20.5 s in Whole Earth, never more than 60 s while the view draws; a view paused right
after a commit keeps the old texture until it is resumed. The totals per screen with a grid committed
and the Earth's dummy texture held:

| Case | With the grid | From a commit to the next frame |
|---|---|---|
| Night sky off, cloud mode `off` | 63291392 (63.3 MB) | 63602688 (63.6 MB) |
| Night sky off, bundled map | 74476204 (74.5 MB) | 74787500 (74.8 MB) |
| Night sky off, packed 4096×2048 live map | 74825404 (74.8 MB) | 75136700 (75.1 MB) |
| Night sky off, packed 8192×4096 live map | 108729020 (108.7 MB) | 109040316 (109.0 MB) |
| Largest total up to zoom 1 (above: 83701204) | 84012500 (84.0 MB) | 84323796 (84.3 MB) |
| Largest total above zoom 1 (above: 117604820) | 117916116 (117.9 MB) | 118227412 (118.2 MB) |
| Earth & Moon view, largest (above: 83766740) | 84078036 (84.1 MB) | 84389332 (84.4 MB) |

Every case is within its budget, also during a commit: the close views by at least 36.8 MB, Side View by at least 6.8 MB, the
views up to zoom 1 and the Earth & Moon view by at least 40.6 MB. In main memory each view keeps its own decoded copy of the
committed picture, 311296 bytes, and a second one while a new picture is loaded and not yet committed;
a released one is freed at once.

The [space station](#the-space-stations-marker-label-and-path) adds, while it is switched on (the wallpaper's default) and
the Earth is shown:

| Station item | Size | Bytes |
|---|---|---|
| Path mesh, vertices and indices | 842 and 844 | 13472 + 1688 (0.02 MB) |
| The label's glyphs | 46×109, one byte per texel, 1 level | 5014 (0.01 MB) |
| Marker, label and path, per screen | | 20174 (0.02 MB) |

Measured with apitrace traces on llvmpipe of Close-up at 3840×2160 and 2160×3840 (2026-12-22 16:31 UTC, 50.09° N
14.40° E, the marker in view) with the station off and on, and of Whole Earth: the two buffers and one glyph texture
are all that the station adds. The path and the marker sample no texture, so they create no dummy texture, and
nothing enters or creates a texture atlas. The glyph texture is 46×109 texels in the four runs of Close-up and 71×55 in
Whole Earth. With the constellations on (three runs each with the station off and on) there is no texture of its
own: the label has the weight of the constellations' names, and its letters lie in their glyph texture,
whose size varies more between runs than two letters add. The totals below count the 5014 bytes all the
same. With the station off nothing of this is allocated. The totals per screen with every dummy texture held:

| Case | With the station | From an aurora commit to the next frame |
|---|---|---|
| Night sky off, bundled map, a grid committed (above: 74476204) | 74496378 (74.5 MB) | 74807674 (74.8 MB) |
| Largest total up to zoom 1 (above: 84012500) | 84032674 (84.0 MB) | 84343970 (84.3 MB) |
| Largest total above zoom 1 (above: 117916116) | 117936290 (117.9 MB) | 118247586 (118.2 MB) |
| Earth & Moon view, largest (above: 84078036) | 84098210 (84.1 MB) | 84409506 (84.4 MB) |

Without a detail window the largest total of the close views is within the 155 MB budget by 37.1 MB, that of Side View
within the 125 MB budget by 7.1 MB, the views up to zoom 1 by 41.0 MB and Earth & Moon by 40.9 MB. With the switch of the
finest live clouds off, Side View, Close-up and Horizon hold at most the 84032674 bytes (84.0 MB) of a view up to zoom 1. The cloud swap peaks above are 0.02 MB higher.

With a [detail window](#the-detail-window) shown, which only close views have, 35580032 bytes more:

| Case, close views | Without a window | With a window | Against 155 MB |
|---|---|---|---|
| Largest total | 117936290 | 153516322 (153.5 MB) | within by 1.5 MB |
| From an aurora commit to the next frame | 118247586 | 153827618 (153.8 MB) | within by 1.2 MB |
| Cloud swap, 4096×2048 to 8192×4096 (everything held, without the station) | 129450128 | 165030160 (165.0 MB) | above by 10.0 MB |
| Cloud swap, 8192×4096 to 8192×4096 (the same) | 163353744 | 198933776 (198.9 MB) | above by 43.9 MB |

A close view with a window is within the 155 MB budget with everything it can hold, because it holds the small relief picture: with the fine
one it would take 164.3 MB. With the packed 4096×2048 cloud map, and so with the switch of the finest live clouds off, the total is
119612706 bytes (119.6 MB). While a window comes or goes, a view holds both relief pictures and no tile for one frame, at most
119705762 bytes (119.7 MB). A window replaced adds nothing to these, because the old tiles go before the new ones come. The two swaps
last from the frame that uploads the new cloud map to the next one. They are peaks that
[decisions.md](decisions.md#8kultra-detail) names as ones that may lie above the budget.

Traced on llvmpipe with a live map from a loopback server and everything but the station switched on, in views that had shown
Mars, the Sun and the night sky's Moon: Whole Earth, Side View, Close-up, Horizon and Earth & Moon at 3840×2160 and at 2160×3840, Close-up
and Horizon without and with a detail window, and with one while a new aurora grid and each of the two cloud maps came. The textures
held in each are the ones of these tables, and their sizes, with this section's figures for the meshes, for the glyphs, for the station and for the dummy textures the traced path did not hold,
add up to exactly these totals.

[The space station's model](#the-space-stations-model) adds, while its item exists, that is in the two [ISS
views](camera.md#the-iss-views):

| Model item | Size | ISS Chase | Above the ISS |
|---|---|---|---|
| `iss-model.png` | 2048×64, RGBA8, 1 level | 524288 | 524288 |
| Mesh, vertices and indices | 65082 and 65084 | 1041312 + 130168 | 1041312 + 130168 |
| Layer | pixels on a 4K screen | 939×637 | 568×370 |
| Layer, picture | RGBA8, 1 level | 2392572 | 840640 |
| Layer, 4 samples a pixel | RGBA8 | 9570288 | 3362560 |
| Layer, depth and stencil, 4 samples a pixel | 4 bytes a sample | 9570288 | 3362560 |
| The model, per screen | | 23228916 (23.2 MB) | 9261528 (9.3 MB) |

The layer is 36 bytes a device pixel. Measured with apitrace traces on llvmpipe of Whole Earth at 3840×2160 and
2160×3840 with the bundled cloud map, without the model and with it for each view: these are all the model adds, the
same in both orientations, and loading `iss-model.png` creates one 2048×64 texture of one level and no texture of an
atlas's size. A second pose allocates nothing. Destroying the item frees the layer and the mesh with the next frame;
the table's texture goes with Qt's 30 s expiry timer of the pixmap cache. At device pixel ratios of 1.25 and 1.5 the
layer has one texel per device pixel too.

An ISS view holds the packed 8192×4096 cloud map ([clouds.md](clouds.md#the-iss-views)). Its largest total has the night
sky with the Milky Way, the Moon and the constellations, an aurora grid and every dummy texture held (117916116
bytes, above); the station's marker and label are not drawn there:

| Case, per screen | ISS Chase | Above the ISS |
|---|---|---|
| Everything else that a view with the packed 8192×4096 cloud map can hold | 117916116 | 117916116 |
| The model | 23228916 | 9261528 |
| The path's mesh | – | 15160 |
| Largest total | 141145032 (141.1 MB) | 127192804 (127.2 MB) |
| Below the 155 MB budget of close views by | 13854968 (13.9 MB) | 27807196 (27.8 MB) |
| With a map that cannot be packed | 140446648 (140.4 MB) | 126494420 (126.5 MB) |

| Swap, everything held | ISS Chase | Above the ISS |
|---|---|---|
| Packed 4096×2048 to packed 8192×4096 (entering from a view up to zoom 1), 11534012 more | 152679044 (152.7 MB), within by 2.3 MB | 138726816 (138.7 MB), within by 16.3 MB |
| Packed 8192×4096 to packed 8192×4096 (a new live map), 45437628 more | 186582660 (186.6 MB), above by 31.6 MB | 172630432 (172.6 MB), above by 17.6 MB |

The totals are the same in 3840×2160 and 2160×3840. Measured with apitrace traces on llvmpipe of a view that had
shown Mars, the Sun and the night sky's Moon before it entered the ISS views, in both orientations, with live maps from a loopback
server: the sum of every texture, renderbuffer and mesh above, with this section's figures for the glyphs and for the dummy
texture that the traced path had freed, is exactly the largest total, with the packed map and with one that cannot be packed.
The frame of a swap uploads the new map, and the next frame deletes the old. The swap of two 8192×4096 maps is one of the peaks that
[decisions.md](decisions.md#8kultra-detail) names as the ones that may lie above the budget. A change from one ISS view to the other
holds both layers for one frame, 148710792 bytes (148.7 MB) with everything held. For the layer of ISS Chase AMD's radeonsi allocates 12.50 MiB (depth and stencil), 10.38 (the samples' colour) and 2.56
(the resolved picture). What other drivers allocate is to be measured with [hardware-checklist.md section 30](hardware-checklist.md#30-iss-gpu-memory-of-the-views).

Entering from Close-up or Horizon uploads no cloud map: the view keeps the one it shows. With a detail window, which would take the
model's total to 176.7 MB, the two are never held together ([The space station's model](#the-space-stations-model)). Measured in both
orientations: the frame after the update that enters deletes the eight tiles, and the model's layer, mesh and table and the fine relief
picture are created after that, at the earliest in the same frame. For one frame ISS Chase then holds both relief pictures with the
model, at most 142914504 bytes (142.9 MB). Leaving frees the layer and the mesh with the next frame, before it uploads new tiles.

**The texture atlas.** Qt Quick puts the picture of an `Image` into a texture atlas of the window when
both of the picture's sides are below half the atlas's longer side, whether or not the `Image` has
mipmaps (qtdeclarative `src/quick/util/qquickpixmapcache.cpp` `QQuickDefaultTextureFactory::createTexture`,
`src/quick/scenegraph/util/qsgrhiatlastexture.cpp` `Manager`); a `ShaderEffect` then takes its own copy
of the picture. The atlas is one RGBA8 texture whose sides are the window's rounded up to powers of
two, at least 512: 4096×4096, 67108864 bytes (67.1 MB), for a 3840×2160 or 2160×3840 window. The first
such picture allocates it, and it is kept until the window is destroyed. The wallpaper's pictures
therefore have a side of at least 2048 pixels, half of a 4K window's atlas, or are compressed:

| Picture | Size | How it gets its long side |
|---|---|---|
| Star table, constellation line table | 4096×7, 4096×1 | records laid out in rows of 4096 texels, zero texels after the last record of a row |
| Aurora grid | 4096×19 | the grid's rows in ten blocks side by side ([Auroras](#auroras)) |
| Mesh of the station's model | 2048×64 | 170 triangles a row, zero texels after them |
| Moon map | 2048×256 | the map's halves side by side ([The Moon and the planets](#the-moon-and-the-planets)) |
| SDO picture | 1024×2048 | empty rows below the picture ([sun-image.md](sun-image.md#the-texture)); a progressive JPEG or one with restart markers stays 1024×1024 and would enter the atlas |
| The Earth's day and night maps, its relief and water maps, the detail tiles, the Milky Way map | 8192×6144, 4096×3072 and 1536×1152, 3608×3608 and 2256×2256, 4096×2048 | compressed textures, which Qt keeps out of the atlas |
| Packed live cloud maps | 4096×528, 8192×1040, and 4096×520 at half size | their own size |
| All other maps | 2048 to 4096 wide | their own size |

Measured with apitrace traces on llvmpipe ([development.md](development.md#texture-census)), at 3840×2160,
2160×3840 and 1920×1080, in every body, the Earth & Moon view, the cloud modes, with the night sky by
day and by night, the Moon, the constellations, the auroras, the Sun's picture and the info line: no
view creates a texture of the atlas's size or copies a picture out of an atlas. Plasma's own items share
the wallpaper's window and can allocate the atlas without it: on the desktop a desktop icon or a
widget's background, on the lock screen the user's picture and the buttons of the login form.

Computed from the same sources, not measured: on a window more than 4096 pixels wide or high the atlas
has a side of 8192 (8192×4096 for 5120×2880, 134.2 MB; 8192×8192 for 7680×4320, 268.4 MB) and takes every
picture whose sides are both below 4096. There the bundled cloud map, the 2048×1024 body
maps, Saturn's ring strip, the Moon map and the SDO picture enter it, so the Earth allocates it with the bundled clouds and once
the Moon map is loaded; the compressed maps of the Earth, the star table, the line table, the aurora grid, the packed cloud maps and the 4096×2048 maps
stay out of it.

In the process's main memory, Qt Quick's pixmap cache keeps the decoded image of each map an `Image`
shows at four bytes per pixel, also that of a one-component JPEG, once per process for all views that show
the same version: 2048 × 1024 × 4 = 8388608 bytes (8 MiB) for the bundled cloud map,
4096 × 528 × 4 = 8650752 bytes (8.3 MiB) for the packed 4096×2048 live map, 8192 × 1040 × 4 = 34078720 bytes (32.5 MiB) for the packed
8192×4096 one and 4096 × 520 × 4 = 8519680 bytes (8.1 MiB) for the same at half its size. While a near and a far view share the larger
file, both decoded pictures are held and one text. Beside them the cloud hub holds each live map's picture as text ([clouds.md](clouds.md#the-picture-held)), two bytes a character:
1696411 characters (3.2 MiB) and 5660291 characters (10.8 MiB) for the saved maps. For a KTX file it keeps the file's bytes
as qtbase's KTX reader read them (`QKtxHandler::read`, `src/gui/util/qktxhandler.cpp`, held by
qtdeclarative's `QSGCompressedTextureFactory`): 25165892 bytes (24.0 MiB) each for the day and the night map and 4194372 bytes
(4.0 MiB) for the Milky Way map, once per process. For the Moon map it keeps the decoded colour JPEG as a 32-bit image: 2048 × 256 × 4 = 2097152
bytes (2.0 MiB) once per process. The relief and water maps load without that cache, which would keep a released picture and its
texture for up to 30 s: each view that shows the Earth keeps the bytes of its own, 12582980 bytes (12.0 MiB) for the fine one, also
when two screens show the Earth in one process. The tiles of a [detail window](#the-detail-window) load in the same way: each
view that shows one keeps the bytes of its own eight files, 46394016 bytes (44.2 MiB), and the 1769540 bytes (1.7 MiB) of the small relief
picture in place of the fine one's, together 35580576 bytes (33.9 MiB) more than without a window, and frees them with the tiles.

**A new live map, from its file to the screen,** measured on the 16-CPU development host with llvmpipe at load averages between 4 and 20, with one saved
map of each size and a loopback server:

| Step | `4096x2048` | `8192x4096` |
|---|---|---|
| Packing, in the worker, a thread of the lowest priority | 0.16 to 0.17 s | 0.54 to 0.59 s, up to 1.2 s beside other load |
| Writing the text, in the worker | 0.07 s | 0.21 to 0.25 s |
| Decoding, on Qt's reader thread | 23 to 31 ms | 91 to 101 ms |
| Decoding at half its size | – | 73 to 101 ms |
| Longest pause of the GUI thread, for the two steps in neighbouring turns of the event loop | 17 to 23 ms | 32 to 45 ms |
| The same in an orbit with 20 updates a second, one pause after a frame for each step | below 25 ms | 28 to 63 ms |
| Wait of the GUI thread for the frame that uploads the map, in the same orbit | below 25 ms | 81 to 98 ms |
| Scheduler updates and frames | 1 and 1 | 1 and 1 |

The process grew by at most 85 MiB (`4096x2048`) and 177 MiB (`8192x4096`) of resident memory while a view loaded its first live map,
and by 145 MiB with the `8192x4096` map shown. A second view that shows the same file at half its size adds 32 MiB. That includes the textures, which llvmpipe keeps in main memory. The buffers of the file and of the
packer go with the worker once the picture has been taken.

`tools/build-earth-maps.sh` produces `day.ktx` and `night-linear.ktx` from NASA's two files, pinned by URL and SHA-256,
with the encoder `tools/bc1.mjs`; every run gives the same bytes ([development.md](development.md#textures)):

```sh
nix develop --command tools/build-earth-maps.sh
```

`tools/build-textures.sh` produces `relief-water.ktx`, `relief-water-coarse.ktx` and `clouds.jpg` from Earth Now's files at commit
`3688d667ab5c31df7db08966ccb49c839b381006` and the exact water map `tools/water/water-2004.png`; it needs network access and runs
in the dev shell:

```sh
nix develop --command tools/build-textures.sh
```

It fetches the two source files with git (a blob-filtered fetch of the pinned commit) into the
git-ignored `.scratch/textures/`, checks each against its pinned SHA-256, and writes the shipped
files without metadata or timestamps, so every run produces byte-identical outputs. Sources,
licences and credits are listed per file in [`CREDITS.md`](../CREDITS.md).

`tools/build-planets.sh` produces `moon-sky.jpg` and the nine files of `planets/` from Solar System
Scope's textures, pinned by URL and SHA-256 in the script's source table, in the same way: it
downloads each source once into the git-ignored `.scratch/planets/`, checks its SHA-256 and pixel size
on every run, checks the outputs' pixel sizes, and writes the outputs without metadata, byte-identical
on every run ([development.md](development.md#textures)):

```sh
nix develop --command tools/build-planets.sh
```

## Render tests

`tests/render/tst_earthview.qml` renders every case in a 16:9 landscape frame (320×180) and a 9:16
portrait frame (180×320); see [development.md](development.md#headless-rendering) for the harness.
A case pins its instant through the scheduler's clock: `motion: "fixed"` (the camera stays above the
place), `timeScale: 0` (the clock stands still) and `clockStart` (the instant, ms since the Unix
epoch). Every view has the cloud mode `off` unless the case selects `bundled`; no render case uses
live clouds. Every view has the night sky off (`nightSky: false`) except the `night-sky-*`,
`milky-way-*` and `sky-labels-*` cases, so all other cases show the globe alone; the constellations
(`skyLabels`) are on only in the `sky-labels-*` cases.

Reference cases (real textures), saved as `<case>-<orientation>.png` and compared with
`tests/render/reference/`:

| Case | View, instant (UTC), place | Shows |
|---|---|---|
| `whole-earth-day` | Whole Earth, 2024-06-20 12:00, over the sub-solar point | the full day side |
| `whole-earth-terminator` | Whole Earth, 2024-03-20 12:00, lat 28, 55° west of the sub-solar longitude | terminator and twilight |
| `whole-earth-night` | Whole Earth, 2024-06-20 12:00, over the antisolar point | the night side |
| `close-up-meridian` | Close-up, 2024-12-21 00:00, lat −10, lon 178 | the ±180° meridian through the day side |
| `close-up-north-pole` | Close-up, 2024-06-20 12:00, lat 68, lon 178 | the sunlit north pole with the meridian running up to it |
| `horizon` | Horizon, 2024-06-20 10:00, lat 45, lon 10 | the grazing Horizon view |
| `side-view`, `side-view-mirrored` | Side View and its mirror, 2024-03-20 12:00, lat 28, lon −20 | the shifted globe |
| `far-out` | Far Out, 2024-03-20 12:00, lat 28, lon 10 | the small globe |
| `close-up-night-lights` | Close-up, 2024-03-20 22:00, lat 8, lon 29, looking north at Cairo (30, 31) | city lights on the night side |
| `whole-earth-ocean-glint` | Whole Earth, 2024-03-20 22:00, over the sub-solar point (open Pacific) | the ocean glint |
| `horizon-inside-shell` | Horizon with zoom 12 and pitch 75, 2024-06-20 10:00, lat 45, lon 10 | the camera inside the atmosphere shell: horizon glow and the black sky above |
| `clouds-whole-earth-day` | as `whole-earth-day`, bundled clouds | white clouds on the day side |
| `clouds-whole-earth-terminator` | as `whole-earth-terminator`, bundled clouds | clouds lit warm at the terminator |
| `clouds-whole-earth-night` | as `whole-earth-night`, bundled clouds | dark clouds and dimmed lights on the night side |
| `clouds-close-up-shadows` | Close-up with zoom 4, 2024-03-20 12:00, lat 2, lon 12, bundled clouds | scattered clouds over central Africa with their shadows |
| `night-sky-whole-earth-day` | as `whole-earth-day`, night sky on | day exposure: the stars faint, the brighter ones clearly visible |
| `night-sky-whole-earth-night` | as `whole-earth-night`, night sky on | night exposure: every star, and the Milky Way |
| `night-sky-horizon-night` | Horizon, 2024-12-21 00:00, lat 45, lon 10, night sky on | the stars and the Milky Way above the night-side horizon |
| `milky-way-whole-earth` | Whole Earth, 2024-12-21 00:00, lat 45, lon 0, night sky on | deep night: the galactic band around the globe |
| `milky-way-horizon` | Horizon, 2024-03-20 00:00, lat 20, lon 0, night sky on | deep night: the galactic band across the sky |
| `sky-labels-whole-earth-night` | as `night-sky-whole-earth-night`, constellations on | figure lines, names and deep-sky objects around the night side |
| `sky-labels-horizon-night` | as `night-sky-horizon-night`, constellations on | Lyra, Hercules, Cygnus and their clusters and nebulae above the horizon |
| `eclipse-whole-earth` | Whole Earth, 2024-04-08 18:17:18.3 (NASA's greatest eclipse), over its point (25°17.2′ N, 104°08.3′ W) | the Moon's umbra and penumbra on the surface |
| `eclipse-close-up` | Close-up, same instant, standing 22° south and 2° west of the greatest-eclipse point | the shadow seen obliquely |
| `eclipse-clouds-whole-earth` | as `eclipse-whole-earth`, bundled clouds | the shadow on the cloud shell |

The cases without clouds render exactly as with the cloud layer absent. Each `night-sky-*` and
`milky-way-*` case waits until the night sky is drawn and its Milky Way map has settled (not loading
and, once loaded, shown by an update) and asserts at least 3 lit pixels outside the globe's item. In
`night-sky-whole-earth-day` the Milky Way map is not requested (empty source, `Image.Null`) and not
drawn. Each `milky-way-*` case is rendered again with the all-black fixture map: of the pixels outside
the globe's item at least 18 % are brighter with the shipped map and the brightest by at least 11
levels (half the smallest measured values, 36.4 % and 22). Each `sky-labels-*` case also waits until
the constellations are ready (shown, line table loaded) and asserts that at least one name or object
is shown. Each `eclipse-*` case asserts that the eclipse is in progress (`eclipseOn` 1). The cases
with the night sky on also wait until the Moon map has settled; at their instants the Moon is in frame
in `night-sky-whole-earth-day` (landscape) and Jupiter in `night-sky-whole-earth-night` and
`sky-labels-whole-earth-night` (landscape).

The Close-up cases stand 2° west of the ±180° meridian so that the meridian crosses the 2×2 pixel
quads in which GPUs take derivatives; along a quad boundary a derivative-based seam would not show.
At lat 68 the Close-up look-at direction meets the ground at the north pole. A Close-up looks north
and its frame centre meets the ground about 22° north of the camera place, so the Close-up cases that
show a given place stand 22° south and 2° west of it.

Geometry and day/night assertions replace the textures with fixtures (a fixture day map, the black
night map and the flat relief and water map without water), so neither lights nor glint appear in
them. Assertions on rendered pixels, in both orientations:

- **Terminator:** with a uniform grey day map, at the solstices 2024-06-20 20:51 and 2024-12-21 09:21,
  places within 70° of the module's sub-solar point (including one pole) are lit and places at least
  110° from it (including the other pole) are dark, checked in Whole Earth views where each place
  lies at least 6 pixels inside the limb and within 65° of the view direction; the poles' classes
  swap between the two instants.
- **Texture orientation:** a four-colour quadrant map shows north-west, north-east, south-west and
  south-east in the right places.
- **Whole globe in frame:** in Whole Earth and Far Out the frame's outermost pixel ring is black,
  the bounding box of the non-black pixels (the globe and its glow ring) keeps at least one pixel of
  margin, and its size lies between the Earth's projected diameter `zoom · min(W, H)` (less 2
  pixels) and the shell's projected extent (the effect rect without its `LIMB_MARGIN_PX` padding,
  plus 2 pixels).
- **Side View framing:** the place under the camera lands at `(W/2 + shiftX · max(W, H)/2, H/2)`; the
  globe touches the frame edge on its side and the opposite quarter of the frame is black.
- **Seam and pole:** the luminance contrast across the ±180° meridian is at most twice that across
  the ±170° and ±175° meridians (or 4/255); the pole pixel stays within 12/255 of its 3-pixel ring;
  and with a map whose band north of 78.75° is red over blue, as an ordinary picture and as a packed pyramid, the
  pixels at the pole are red.
- **Silhouette and item rect:** on the dark limb, where the haze and the glow are exactly zero (camera
  over the antisolar point, every checked limb point at `sunN` below −0.2), in Side View and
  Close-up with a uniform grey night map that lights the whole night side, the image is lit 2 pixels
  inside the projected limb and black 2 pixels outside; at least 75 % of the limb crossings show an
  intermediate (antialiased) pixel; the effect item's geometry equals `globeScreenRect()` in every
  reference case, and it is the whole item in the case with the camera inside the shell.
- **City lights:** at night, the 3×3 block at Cairo with the real night map is brighter by at least
  30 in its maximum channel than with the black night map, and warm (red above blue); at local noon
  the two differ by at most 2 per channel there; at a night point in the Sahara (lat 23, lon 12),
  where the night map holds only faint terrain, they differ by at most 2.
  Sparse lights at small sizes (`test_sparseLights`, on ordinary pictures): where one night-map texel spans under 0.35 px
  along both axes (Far Out and Whole Earth over the antisolar point, Horizon from 50° N towards its
  horizon, and Far Out under full bundled cloud cover, at 2024-03-20 00:00), a map with one #FCFCFC
  texel in every 2×2 block (`night-sparse.png`) gives the same pixel within 3 per channel as its
  uniform linear average #3F3F3F (`night-quarter.png`), and both are brighter by at least 30 in the
  maximum channel than the black night map: the minified pattern shines as its average light.
- **Sun glint:** in Whole Earth over the sub-solar point, 1.5° from it, the shipped relief and water
  map is brighter by at least 40 in the maximum channel than the same map without water
  (`no-ocean.ktx`) over the Pacific (2024-03-20 22:00), and differs by at most 2 per channel
  over the Sahara (2024-06-20 12:00).
- **No glint on ice, dry lake beds, marsh and islands** (`test_noGlintOnLand`): at each place of land below, the pixel equals that of
  `no-ocean.ktx` within 2 per channel, while at the water beside it in the same view the shipped map is brighter by at least 40
  (76 at the least, in the Weddell Sea), so the glint reaches the region. A map that is all water would be no control there, because
  ice, salt and sand stay dark under it. The pixel of the water equals that of the shipped map with water everywhere
  (`all-ocean.ktx`) within 2, except in the Weddell Sea, which has no row of its own. Whole Earth is at zoom 4 without tilt:

  | View | Time (UTC) | Land | Water |
  |---|---|---|---|
  | Horizon from 88° S 178° W | 2024-12-22 00:00 | 80° S 178° W, the Ross Ice Shelf | 76° S 178° W |
  | Horizon from 88° S 60° W | 2024-12-21 16:00 | 79° S 60° W, the Ronne Ice Shelf | 75° S 55° W, the Weddell Sea |
  | Whole Earth over 20° N 157° W | 2024-07-10 22:30 | 19.6° N 155.5° W, Hawaii | 18° N 158° W |
  | Whole Earth over 47.9° N 64.8° E | 2024-06-21 09:00 | 44.9° N 60.8° E, the Aral Sea's dry bed | 44.9° N 59.7° E, its eastern basin |
  | Whole Earth over 10.8° N 13.6° E | 2024-06-21 11:00 | 13.8° N 13.6° E, Lake Chad's northern pool; 13.4° N 14.6° E, the marsh beside its southern pool | 13.08° N 14.55° E, the open southern pool |
  | Whole Earth over 24.1° N 66.8° E | 2024-07-10 07:00 | 24.1° N 70.8° E, the Rann of Kutch | 22.9° N 68.2° E |
  | Horizon from 73.4° N 46.2° W | 2024-06-21 03:00 | 82.5° N 47.65° W, ice off North Greenland | 83.4° N 48° W |
  | Horizon from 80.9° N 123.7° E, heading 180° | 2024-05-10 03:00 | 72.33° N 126.74° E, ice on the Lena delta | 72.9° N 130.8° E, river water |
  | Whole Earth over 22.07° S 169.89° W | 2024-09-22 23:00 | 19.07° S 169.89° W, Niue | 19.6° S 169.3° W |

  Niue is only a few texels of the water map wide, so its pixel, which holds sea too, may keep up to 0.7 of the difference between
  the maps without water and with water everywhere.
- **Atmosphere glow:** in Whole Earth with zoom 0.9 over the equator 90° west of the sub-solar
  point (the lit limb at `sunN` above 0.5, the dark limb below −0.5), one pixel outside the lit limb
  is non-black and blue-dominant, two pixels outside the dark limb and two pixels outside the
  projected shell are black.
- **Camera inside the shell:** in `horizon-inside-shell` the camera distance is below 1.03, the
  pixel 2 pixels above the projected horizon is non-black and blue-dominant, and a pixel whose ray
  points 3° above the local horizontal is black.
- **Texture gating:** right after the view is created, while a texture is still loading, the effect
  is invisible and the view is not `ready`; both change with the update that follows the last of the three textures.

`tests/render/tst_pyramid.qml` holds the [packed pyramid](#textures) to its rules. It turns a drawn pixel into the
light the map has there with two more grabs of the same camera, on an all-black and an all-white day map, because the
shading is affine in the map's light raised to 1.12:

- **Loading:** the shipped `day.ktx` and `night-linear.ktx` reach `Image.Ready` at 8192×6144 pixels, and a view with
  its default maps becomes ready.
- **Level selection:** with a pyramid of a 1024×512 map whose levels have one colour each (`levels.ktx`), the pixel at
  the ground below the camera shows, within 3 per channel, the mix of the two levels that the texels per pixel select
  there, in Far Out (level 2.48), Whole Earth (1.31) and Whole Earth with zoom 4 (below 0, level 0 alone). The test
  takes the texels per pixel from `camera.mjs` `projectToScreen()`, not from the shader.
- **Borders of the levels:** the same comparison, within 4 per channel, at places along the ±180° meridian and around
  the south pole: 675 places at levels 1.0 to 3.0, and close views over both with level 0 alone. The largest measured
  difference is 0.9.
- **±180° meridian:** with a map that rises steeply and evenly across it (`seam.ktx`), magnified to 21 pixels a texel,
  the largest step between neighbouring pixels at the meridian is no larger than elsewhere on the slope (1 brightness
  level; a shader that clamps at the map's edge gives 13).
- **Change of a map:** a live view whose day or night map changes between a pyramid and an ordinary picture shows
  exactly the picture of a view created with those maps.
- **A river smaller than a pixel:** a river one texel wide, oblique to the pixels, under the Sun at 1, 2 and 4 texels a pixel. Its
  map is made with the shipped map's own tools (`tools/water-map.mjs`). The glint, summed over 28° of longitude with the ground of
  each pixel, is 1.14, 1.02 and 1.10 of the river's area (at most 15 % off), and no pixel glints by more than 0.2 above the share
  that the river can fill. A shader that reads level 0 alone gives pixels of 0.82 and 0.89 at 2 and 4 texels a pixel; smaller levels
  that average the raw values keep 0.74 and 0.03 of the area.
- **An island smaller than a pixel:** an island of 2×2 texels of the day map in blue sea, in the middle of a pixel of 3×3 and of 4×4 of
  them. The pixel glints by 0.61 for 0.56 and 0.75 of sea in it (at most 0.2 off); without the factor `enlarged` it glints in full.
- **Green ground without red:** forest with one column of dark green texels without any red, over 0.33 of water, enlarged to 10 pixels a texel. No
  pixel glints by more than 0.1 above the 0.07 that the map gives (0.08 measured); with the green left out of the hue the column glints in full.
- **A snowy shore:** a wavy shore with snow on one side and brown or blue water on the other, whose border texels are the average of both in linear
  light, at ¼, 1, 2 and 4 texels of the day map a pixel. Within 3 texels of the shore each pixel is compared with the same pixel of a view of the water
  alone, glinting in full, and of one of the snow alone: none has less than 0.75 of the light of the darker one (0.80 to 0.93 measured) or more than 1.1 of the brighter
  one (1.08). Without `shore` the darkest have 0.52 to 0.59 in every view; with `shore` multiplied by `enlarged` the views of 2 and 4 texels a
  pixel fail.
- **Snowy shores of the shipped maps,** at 960×540 and 540×960 with 0.54 to 0.64 texels of the 8K map a pixel and the Sun's reflection on the water:
  the light along a cut through the shore, as a share of its darker end.

  | Cut | From | To | Least | Measured | Without `shore` |
  |---|---|---|---|---|---|
  | Gulf of Ob | 70.03° N 73.3° E | 70.03° N 73.95° E | 0.68 | 0.73 | 0.42 |
  | Filchner-Ronne Ice Shelf | 77° S 47° W | 78.2° S 47° W | 0.78 | 0.83 | 0.43 |
  | Delta of the Lena | 73.4° N 122.59° E | 73.4° N 123.81° E | 0.72 | 0.77 | 0.43 |
  | Svalbard | 79.7° N 25.4° E | 79.7° N 28.18° E | 0.76 | 0.81 | 0.49 |
  | North Greenland | 81.8° N 35.63° W | 81.8° N 33.17° W | 0.95 | 1.00 | 0.48 |
- **No aliasing of city lights:** at 3840×2160 and 2160×3840, over 36.3° N 12.7° E on 2026-12-21 23:00, the
  root-mean-square difference between the shipped night map and its level 0 as an ordinary picture with Qt's mip chain
  is 1.49 of 255 in Far Out and 1.61 in Whole Earth, at most 4 allowed; a shader that samples level 0 alone gives 10.8
  and 7.0.
- **Reference cases** at 960×540 and 540×960, where the 8192-texel maps show: `maps-close-up-day` (Close-up,
  2026-06-21 11:00, lat 25, lon 13), `maps-horizon-day` (Horizon, same instant, lat 36, lon 13), `maps-side-view-day`
  (Side View, same instant, lat 42, lon 13) and `maps-close-up-night` (Close-up, 2026-12-21 23:00, lat 25, lon 9).

`tests/render/tst_detailtiles.qml` holds [the detail window](#the-detail-window) to its rules, at 320×180 and 180×320 with
`pixelWidth` and `pixelHeight` of a 4K screen and on generated tiles of 264×264 texels
([development.md](development.md#headless-rendering)). It computes the place and the texels per pixel of every pixel from
`camera.mjs` and turns light into pixels as `tst_pyramid.qml` does:

- **Placement**, by day and at night, in Horizon over Europe, on both sides of ±180° and at both poles and from above at a
  window's side: the window is the expected one, every pixel at full weight shows its own tile's colour (at most 3 of 255 off;
  1.0 measured) and every pixel outside the window is exactly the base picture's.
- **Scale and gutters:** tiles and a base map of one pattern differ by no more than BC1 does (at most 8 of 255 by day and 14 at
  night, root-mean-square 2.5 and 4), over four tiles' corner, at ±180°, beside the south pole and in Horizon; a gutter taken
  one texel too small fails.
- **Edges:** with one grey for tiles and base map no pixel changes by more than 2 of 255.
- **Weights:** the share of the tile along each open edge, none towards a pole, and by the texels per pixel, each pixel within
  4 of 255 of the formula.
- **Relief:** with a steep normal map 15 % of the relief is left under the tiles.
- **Water:** under the Sun, tiles of one colour over a map with the same water give the pixel of a base map of that colour with that
  map, within 2 of 255,
  and the share of the full glint that the rule gives, within 0.05 (none: within 2 of 255 of the colour without a glint):

  | Colour | All water | One half | A little (0.19) | None |
  |---|---|---|---|---|
  | clear blue water | full | | full | none |
  | deep ocean, shallow sea, a dark green lake | full | | | |
  | almost black | full | full | | none |
  | forest, brown river water | full | 0.5 | none | none |
  | dark rock | | 0.5 | | |
  | bright land, bluish snow in shade | full | | | none |
  | reddish desert, salt | | | | none |
  | pale sand | none | none | | none |
  | blue ice | 0.24 | | | none |
  | ice | none | 0.26 | | none |
  | snow in the Sun | none | | | |

  Each part of the rule is needed by some row: without the factor `min(1, 8 m)` blue tiles glint where there is no water; without
  `sea` they do not glint beside a little of it; without `dark` ice, blue ice and snow glint in full. Without `shore` ice over one half has
  no glint; without the water's share in it ice, blue ice and shaded snow glint where there is no water; without its limit on the hue sand glints over one
  half, and without both sand glints on dry land; without the factor `1 − smoothstep(0.75, 1, m)` ice glints where all is water, and without
  its limit on the brightness dark rock glints by more than the map says.
- **Coast:** where the tiles' and the map's coast coincide, the blue sea glints in full up to one texel of the tiles from it, and the
  forest not at all beyond the map's ramp, 3 texels inland (at most 3 of 255 off; 1 measured). Over forest on both sides the
  same ramp takes 19 of 255 from the glint beside the coast, and without `sea` the blue side loses as much. With the water of the tiles
  left out of the mask the sea is off by 195.
- **Snowy coast:** the same with blue sea to the west and snow to the east. Within 3 texels of the coast no pixel has less than 0.75 of the
  light of the darker of the two sides, the sea glinting in full and the snow (0.91 measured), or more than 1.1 of that of the brighter one (1.00). Without `shore` the darkest have 0.54.
- **Glint at the window's edge:** across the east and west edges, also near ±180°, with the same water in tiles and map, no pixel is
  off by more than 2 % of full scale, 5 of 255: over deep ocean (1 measured, in the whole picture), and over brown (2) and blue ground
  (5) with a coast and a river that run obliquely through the edge, in the pixels of at most one texel of the night tiles. With the
  water map's share left out of the blend the three are off by 139, 113 and 139.
- **Different water in tiles and map** at the same edges, on brown ground, which glints by the water alone: tiles that are all water over a
  map without any, and dry tiles over a map that is all water. Outside the window the picture is the map's to the bit, at full
  weight the tiles' (at most 2 of 255 off, 1 measured), and in the blend each pixel has the share of the glint that the rule gives for the
  night tiles' weight there (at most 4 off, 1.2 measured). With the map's water alone the pixels at full weight are off by 143, with the
  tiles' water taken in full wherever they have a weight those of the blend by 114.
- **Dusk:** in Horizon towards a low Sun, with lights and a glint in the same pixels, tiles with both look like base maps with both
  (at most 14 of 255 off, 10 measured; root-mean-square 4, 1.5 measured). With the lights left out of the night tile's read they are off
  by 136, with the water left out by 40.
- **The small relief picture** alone, at 1, 2 and 4 of its texels a pixel, against its own levels as ordinary pictures: at most 10 of
  255 off (7 measured), and 51 to 95 with the fine picture's size. In a frame of 32×18 pixels, where a pixel takes 100 texels, it shows
  its last level (at most 8 off, 4 measured; 26 with a level that the file does not have).
- **Folders:** a missing one, one without a file, one with a damaged and one with a smaller tile end with the fine relief picture and the
  picture without tiles, with no warning for the first and one of ours for each other.
- **Elsewhere** no file is requested and the picture is the one without tiles: zoom 1.5, Mars, the Sun, Earth & Moon and both ISS
  views.
- **Reference cases** at 960×540 and 540×960 over the shipped maps: `detail-horizon` (one colour a tile, Horizon, 2026-06-21
  11:00, lat 58, lon 24) and `detail-dateline` (the pattern, Close-up, 2026-03-20 06:00, lat 25, lon 179).

`tests/render/tst_clouds.qml` holds the sampling of cloud maps to its rules ([Filtering](#filtering)) at 960×540 and 540×960,
on generated maps of 1024×512 texels in the live server's form, whole and packed by `cloudpack.mjs`. Over a black
surface the pictures with no and with full cover turn a drawn pixel into the map's value there; the expected values are
computed in the test from `camera.mjs`, the map's texels and the filters' weights:

- **Packed equals whole**, for a map of waves and one of hard-edged squares: no pixel differs in any of the three bands, at
  both band borders, around 67.5° north and south and across ±180°, nor in any view on the rows with data where the clouds are
  seen at less than 70° from above and at a level of detail up to 3. In the fade pixels differ, because the shader fades a
  sample where the map fades each texel. At the limb a few differ on the rows with data too, because above level 3 the texels
  of a packed map average other rows than those of the whole one. The difference is up to 4 of 255 at the poles, 7 in Whole
  Earth, on the rows with data, 8 in Far Out and 3 in Close-up and Horizon. The same holds with the shadow, the city lights
  and the glint drawn (8 in Whole Earth, none in a close view).
- **Packed equals whole at half size:** the same patterns in maps of 2048×1024, both decoded at half their size, in the same places and
  views: no pixel differs in any place that shows the rows with data, and in the views up to a level of detail of 2, because the
  bands share 12 rows instead of 24. The limits are those above, but 16 in Whole Earth and 25 in Far Out, where this map is seen at coarser
  levels and the hard edges of the squares differ next to a band border.
- **Fade:** a packed map without clouds shows the formula's grey at 72°, 80°, 82° and 88° in both hemispheres, within 2 of 255
  (0.2 measured).
- **Uniform map:** 64×32 texels of one grey, enlarged everywhere, and 4096×2048 of the same, enlarged nowhere, give the same
  pixels.
- **No texel shows:** over hard edges at 8 and more pixels per texel, at the equator, at a band border and across ±180°, and
  around 67.5°, every checked pixel is within 3 of 255 of the B-spline (2.2 measured), whole and packed.
- **Range of the filter:** in Whole Earth, where this map has 1 to 2 pixels per texel in the middle and more than a texel per
  pixel towards the limb, every checked pixel is within 3 of 255 of the mixed filter and of the bilinear one (2.5 measured).
- **Shadow and cover** follow the bilinear filter under an enlarged map: within 20 of 255 for the shadow and 6 for the cover (18.0
  and 4.7 measured; a step of one in a pixel is a larger one in the light under the clouds), where the two filters are up to
  more than 30 apart.
- **Change of the map:** a view whose map changes between whole and packed ones shows exactly the picture of a new view.
- **No map:** every uniform is finite in the cloud mode `off`.
- **Qt's engine** packs both maps to the same bytes as Node.

Cloud assertions of `tst_earthview.qml` use the bundled mode with fixture cloud maps (`clouds-none.png`, `clouds-full.png`,
`clouds-patch.png`), the grey day map and the flat relief and water map; expected values are derived
in the test from upstream's constants:

- **Cloud material:** under full cover, a lit point (`sunN` 0.85) matches the composite of the
  surface (its day term darkened by the shadow, 1 − 0.35) and white cloud at alpha 0.95 within 3 per
  channel and is near-white; a night point matches the dark cloud colour at alpha 0.25 over the
  unchanged surface within 3 and stays dark; a point at the terminator is warm (red above green above
  blue). A cloud map without cover leaves each pixel exactly as without clouds.
- **Cloud shadow:** with a white patch on a black cloud map, in a Whole Earth view with zoom 4 over
  the equator, the strip on the side of the patch opposite the shadow offset (at least 4 pixels
  wide) is darker than without clouds by the linear factor 0.65 (within 0.04), and the strip on the
  other side is unchanged within 2.
- **Lights under clouds:** with the uniform grey night map at night and full cover, the pixel matches
  the surface with a quarter of the lights (1 − 0.75) under the dark cloud at alpha 0.25 within 3
  per channel.
- **Glint under clouds:** at the specular point under full cover, an all-ocean and an all-land
  specular mask give identical pixels; without clouds the ocean is brighter by at least 40.

`tests/render/tst_eclipse.qml` asserts the [solar eclipse](#solar-eclipse) at 4K: 3840×2160 and
2160×3840 frames at NASA's instant of greatest eclipse of 2024-04-08 (18:17:18.3 UT), `motion:
"fixed"`, a frozen clock, the cloud mode `off` and the night sky off, in Whole Earth over the
published greatest-eclipse point and in Close-up standing 22° south and 2° west of it. With the
uniform fixture maps (grey day map, black night map, flat normal map) each frame is grabbed with the
eclipse and again on the same view with the `solarEclipse` input off:

- **Umbra centre:** the umbra is the flat floor of the eclipse/no-eclipse brightness ratio in linear
  light (the pixels within 15 % of the lowest ratio, within 150 pixels of the published point). The
  ratio is taken of the light the eclipse term scales: the rim haze, which the shader adds after that
  term and which grows towards the horizon, is computed per pixel as `earth.frag` computes it and
  removed from both grabs (blue channel). The umbra's centroid lies within 0.9 pixels of the
  published point projected with `camera.mjs` in Whole Earth and within 3.5 pixels in Close-up (the
  measured 0.85 and 3.42 pixels, the same in both orientations, rounded up at 0.1 pixel). The bounds
  include the difference between NASA's predicted ΔT and the observed one (1.4 s of the shadow's
  motion) and the shadow module's own error against NASA's path
  ([development.md](development.md#shadow-module)), not only the renderer's placement.
- **Outside the penumbra nothing changes:** every fourth pixel in each direction whose shaded point
  lies more than 0.01 Earth radii outside the penumbral cone (the cone touching the Sun and the Moon
  externally) is identical in both grabs.

Each frame is grabbed once more with the shipped maps, without assertions. All grabs are saved in
`build/render/eclipse-4k/` (not compared with references) for viewing on the 4K screens. The window
is 3840×3840, so `tools/render-test.sh` gives its Xvfb display a 3840×3840 screen.

`tests/render/tst_aurora.qml` asserts the [auroras](#auroras) at 4K: 3840×2160 and 2160×3840 frames
at 2026-12-22 01:30 UTC with the shipped maps, `motion: "fixed"`, a frozen clock, the cloud mode
`off` unless a case selects `bundled`, and the night sky, the solar eclipse and the Sun's live image
off. The grids are local pictures (`auroraGridImage`) of upstream's `synthOvation`: an empty grid and
the strong `synthOvation(7)` (the oval at the geomagnetic colatitude 31.9°, 3.34° wide, peak 100 %);
every view's forecast URL is `127.0.0.1:9`, where nothing listens. One view per case and orientation
walks the states off (`auroras` false), empty grid, no grid (auroras on) and strong grid. The views:
whole-Earth night over 52° N 75° W, Horizon night at Madrid (40.42° N 3.70° W; from Prague the
portrait frame shows neither a lit limb pixel nor the seam meridians) and a day view over 20° S
155° E, with their places at the frame centre and the ovals off it.

- **Off identity:** in the three views and in the whole-Earth night view with the bundled clouds, the
  grabs with the empty grid and with no grid equal the grab with the auroras off in every pixel, and
  `auroraOn` is 0; the empty grid's cap bound is −2.
- **Strong grid:** `auroraOn` is 1 and the cap bound is the fixture's. Of every fourth pixel in each
  direction, a pixel differing from the off grab by more than 2 in a channel is changed; for each
  changed pixel the shell point of its centre's ray and of its four neighbours' rays (the pixel's
  footprint) is computed with `camera.mjs`. No changed pixel has its whole footprint on the day side
  (`sP ≥ 0.06`) or outside the cap, and every changed pixel's ray meets the shell. In the night views
  at least half the measured count of changed pixels lies in the projected oval (within its width of
  the oval's colatitude, `dark ≥ 0.5`): 3087 in whole-Earth night (6174 measured with clouds, 6196
  without) and 12818 in Horizon night (25636 measured in portrait, 37485 in landscape). In Horizon
  night every pixel near the limb is checked too: antialiased limb pixels (`0 < coverage < 1`) and
  glow-only pixels are lit (measured 1739 and 76237 in landscape, 750 and 26363 in portrait).
- **After the composite:** in whole-Earth night the increment of the strong grid over the off grab is
  the same with full bundled cloud cover (`clouds-full.png`) and without clouds, within 1 level per
  channel, wherever the strong pixel is below 250 in every channel and the green increment is at
  least 3 (7063 sampled pixels; the largest difference measured is 1).
- **Seams:** in Horizon night, the auroras' luminance increment is compared across magnetic
  longitude ±180° of the north oval (at geomagnetic colatitudes across the oval every 0.01°) against
  ±170° and ±175°, and across geographic longitude 0°/360° (latitudes 40° to 80° N every 0.01°)
  against ±5° and ±10°. Each pair of points straddles the line at the same colatitude or latitude, 2
  pixels to either side of it on screen, bilinear in the grab; the mean difference over pairs with an
  increment of at least 1 level is at most twice the largest control's, or 1 level. Measured: 0.31
  against 0.73 (magnetic) and 0.43 against 0.46 (geographic). The rule is checked against broken
  shaders: upstream's non-periodic noise gives 34.71 at the magnetic seam (limit 2.66), and a grid
  lookup clamped at column 359 gives 1.36 at 0° (limit 1.00); a floor of 4 levels, as in
  `tst_earthview.qml`, would pass the second.
- **Earth & Moon view:** with the strong grid the view changes pixels (at least half the measured 55
  in landscape and 15 in portrait), all inside the globe's item, on the night side and inside the cap,
  computed with the view's own camera; its `auroraOn`, `auroraCapCos` and `auroraTime` equal a
  whole-Earth view's with the same grid.
- **Other bodies:** with Mars and with the Sun shown and the strong grid set, the grab with the
  auroras on equals the one with them off, the globe's effect is hidden, `auroraOn` is 0 and no grid
  is held.

The reference case `aurora-whole-earth-night` (whole-Earth night with the strong grid at 320×180 and
180×320) is compared like the others. The 4K grabs of whole-Earth night and Horizon night with the
strong grid are saved in `build/render/aurora-4k/` (not compared) for viewing on the 4K screens.

`tests/render/tst_iss.qml` asserts the [space station's marker, label and path](#the-space-stations-marker-label-and-path)
in 1920×1080 and 1080×1920 frames on the uniform fixture maps, over 50.09° N 14.40° E, with a real element set
(epoch 2026-12-22 13:02 UTC) through `issElementsOverride`, a frozen clock and the night sky, the clouds,
the auroras and the solar eclipse off unless a case needs them. Each case switches inputs on one view and
compares its grabs:

- **Views:** the six Earth views and Earth & Moon, each at the first instant in two days with the station
  in front of the globe and at the first with it behind. In front, the light the marker adds has its centre
  within 1 pixel of the station's place projected with `camera.mjs` (measured at most 0.09). Behind,
  nothing changes within 40 × 30 pixels of the place, and marker and label are hidden. Horizon in
  landscape never has the station in front.
- **Path:** switching `issPath` on changes only pixels within 3 pixels of the projected visible curve, and
  none at points the globe hides that lie more than 12 pixels from a visible one; at least 97 % of the
  curve's visible points outside its faded ends are drawn (measured at least 99.6 %).
- **Across the camera's plane:** the same for Horizon and for a camera inside the station's shell (zoom
  12, pitch 75) at the instants at which the path passes them nearest, and for a level camera 25 km below
  the path, over which it runs into the picture.
- **Label:** in Close-up it stands 11 pixels right of a marker 50 to 70 pixels from the right edge and 11
  pixels left of one within 30 pixels of it; with the marker's centre 3 pixels above the frame or below it, it lies on
  that edge. It never leaves the frame, and no pixel outside the boxes of marker and label changes.
- **Size:** `IssLayer.sizeScale` 2 doubles marker, font, spacing, gap, line width and taken box, and the
  light the path adds.
- **Names:** at 2026-12-24 18:08:30 UTC the station lies on the name of Centaurus: the name is hidden, the
  other five shown names stay, and it returns with the station switched off.
- **Nothing:** with `iss` off, `issWanted` alone, unusable elements, elements more than 14 days before or
  after the instant, on Mars and with the Sun, there is no `IssLayer` and the grab equals the one with
  the station off; back on the Earth the picture is the one before. No `IssLayer` exists before the
  globe's maps are loaded, and no orbit is requested.

The reference cases, at 960×540 and 540×960 with the shipped maps, the bundled clouds and the night sky on:

| Case | View, instant (UTC) | Shows |
|---|---|---|
| `iss-whole-earth-day` | Whole Earth, 2026-12-23 09:46 | the station over the Sahara by day |
| `iss-whole-earth-night` | Whole Earth, 2026-12-23 04:57 | the station over Europe by night |
| `iss-close-up` | Close-up, 2026-12-22 16:31 | the station above the horizon's top |
| `iss-earth-moon` | Earth & Moon, 2026-12-30 02:02 | the small globe with the station and the half Moon |

`tests/render/tst_issviews.qml` asserts the two [ISS views](camera.md#the-iss-views) in 1920×1080 and 1080×1920
frames on the uniform maps, at 2026-12-23 05:08 UTC on the elements of `tst_iss.qml`:

- **The station:** the pixels that hiding the model changes lie inside the model's rectangle and around the
  station's place projected with `camera.mjs`; their mean is 9.1 pixels from it in ISS Chase and 11.4 in Above the ISS,
  where the bound is a tenth of the picture's width (45 and 28 pixels).
- **The path:** in ISS Chase `issPath` changes no pixel. In Above the ISS every pixel it changes lies within 3
  pixels of the projected path, and none where the model is opaque, although 1120 of these pixels lie on the path.
- **No marker, no label:** with the path off, `iss` changes no pixel in either view.

Its reference cases, at 960×540 and 540×960 with the shipped maps, the bundled clouds and the night sky on:

| Case | View, instant (UTC) | Shows |
|---|---|---|
| `iss-chase-day` | ISS Chase, 2026-12-23 05:08 | the station in the Sun over India, the horizon ahead |
| `iss-chase-shadow` | ISS Chase, 2026-12-23 06:12 | the station in the Earth's shadow at night, off the coast of Florida |
| `iss-above-day` | Above the ISS, 2026-12-23 05:08 | the station and its path over India |

`tests/render/tst_issmodel.qml` asserts [the space station's model](#the-space-stations-model) alone on black,
without an `EarthView`, so the test calls its `update()` itself. The orbit is the element set of `tst_iss.qml`:

- **Depth:** of two overlapping triangles, 10 m apart, the nearer one covers the farther one in both orders of the
  table; wound the other way it is not drawn and the farther one is seen.
- **Shape:** at 1920×1080 with every colour white, both views at 12 instants over the revolution from 2026-12-23
  05:20 UTC and at 12 on the fallback orbit on 2027-07-07, when the Sun stands farthest from its plane, and one pose
  in 1080×1920: the box around the drawn pixels lies within 2 pixels of that of the projected corners; the outermost
  row and column of the layer's rectangle stay black, so nothing is cut; and every triangle that faces the camera
  and is at least a pixel wide is drawn at its centre. Of all triangles at least 97.1 % are; the others are thinner
  than a pixel or seen from behind.
- **Light:** the mean brightness of the station is 93 and 85 (of 255) in the Sun and 37 and 38 in the Earth's shadow, in
  ISS Chase and Above the ISS.
- **Nothing:** the picture is black before the first `update()`, on a decayed orbit, without a view, without an
  orbit and with a missing table, which logs one warning.

Its reference cases, at 640×360 with the shipped table, are saved as `iss-model-<view>-<light>-landscape.png`:
`chase` and `above`, `lit` at 2026-12-23 05:20 UTC and `shadow` at 06:08. The comparison allows 1152 differing pixels
there and the station covers 2965 to 4584, so each case also asserts how many pixels are not black, within 5 %.

`tests/render/tst_starfield.qml` asserts the [star field](#night-sky) in a 960×540 landscape and a
540×960 portrait frame with the real textures, the cloud mode `off`, `motion: "fixed"` and a frozen
clock. The star catalogue comes from the shipped table, decoded by `tools/render-test.sh` into
`build/render/fixtures/stars.mjs`; a star's expected place is `sky.mjs` `skyDirection` projected
with `camera.mjs`. A star's light is summed in linear light over the 13×13 pixels around it;
isolated stars have no other catalogue star within 10 pixels and lie at least 20 pixels from the
frame's edges and from the globe's item. The thresholds:

- **Disc and darkening** (both orientations, the night view of `whole-earth-night`, night sky off
  against on): every pixel whose ray passes more than 3 pixels inside the Earth's limb is identical,
  no channel of any pixel is lower with the night sky on, and more than 20 pixels outside the disc
  gain light.
- **Glow:** with the camera over the equator 90° west of the sub-solar point (Whole Earth, zoom 0.9,
  `dark` 0), searched over a day in 4-minute steps, a star of V < 4 whose centre lies 1.5 to 4 pixels
  outside the limb where the Sun's cosine exceeds 0.3: the glow there is above 10 in the maximum
  channel, no channel gets lower and the channel sum rises by more than 20.
- **Setting star:** a star of V < 3.5 that crosses the dark limb within 6 hours, rendered at 33
  instants in 0.25-pixel steps from 4 pixels outside to 4 pixels behind the limb: with its centre on
  the limb 0.35 to 0.65 of its light remains, no step changes more than 0.15, and at most 0.03
  remains 4 pixels behind.
- **Inside the shell** (Horizon, zoom 12, pitch 75, lat 45, lon 10, 2024-12-21 00:00): no pixel
  whose ray meets the ground changes, and more than 10 pixels above the horizon gain light.
- **Sub-pixel rotation** (both orientations): 20 to 60 isolated unsaturated stars of V 4.8 to 6.3
  at 11 instants, each moving at most 0.15 pixels per step and at least 0.8 pixels in all: the
  relative variation of the summed light has a median of at most 0.02 and a 95th percentile of at
  most 0.04.
- **Star image:** faint stars have a median per-axis RMS radius of 0.757 ± 0.08 pixels at
  `sizeScale` 1 (`StarField.minSigmaPx` is 0.7) and 1.43 ± 0.12 with `NightSky.sizeScale` set to 2,
  where the median flux ratio is 3.6 to 4.4.
- **Directions:** at least 20 isolated stars of V 2 to 5: the centroid lies within 0.25 pixels (95th
  percentile) of the precessed direction, and the unprecessed direction (`sky.mjs`
  `siderealDirection`) lies at least 2.5 pixels away on average.
- **Exposure:** over the equator at midnight on 2024-03-20 (`dark` 1) and 182 sidereal days later
  (the same stars at the same place, `dark` 0): for at least 10 isolated unsaturated stars of V 5 to
  6 the median flux ratio is within 10 % of `(starExposure(night) / starExposure(day))^0.7`.
- **Colour:** in a day-side Whole Earth view that shows the star beside the globe, a star of V 1 to 4
  with B−V ≥ 1.5 has a linear red-to-blue ratio of at least 1.6, one with B−V ≤ −0.1 at most 0.85.
- **Off:** with the night sky off there is no `NightSky` item and no star table `Image`.

Every view of `tst_starfield.qml` shows the all-black Milky Way fixture map, so the stars are measured
alone.

`tests/render/tst_milkyway.qml` asserts the [Milky Way](#milky-way) in the same frames, with the
night sky on and the real globe textures. Each scenario renders the view twice, one view after the
other, with two maps written by `tools/render-test.sh` (`tests/render/milkyway-fixtures.mjs`): the
all-black `milkyway-black.ktx` and `milkyway-spot.ktx`, a white disc of 3° radius around RA 280°,
Dec +30° (J2000.0). The spot cases use Horizon over lat 45, lon 10, where the spot stands about
120 pixels above the horizon. The thresholds:

- **Disc and darkening** (both orientations, the views of `milky-way-whole-earth` and
  `milky-way-horizon`, the shipped map against the black one): every pixel whose ray passes at least
  2 pixels inside the Earth's limb is identical, no channel of any pixel is lower, and more than 1,000
  pixels outside the disc gain light.
- **Direction and turning** (both orientations, 2024-12-21 00:00 and 00:20, `deep` 1): the centroid of
  the spot's added light, weighted by the largest channel difference, lies within 1.5 pixels of
  `sky.mjs` `skyDirection` projected with `camera.mjs`.
- **Precession** (both orientations, 1800-12-21 00:00, `deep` 1): the precessed and unprecessed
  (`sky.mjs` `siderealDirection`) places are at least 5 pixels apart, and the centroid lies within
  1.5 pixels of the precessed one.
- **Strength:** near the spot's centre, at a pixel without starlight, a full texel adds
  `round(255 · encode(MILKY_WAY_SCALE · 0.085 · deep))` ± 1 in every channel, at 2024-12-21 00:00
  (`deep` 1) and 2024-02-08 19:25 (`deep` 0.501).
- **`deep` gate** (2024-03-03 18:20, `dark` 0.278, `deep` 0, the spot in the frame): the map is
  requested and loaded, the effect is not drawn and the grab equals the black map's.
- **Hidden by the Earth** (both orientations, Whole Earth over lat −21, lon 10 on 2024-01-01 23:30,
  `deep` 1, the spot's centre on the limb): no pixel at least 2 pixels inside the limb changes, and
  spot pixels at least 2 pixels outside it gain light.
- **Load error** (a missing map in deep night): the `Image` ends in `Image.Error`, exactly one
  `MilkyWay: the Milky Way map failed to load` warning appears, the effect is not drawn, and the grab
  equals the black map's, which shows stars (sky pixels of 40 or more).

`tests/render/tst_skylabels.qml` asserts the [constellations](#constellations-and-deep-sky-objects) in
the same frames, with the night sky on, the real globe textures and the all-black Milky Way fixture
map. The figure segments come from the shipped line table, decoded by `tools/render-test.sh` into
`build/render/fixtures/lines.mjs` (`tests/render/lines-fixture.mjs`); a segment's expected place is
`sky.mjs` `skyDirection` of both ends projected with `camera.mjs`. Gains are measured in the encoded
channel values, in which the lines blend, so a line's gain is proportional to its coverage. A segment
is measured when it is fully in view (at least 10 pixels inside the frame, at least 40 pixels long, at
20° to 70° from the horizontal, at least 10 pixels outside the Earth's disc), no shown text or symbol
lies within 10 pixels of it and no other segment within 8 pixels of its 10 profiles (7 pixels across
the line at 0.2 to 0.8 of its length). The thresholds:

- **(a) Hidden by the Earth** (Whole Earth over the antisolar point at 2024-06-20 12:00 in both
  orientations, and Horizon with zoom 12 and pitch 75 inside the shell, constellations off against
  on): every pixel whose ray passes more than 2 pixels inside the Earth's limb and that lies outside
  every shown text (grown by 1 pixel) is identical, and more than 50 pixels outside the disc change.
- **(b) Antialiased lines:** the profile sums along a segment have a coefficient of variation of at
  most 0.15, at least 5 of the 10 profiles hold a pixel between 10 % and 90 % of their maximum, and
  with `NightSky.sizeScale` 2 the mean sum grows by 1.6 to 2.4.
- **(c) Lines at their stars:** each profile's brightest pixel lies within 1 pixel of the projected
  segment, at the instant and half an hour later, when the segment has moved by more than 20 pixels.
- **(d) Layout:** in night Horizon and night Whole Earth, both orientations, `skylayout.mjs` given the
  view's camera, `sky.mjs` `skyMatrix` of the instant, the item size and the `Text` delegates'
  `implicitWidth` shows exactly the visible `Text` and `Shape` items, at their positions within 0.01
  pixels; across these cases at least one text is rejected for overlap and one for the Earth's edge.
- **(e) Opacity:** over the equator at midnight on 2024-03-20 (`dark` 1) and 182 sidereal days later
  (`dark` 0), every shown text and symbol has `opacity` 1 and 0.5 (within 10⁻⁶), and the line gain of
  a segment at both instants falls by 1.8 to 2.2.
- **(f) Sizes:** name texts have `font.pixelSize` 10 at `sizeScale` 1 and 19 at 2, their median
  `implicitWidth` ratio is 1.8 to 2.2, and every symbol box doubles.
- **(g) Symbols:** at `sizeScale` 2, for an isolated shown symbol of each kind `oc`, `gc`, `gal` and
  `neb` (Far Out over the equator, searched over the hours of 2024-06-20 and 30° steps of longitude),
  no pixel changed by the constellations lies outside the symbol's box (grown by 1 pixel) apart from
  its own text, more than 6 pixels inside it change, the open cluster's circle of radius r shows at
  least 8 separate runs above half its maximum (its dashes), and the globular cluster's at most one.
- **(h) Off:** with the constellations off and the night sky on, and with the constellations on and
  the night sky off, there is no `SkyLabels` item, no `SkyNames`, no line table `Image` and no line
  `ShaderEffect`.
- **(i) Cost:** `SkyLabels.update()` is timed 20 times in night Horizon at 1920×1080 and logged.

`tests/render/tst_skybodies.qml` asserts [the Moon and the planets](#the-moon-and-the-planets) in
960×540 and 540×960 frames with the cloud mode `off`, `motion: "fixed"`, a frozen clock and the
all-black Milky Way fixture map; each view waits until the night sky is drawn and its Moon map has
settled (`SkyBodies.settled`: not requested, failed, or loaded and seen by an update). The thresholds:

- **(a) The Moon at the limb** (both orientations, Whole Earth over 0° N 0° E at 2026-01-23 02:45,
  night sky off against on on one view): the Moon is drawn and its rectangle reaches over the Earth's
  disc; no pixel whose centre ray hits the Earth (m² < 0.995) changes; at least 20 pixels of the
  Moon's rectangle outside the disc change.
- **(b) Phase and orientation** (a crescent at 2026-01-22 12:00 and a gibbous Moon at 2026-01-29
  12:00, both orientations): the uniform grey fixture Moon map (`build/render/fixtures/moon-grey.png`)
  and a camera 6 Earth radii above the sub-lunar point looking away from the Earth (pitch 180°, field
  of view 3°, shifted off the frame centre), which shows the Moon about 104 to 109 pixels across; the
  disc's lit share (its pixels at least 1 pixel inside the limb brighter than 10 % of the brightest)
  lies within 0.03 of `skyMoon()`'s illuminated fraction seen from the camera, and the lit pixels'
  centroid lies within 0.5° of the direction of the Sun projected at the Moon.
- **(c) A planet point** (both orientations, Whole Earth over Sydney at 2026-05-19 17:00, Venus): the
  light added by the night sky around Venus has its centroid within 0.05 pixels of `planetPoints()`'
  place, its sum in linear light lies within 10 % of the star image's flux times the colour's mean,
  and with `NightSky.sizeScale` 2 the sum grows by 3.6 to 4.4.
- **(d) Behind the Earth:** with the camera over the point opposite Jupiter, Jupiter is not drawn and
  no pixel around its place changes.
- **(e) The Moon map only in the body sampler** (both orientations, the camera of (b) at the gibbous
  Moon, the shipped Moon map): the Moon's body sampler reads `skyMoonImage` and its ring sampler
  `skyMoonRingImage`, a different `Image` without a source (`Image.Null`); the same view grabs the
  same picture (0 pixels differ) before and after two frames of a `ShaderEffect` with `body.frag`
  that reads the same map unfiltered (`smooth: false`, `mipmap: true`) in its ring sampler.

The reference cases render at 320×180 and 180×320 with the shipped maps and are saved as
`sky-bodies-<case>-<orientation>.png`: `prague-horizon` (Horizon over Prague Castle, 2026-09-06
20:30: the Moon, Mars, Jupiter), `prague-horizon-names` (the same with the constellations:
the names of the Moon and Jupiter; Mars' name loses the overlap to the Moon's), `sydney-whole-earth`
(Whole Earth over Sydney, 2026-05-19 17:00: Venus and Jupiter, the Moon behind the Earth) and
`moon-at-limb` (the scene of (a)).

`tests/render/tst_earthmoon.qml` asserts [the Earth & Moon view](#the-earth--moon-views-moon) with
`motion: "fixed"` and a frozen clock; its assertion grabs are saved in `build/render/earth-moon-4k/`
(not compared with references):

- **(a) Geometry** (1920×1080 and 1080×1920, clouds and night sky off, the grey fixture maps, a gibbous
  Moon at 2026-01-29 18:00 and a crescent at 2026-01-21 18:00): circles fitted to the limbs of the
  Moon (both instants) and of the Earth (the crescent's night side) lie within 0.5 px (centres) and
  1 px (radii) of `camera.mjs` `projectToScreen` of the view's camera; the two items' rectangles do
  not overlap; the Earth's limb profile is logged.
- **(b) The stars do not show through the Moon** (the crescent in deep night, the white Milky Way
  fixture map, the night sky on against off on one view): no pixel fully on the Moon's disc changes,
  more than half of the sky pixels around it do.
- **(c) The lunar eclipse on the view's Moon** (both orientations, the greatest eclipse of
  2025-03-14, `lunarEclipse` on against off): the disc's mean linear luminance ratio is at most 0.05
  (measured 0.0434 and 0.0445), its mean is reddish (R > G > B in linear light), no pixel outside the
  Moon's rectangle changes; at the full Moon of 2025-04-13 both grabs are identical.
- **(d) The lunar eclipse on the night sky's Moon** (a camera 6 Earth radii above the sub-lunar point
  looking away from the Earth at 2025-03-14 07:05, inside the totality): the same bounds (measured
  0.0419), no pixel outside the Moon's rectangle changes.
- **(e) The view's Moon map only in the body sampler** (both orientations, the gibbous Moon, the
  shipped Moon map, clouds and night sky off): the view's Moon's body sampler reads `viewMoonImage`
  and its ring sampler `viewMoonRingImage`, a different `Image` without a source (`Image.Null`); the
  same view grabs the same picture (0 pixels differ) before and after two frames of a `ShaderEffect`
  with `body.frag` that reads the same map unfiltered (`smooth: false`, `mipmap: true`) in its ring
  sampler.

The reference cases render at 960×540 and 540×960 with the shipped maps, the bundled clouds and the
night sky on, and are saved as `earth-moon-<case>-<orientation>.png`: `gibbous` (2026-01-29 18:00
UTC) and `lunar-eclipse` (the greatest eclipse of 2025-03-14, 06:58:41.7 UT). Each also checks that
the night sky's Moon is not drawn and its map not requested in the view.

`tests/render/tst_bodies.qml` asserts [the bodies shown instead of the Earth](#other-bodies) in the
320×180 and 180×320 frames with `motion: "fixed"` (the references `"sun"`), a frozen clock, the cloud
mode `off` and the night sky off unless stated. The pixel assertions use the fixture maps that
`tools/render-test.sh` writes into `build/render/fixtures/planets/` (a uniform grey map per body,
Saturn's ring strip opaque white, and in `half/` at alpha 128) through `EarthView.bodyMapBase`; every
position is computed in the test from `camera.mjs` and the body's Sun (`astronomy.mjs` `bodyState`):

- **Day and night:** with the camera above the terminator (2026-01-15 06:00), a place 40° towards the
  Sun is brighter by more than 60 in luminance than a place 40° away from it, for Mars and the Moon;
  the Moon's night side keeps at least 6 in blue (its ambient) and is brighter than Mars's.
- **Halo:** just outside the lit limb, at a pixel whose ray passes the centre at 1.01 to 1.024 radii,
  Venus is above 40, the Moon black.
- **Saturn's rings** (2032-07-01 00:00, the Sun 26.7° south of the ring plane): a ring pixel in front
  of the disc (camera at 25° S, the lit side) shows the opaque white strip (every channel at least
  240); with the camera at 25° N a place at 20° N in the rings' computed shadow is darker than 0.6 of a
  lit place at 2° N on the same meridian; a ring point at 1.8 radii in the planet's computed shadow is
  darker than half a lit one at the same radius; over the black background the half-transparent strip
  gives 0.44 to 0.56 of the opaque strip's value, so the premultiplied upload is undone exactly once.
- **The rings hide the sky:** over Saturn's night side (`dark` 1) with the night sky on against off on
  one view, no pixel of the disc (ray within 0.97 radii) or of the opaque rings (1.25 to 2.29 radii, in
  front of the disc or beside it) changes, while sky pixels around it gain light.
- **Only the shown body's maps:** with a body (and the cloud mode `bundled`), the day, night,
  both relief and both cloud `Image`s have an empty source and `Image.Null`, and the ring strip
  only for Saturn; with the Earth, `bodyMapImage` and `ringMapImage` are empty and `bodyEffect` is
  hidden.
- **As seen from the Earth:** the Moon in `fromEarth` at the January 2026 first quarter
  (2026-01-26 05:00 UTC, the hour of that month whose angle between the light-time Sun and sub-Earth
  point is closest to 90° while waxing): the scheduler's target camera equals `cameraLatAt` and
  `cameraLonAt` of `bodyStateForMotion`, and with the grey fixture map the point half a radius from
  the disc's centre towards the projected Sun is lit (luminance 116) and the opposite one dark (10.7).
- **Near inferior conjunction:** in `fromEarth`, `bodyEffect.ambient` is the look's plus 0.012 per
  channel for Venus at 2026-10-24 14:00 UTC and Mercury at 2026-11-04 15:00 UTC, and the look's for
  Venus in `fixed` and the Moon at the new Moon of 2026-01-18 18:00 UTC. With the grey fixture map,
  Venus in `fromEarth` against Venus in `fixed` over its geometric sub-Earth point: at the surface point
  nearest the camera the raised night side is at least 12 above the plain one (at most 3) and within 3
  of the shader's night term computed in the test (`#808080` decoded × (ambient + 0.012) · 2.5,
  encoded); the Moon's blue there differs by at most 1 between the two motions.
- **The band flow:** Jupiter in Close-up over the Great Red Spot with the shipped map at 12:00:03 and
  12:00:09 UTC on 2026-01-15, the phases 0.125 and 0.375: with the band animation on, 150 (landscape)
  and 1361 (portrait) pixels differ by 3 or more in a channel (the bounds are half of these), and with
  it off the two instants differ by at most 1 anywhere. Over the bands the flow moves the map by about
  2 px in a quarter cycle at these sizes, so the threshold sits just above the still bands' difference.
- **The vortex is at the Great Red Spot:** with a checkerboard map (`fixtures/planets-checker/`,
  1024×512 in 8-px squares), Whole Earth zoomed to 0.82 so that the vortex's radius spans 8.1 px, the
  camera at (0, −47) and the Sun overhead near longitude −47 (12:43 UTC), the mean channel difference
  between two instants a quarter cycle apart within the vortex's radius around (−20, −47) is 16.96,
  around the mirror point (20, −47) 7.74; it must be more than twice as large.
- **The body map keeps its filtering:** the same view at 12:43 UTC grabs the same picture (no
  channel differs) before and after two frames of a `ShaderEffect` with `body.frag` that reads
  another map in its body sampler and the checkerboard map unfiltered (`smooth: false`) in its ring
  sampler, so that the ring binding last held the view's map with another filtering
  ([Other bodies](#other-bodies), Samplers).
- **Other bodies ignore the switch:** Mars renders identically with the band animation on and off,
  and every reference case below renders with it off.

`tests/render/tst_sun.qml` asserts [the Sun](#the-sun) in the 320×180 and 180×320 frames with
`motion: "fixed"` over (0, 0), the clock frozen at 2026-03-20 12:00 UTC, the cloud mode `off` and the
night sky off unless stated; every position is the shader's disc coordinate computed in the test from
`camera.mjs` (the view ray's closest approach in the camera's right and up axes):

- **Limb and corona:** the disc's centre is brighter than a pixel at 0.9 radii by more than 20 in
  luminance and warm (red above blue by 100); just outside the disc the corona is above 40 in a
  channel, at 1.3 radii still above black and fading towards 2 radii.
- **The phase from the instant:** the same view 600 s later has a different phase (`sunPhase`), at
  least one disc pixel differs and no corona pixel does.
- **The disc hides the stars:** the night sky on against off on one view (always "day"): no disc
  pixel changes, and the Milky Way map's source stays empty.
- **Every view:** Whole Earth, Close-up, Horizon, Side View and its mirror and Far Out render with
  the item at `globeScreenRect` of radius 3.2 and the shader not in error; every sampled pixel beyond
  3.2 radii is black.
- **Only the Sun's item:** with the Sun (and the cloud mode `bundled`) the Earth's, the clouds', the
  body's, the ring's, the Earth & Moon view's and both pictures' `Image`s have an empty source and
  `Image.Null`, `earthEffect`, `bodyEffect` and `viewMoon` are hidden, and there is no eclipse
  geometry; with Mars, `sunEffect` is hidden, both pictures' sources are empty and `sunImageDisc`'s
  radius is 0.
- **The picture of the disc:** with `sunImage` the fixture `sun-disc.png` (64×64, black with a
  `#20C040` disc of radius 0.4, written by `tools/render-test.sh`), the limb rule finds a plausible
  disc of radius 0.4 (within 1.5 px), the disc's centre shows the fixture's green times 1.08 in linear
  light (33, 199, 67) and every corona pixel equals the procedural frame's.
- **An SDO-like picture:** `sdo-disc.png` (1024×1024, lossless, black with a disc of SDO's geometry,
  centre 511.5 and radius 482.5 px, its upper half pure red and its lower half pure green, and pure
  blue caption rows 995–1005 across the whole width): the disc found matches the circle's extent on
  the middle row (x 29–994: centre 511.5 px, radius 482.5 px, `imageMaxV` 994.5 / 1024) within a
  pixel; 0.4 radii above the projected centre the frame is red, below it green (north up, not
  mirrored); no pixel of the disc has blue above 2 (the caption is never sampled); every corona pixel
  equals the procedural frame's.
- **No plausible disc:** `sdo-nodisc.png` (a blob spanning 20 % of the width): `sunImageDisc` is not
  plausible, `hasImage` is 0, both pictures are `Image.Null`, and the whole frame equals the procedural
  one.

Its reference cases render Whole Earth and Close-up and are saved as `sun-<case>-<orientation>.png`:
`whole-earth` and `close-up`; the SDO-like picture in Whole Earth is saved as
`sun-image-whole-earth-<orientation>.png`.

The reference cases render the shipped maps, each body over the latitude of its first place
([camera.md](camera.md#views-for-another-body)) in Whole Earth with `motion: "sun"`, and are saved as
`body-<case>-<orientation>.png`: `moon` (2026-01-28 20:00 UTC), `mercury`, `venus`, `jupiter`,
`uranus` and `neptune` (2026-01-15 12:00), `mars` (2026-01-15 06:00), `saturn-rings-open`
(2032-07-01 00:00, the Sun 26.7° south of the ring plane) and `saturn-ring-plane-crossing`
(2025-05-15 00:00, the Sun 0.16° south of it). `moon-fromearth` is the Moon in `fromEarth` at its
January 2026 first quarter (2026-01-26 05:00 UTC), `venus-inferior-conjunction` is Venus in
`fromEarth` at its inferior conjunction of 2026-10-24 14:00 UTC (0.6 % lit: a dark disc with its raised
night side and a thin lit edge), and `jupiter-bands-a` and `jupiter-bands-b` are
Jupiter in Close-up over the Great Red Spot with the band animation, at 2026-01-15 12:00:03 and
12:00:09 UTC.
