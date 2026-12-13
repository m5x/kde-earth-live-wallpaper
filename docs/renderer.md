# Renderer

Earth Live draws the Earth with one fragment shader, `shaders/earth.frag`, on one `ShaderEffect` in
`package/contents/ui/EarthView.qml`. All camera math is in `package/contents/ui/camera.mjs`; the
Sun's position comes from `package/contents/ui/astronomy.mjs`. The design, the shading and the
camera are ported from Earth Now (`reference/earth-now/web/index.html`: the Earth material's
fragment shader, `latLonToVec`, `updateCamera`; `reference/earth-now/app/main.swift`:
`ViewPreset.builtins`), with one deliberate difference: the [orientation rule](#orientation-rule).

The renderer draws the day-lit Earth: the day map, diffuse sunlight, the soft day/night
transition, the twilight tint and the dark night side. City lights, ocean glint, relief, clouds,
cloud shadows, the eclipse shadow and the atmosphere have named
[extension points](#extension-points) in the shader.

## Single pass

`EarthView` is an `Item` with four children:

- a black opaque `Rectangle` filling the item (the background);
- `Image { objectName: "dayMapImage" }`, invisible, the texture source for the day map
  (`contents/textures/day.jpg`, `mipmap: true`, `asynchronous: true`);
- `ShaderEffect { objectName: "earthEffect" }` with `blending: false`, which draws the globe;
- `RedrawScheduler { objectName: "redrawScheduler" }`, a non-visual item without size that supplies
  the time and camera ([pacing.md](pacing.md)).

There is no mesh, no depth buffer, no MSAA, no `ShaderEffectSource`, no `layer` and no other render
target. The effect is visible only when the day map is loaded and the globe is on screen; until then
the item shows its black background. `ready` is true once the day map is loaded and the effect is
visible.

The effect covers only the screen-space bounding box of the sphere of radius `ATMOSPHERE_RADIUS` =
1.03 Earth radii (upstream's `ATMO`, the shell the atmosphere will be drawn in), computed exactly by
`camera.mjs` `globeScreenRect()`:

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
redraw scheduler, the item size or the screen's device pixel ratio. Nothing runs per frame.

The renderer's time and camera inputs are written only by `RedrawScheduler.qml`, the view's redraw
scheduler ([pacing.md](pacing.md)): it reads the clock, computes the camera for the motion mode
from the place and the view parameters below, and requests exactly one frame per update. Nothing in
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
| `view` | Built-in view id; selects the defaults of the parameters below. Unknown ids fall back to `wholeEarth`. | `ViewPreset` |
| `lat`, `lon` | The place, degrees; the camera is above it in the `fixed` motion mode. Defaults: 28, 10 (upstream's default place). | `lat`, `lon` |
| `zoom` | Size of the Earth: its silhouette radius relative to half the shorter screen side (pitch 0, no shift). | `zoom` |
| `pitch` | Tilt of the view away from straight down towards `heading`, degrees. | `pitch` |
| `heading` | Compass direction the camera faces, degrees (0 = north, 90 = east). | `heading` |
| `tilt` | Roll of the image about the view direction, degrees. | `tilt` |
| `fov` | Field of view across the shorter screen side, degrees. | `fov` |
| `shiftX`, `shiftY` | Frame shift without perspective distortion (lens shift). | `x`, `y` |

The frame shift is called `shiftX`/`shiftY` because `x` and `y` are the item position of every
`QQuickItem` and cannot be redeclared. Assigning a parameter overrides the selected view's value.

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

`shaderUniforms()` returns what `EarthView` binds to the effect:

| Uniform | Value |
|---|---|
| `camPos` | camera position, Earth radii |
| `camForward`, `camRight`, `camUp` | the camera's orthonormal axes |
| `planeMap` | `(a, b)` of the effect rect's top-left corner and the change of `(a, b)` across the rect: `(rect.width / f, −rect.height / f)` |
| `planePerPixel` | `1 / (f · devicePixelRatio)`, the tangent-plane size of one device pixel |
| `sunDir` | unit direction to the Sun |
| `dayTexSize` | the day map's size in texels (from the loaded image) |

In the shader, `(a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw`. Every value is finite for every
view, at the poles, at ±180° and for an empty rect or an item without area.

## Per-pixel work

1. **Ray and intersection.** The ray direction `d = normalize(camForward + a · camRight + b · camUp)`.
   With `tca = −camPos · d` and `m = sqrt(|camPos|² − tca²)` (closest approach to the centre), the
   ray hits the unit sphere at `t = tca − sqrt(1 − m²)` when `m < 1` and `tca > 0`.
2. **Limb antialiasing**, analytic: the pixel's angular size is `w = planePerPixel / |q|` and its
   coverage is `clamp(0.5 + (1 − m) / (w · tca), 0, 1)`, the ray's distance from the limb in pixels
   plus one half. A pixel with coverage 0 (or `tca ≤ 0`) is opaque black and returns before any
   texture sample. Limb pixels whose ray passes just outside the sphere shade the sphere point
   closest to the ray. The final linear colour is multiplied by the coverage, which blends it over
   the black background.
3. **Texture coordinate** as in [Coordinate conventions](#coordinate-conventions).
4. **Filtering**, see [below](#filtering).
5. **Shading**, see [below](#shading).
6. **Output:** the linear colour is encoded to sRGB; `fragColor = vec4(encoded, 1) · qt_Opacity`.

## Filtering

`ShaderEffect` exposes no anisotropic filtering, and the texture coordinate is discontinuous at the
±180° meridian (`u` jumps from 1 to 0) and degenerate at the poles. Derivative-based mip selection
(`texture()` with the GPU's 2×2-quad derivatives) would pick the smallest mip level along the
meridian, a visible line, and blur a spot around each pole. The shader therefore computes the
footprint analytically and samples with an explicit level of detail (`textureLod`):

- **Ray differentials:** one device pixel moves the tangent-plane point by
  `planePerPixel · camRight` (x) and `−planePerPixel · camUp` (y). The ray direction changes by
  `dd = (dq − d (d · dq)) / |q|`, and the surface point by `dP = t · dd − (t (dd · N) / (d · N)) · d`.
  Towards the limb `d · N` approaches 0 and this first-order footprint diverges; the shader
  clamps `d · N` to at most −10⁻⁴, so the footprint stays finite and the level of detail of the
  outermost limb pixels rises to its clamp (see Anisotropy) instead of overflowing.
- **Texel space:** `dlon = (P.z · dP.x − P.x · dP.z) / (P.x² + P.z²)`,
  `dlat = dP.y / sqrt(P.x² + P.z²)`; `du = dlon / 2π`, `dv = −dlat / π`; multiplied by
  `dayTexSize` these give the footprint's two axes in texels. No derivative function is used, so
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
  the result shows at most a one-texel step at the chosen level, not a line.
- **Cost:** 0 texture samples for pixels off the globe (inside or outside the effect rect); 1 to
  4 samples per globe pixel, 1 wherever the footprint is within 1.25 : 1.

The `Image` provides a full mip chain to the `ShaderEffect` (`mipmap: true`); Qt generates it on the
upload.

## Colour

Upstream samples its colour textures as sRGB (the GPU decodes them to linear light), shades in
linear light and encodes the output to sRGB. Qt Quick uploads image textures as plain RGBA8 and
does no colour conversion for a `ShaderEffect`, so the shader does both conversions itself, with
the exact piecewise sRGB curves:

- each filtered texel is decoded from sRGB to linear light, and the taps are averaged in linear
  light;
- shading happens in linear light;
- the result is encoded from linear light to sRGB.

Two small differences from upstream: Qt filters (bilinearly, between mip levels) and
generates the mip chain on the encoded values, while hardware sRGB textures decode before filtering.
Both affect only averages of differently coloured texels.

## Shading

Upstream's Earth fragment shader, in its order (`N` = surface normal, `day` from the day map in
linear light):

```
sunN     = dot(N, sunDir)
lit      = dot(surfaceNormal(N), sunDir)
dayAmt   = smoothstep(−0.06, 0.14, sunN)
twilight = smoothstep(−0.18, 0.0, sunN) · (1 − smoothstep(0.0, 0.22, sunN))
day      = pow(dayLinear, 1.12) · 0.92
color    = day · (0.04 + 0.95 · max(lit, 0)) · (1 − 0.35 · cloudShadow) · eclipse
color   += specular · eclipse
color    = mix(color, color · (1.25, 0.75, 0.5) + (0.06, 0.02, 0.0), twilight · 0.6)
color    = mix(color, day · 0.012, 1 − dayAmt)
color   += nightLights · (1 − dayAmt)
color   += atmosphereHaze
```

The day/night transition is soft over `sunN` from −0.06 to 0.14 (the Sun about 3.4° below to 8° above
the horizon); the twilight tint peaks at the terminator. The night side keeps 1.2 % of the day map.

## Extension points

Functions in `shaders/earth.frag` with neutral values; they read no textures and fold away at
compile time. Only the `dayMap` sampler is declared.

| Function | Neutral value | Upstream term it will carry |
|---|---|---|
| `surfaceNormal(N)` | `N` | relief: `N` bent by the normal map's tangent x/y (relief amount 0.35) |
| `cloudCover(uv)` | 0 | cloud coverage `cloudAt(cloudMap, vUv) · cloudAmt` |
| `cloudShadow(uv)` | 0 | cloud shadow, the cloud map offset towards the Sun by `sunDir.xy · 0.0015` |
| `eclipse(P)` | 1 | `moonShadow(vPos)`, the Moon's umbra and penumbra |
| `specular(N, V, uv, dayAmt, cloud)` | `vec3(0)` | ocean sun glint, Blinn-Phong exponent 60 with the specular (ocean) mask |
| `nightLights(uv, cloud)` | `vec3(0)` | city lights from the night map, dimmed under clouds |
| `atmosphereHaze(N, V, sunN)` | `vec3(0)` | the Fresnel rim haze on the lit side |

## Shader variants

`tools/build.sh` compiles the shader to SPIR-V, GLSL 150, GLSL 120 and GLSL 100 es. `textureLod` in
a fragment shader becomes `texture2DLod` with `GL_ARB_shader_texture_lod` in the GLSL 120 variant
and `texture2DLodEXT` with `GL_EXT_shader_texture_lod` (and `highp`) in the GLSL 100 es variant; an
OpenGL ES 2.0 context without that extension cannot run the shader. The headless render test runs on
Mesa llvmpipe in an OpenGL 4.6 compatibility-profile context, where Qt selects the GLSL 150
variant.

## Textures

The package ships the v1 texture set in `package/contents/textures/`. Only the day map is loaded;
the others are not referenced and cost no memory.

| File | Bytes | Pixels | Channels | Source (Earth Now `web/textures/`) |
|---|---|---|---|---|
| `day.jpg` | 1518696 | 4096×2048 | RGB (sRGB) | `day.jpg`, 8192×4096, resized in linear light (Lanczos), JPEG quality 90 |
| `night.jpg` | 845027 | 4096×2048 | RGB (sRGB) | `night.jpg`, copied byte for byte |
| `normal-specular.png` | 1731890 | 2048×1024 | R = normal x, G = normal y, B = ocean mask | `normal.jpg` (red, green) and `specular.jpg` (red), lossless PNG |
| `clouds.jpg` | 671893 | 2048×1024 | grey = cloud coverage | the alpha channel of `clouds.png`, greyscale JPEG quality 90 |

The normal map's blue channel is dropped because the shading reads only its x and y. The packed map
is a lossless PNG because JPEG's colour transform would bleed the channels into each other. The
static clouds use the same greyscale-JPEG form as the live clouds.

GPU memory: Qt uploads the day map as RGBA8 with a full mip chain of 13 levels, 44739244 bytes
(42.7 MiB) per screen.

`tools/build-textures.sh` produces the four files from Earth Now's files at commit
`3688d667ab5c31df7db08966ccb49c839b381006`; it needs network access and runs in the dev shell:

```sh
nix develop --command tools/build-textures.sh
```

It fetches the five source files with git (a blob-filtered fetch of the pinned commit) into the
git-ignored `.scratch/textures/`, checks each against its pinned SHA-256, and writes the shipped
files without metadata or timestamps, so every run produces byte-identical outputs. Sources,
licences and credits are listed per file in [`CREDITS.md`](../CREDITS.md).

## Render tests

`tests/render/tst_earthview.qml` renders every case in a 16:9 landscape frame (320×180) and a 9:16
portrait frame (180×320); see [development.md](development.md#headless-rendering) for the harness.
A case pins its instant through the scheduler's clock: `motion: "fixed"` (the camera stays above the
place), `timeScale: 0` (the clock stands still) and `clockStart` (the instant, ms since the Unix
epoch).

Reference cases (real day map), saved as `<case>-<orientation>.png` and compared with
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

The Close-up cases stand 2° west of the ±180° meridian so that the meridian crosses the 2×2 pixel
quads in which GPUs take derivatives; along a quad boundary a derivative-based seam would not show.
At lat 68 the Close-up look-at direction meets the ground at the north pole.

Assertions on rendered pixels, in both orientations:

- **Terminator:** with a uniform grey day map, at the solstices 2024-06-20 20:51 and 2024-12-21 09:21,
  places within 70° of the module's sub-solar point (including one pole) are lit and places at least
  110° from it (including the other pole) are dark, checked in Whole Earth views where each place
  lies at least 6 pixels inside the limb and within 65° of the view direction; the poles' classes
  swap between the two instants.
- **Texture orientation:** a four-colour quadrant map shows north-west, north-east, south-west and
  south-east in the right places.
- **Whole globe in frame:** in Whole Earth and Far Out the frame's outermost pixel ring is black,
  the globe's bounding box keeps at least one pixel of margin, and its size is
  `zoom · min(W, H)` within 2 pixels.
- **Side View framing:** the place under the camera lands at `(W/2 + shiftX · max(W, H)/2, H/2)`; the
  globe touches the frame edge on its side and the opposite quarter of the frame is black.
- **Seam and pole:** the luminance contrast across the ±180° meridian is at most twice that across
  the ±170° and ±175° meridians (or 4/255); the pole pixel stays within 12/255 of its 3-pixel ring;
  and with a map whose band north of 78.75° is red over blue, the pixels at the pole are red.
- **Silhouette and item rect:** in Side View and Close-up the image is lit 2 pixels inside the
  projected limb and black 2 pixels outside; at least 75 % of the limb crossings show an
  intermediate (antialiased) pixel; the effect item's geometry equals `globeScreenRect()` in every
  reference case.
