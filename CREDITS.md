# Credits & licences

The MIT licence in [`LICENSE`](LICENSE) covers the source code of Earth Live. Third-party images and
data keep their own licences, listed below.

## Earth Now

Earth Live is a port of [Earth Now](https://github.com/Hensobo/earth-now) by Henning Sobota,
released under the MIT licence. Earth Now is the origin of Earth Live's renderer design, shaders,
astronomy and parameter model. Its copyright notice is carried in [`LICENSE`](LICENSE). A read-only
reference snapshot of its source is in [`reference/earth-now/`](reference/earth-now/SNAPSHOT.md).

## Images & data

### Shipped textures

Every file in the package's texture directory, `contents/textures/`. Each one is produced by
[`tools/build-textures.sh`](tools/build-textures.sh) from Earth Now's `web/textures/` files at
commit `3688d667ab5c31df7db08966ccb49c839b381006`, which the script fetches and verifies by SHA-256.

| Shipped file | Original source (via Earth Now `web/textures/<file>`) | Licence / required credit | Modification |
|---|---|---|---|
| `contents/textures/day.jpg` | NASA Earth Observatory, *Blue Marble: Next Generation* (October 2004, with topography & bathymetry), Reto Stöckli; Earth Now `web/textures/day.jpg` | Public domain (US government work). Credit: "NASA Earth Observatory" | Resized from 8192×4096 to 4096×2048 in linear light and re-encoded as JPEG (quality 90), metadata stripped |
| `contents/textures/night.jpg` | NASA Earth Observatory, *Black Marble 2016*; Earth Now `web/textures/night.jpg` | Public domain (US government work). Credit: "NASA Earth Observatory / Suomi NPP VIIRS" | Copied unchanged (byte for byte) |
| `contents/textures/normal-specular.png` | three.js example textures (`examples/textures/planets`); Earth Now `web/textures/normal.jpg` and `web/textures/specular.jpg` | MIT License, Copyright © 2010-2023 three.js authors. The permission notice is the same text as in [`LICENSE`](LICENSE) ([three.js licence](https://github.com/mrdoob/three.js/blob/dev/LICENSE)) | Packed from two maps into one lossless PNG: red and green from the normal map, blue from the specular map's red channel; the normal map's blue channel is dropped |
| `contents/textures/clouds.jpg` | three.js example textures (`examples/textures/planets`); Earth Now `web/textures/clouds.png` | MIT License, Copyright © 2010-2023 three.js authors. The permission notice is the same text as in [`LICENSE`](LICENSE) ([three.js licence](https://github.com/mrdoob/three.js/blob/dev/LICENSE)) | Alpha channel (cloud coverage) extracted and re-encoded as a greyscale JPEG (quality 90) |

The three.js copyright line is the one in the three.js licence file Earth Now ships with three.js
0.160.0.

### Loaded at runtime

| Content | Source | Licence / notice |
|---|---|---|
| Live clouds (loaded at runtime): the greyscale JPEG cloud maps `https://clouds.matteason.co.uk/images/2048x1024/clouds.jpg` and `https://clouds.matteason.co.uk/images/4096x2048/clouds.jpg` | [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps), images CC0 1.0 | **Required notice:** *Contains modified EUMETSAT data* ([EUMETSAT data licensing](https://www.eumetsat.int/eumetsat-data-licensing)) |

## Not affiliated

Earth Live is an independent open-source project. It is not affiliated with, endorsed or sponsored
by NASA, EUMETSAT, NOAA, CelesTrak, Solar System Scope, KDE or the Earth Now project. NASA imagery is
used under NASA's media usage guidelines; its use does not imply endorsement.

## Notes for redistribution

- **EUMETSAT data:** EUMETSAT's licensing distinguishes between non-commercial and commercial use for
  some data sets. Earth Live is free and non-commercial. If you build a paid product on this code,
  check the conditions first.
- **Cloud server:** `clouds.matteason.co.uk` is run privately by the author of live-cloud-maps. Treat
  it politely; Earth Live's fetch policy is described in [`docs/clouds.md`](docs/clouds.md). If
  your fork gets a lot of users, host the cloud maps yourself.
