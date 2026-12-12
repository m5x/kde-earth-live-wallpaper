# Credits & licences

The MIT licence in [`LICENSE`](LICENSE) covers the source code of Earth Live. Third-party images and
data keep their own licences, listed below.

## Earth Now

Earth Live is a port of [Earth Now](https://github.com/Hensobo/earth-now) by Henning Sobota,
released under the MIT licence. Earth Now is the origin of Earth Live's renderer design, shaders,
astronomy and parameter model. Its copyright notice is carried in [`LICENSE`](LICENSE). A read-only
reference snapshot of its source is in [`reference/earth-now/`](reference/earth-now/SNAPSHOT.md).

## Images & data

Images and data the first version of Earth Live uses:

| Content | Source | Licence / notice |
|---|---|---|
| Day map | NASA Earth Observatory, *Blue Marble: Next Generation* (October 2004, with topography & bathymetry), Reto Stöckli | Public domain (US government work). Credit: "NASA Earth Observatory" |
| Night lights | NASA Earth Observatory, *Black Marble 2016* | Public domain (US government work). Credit: "NASA Earth Observatory / Suomi NPP VIIRS" |
| Static clouds, normal & specular maps | three.js example textures (`examples/textures/planets`) | MIT License, Copyright © 2010-2023 three.js authors ([three.js licence](https://github.com/mrdoob/three.js/blob/dev/LICENSE)) |
| Live clouds (loaded at runtime) | [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps), images CC0 1.0 | **Required notice:** *Contains modified EUMETSAT data* ([EUMETSAT data licensing](https://www.eumetsat.int/eumetsat-data-licensing)) |

## Not affiliated

Earth Live is an independent open-source project. It is not affiliated with, endorsed or sponsored
by NASA, EUMETSAT, NOAA, CelesTrak, Solar System Scope, KDE or the Earth Now project. NASA imagery is
used under NASA's media usage guidelines; its use does not imply endorsement.

## Notes for redistribution

- **EUMETSAT data:** EUMETSAT's licensing distinguishes between non-commercial and commercial use for
  some data sets. Earth Live is free and non-commercial. If you build a paid product on this code,
  check the conditions first.
- **Cloud server:** `clouds.matteason.co.uk` is run privately by the author of live-cloud-maps. Treat
  it politely; Earth Live's fetch policy is described in [`docs/decisions.md`](docs/decisions.md). If
  your fork gets a lot of users, host the cloud maps yourself.
