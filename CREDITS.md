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

The Earth's textures in the package's texture directory, `contents/textures/`. The night-sky textures
in the same directory are listed under [Night sky](#night-sky).

The day and night maps are produced by [`tools/build-earth-maps.sh`](tools/build-earth-maps.sh) from
two files of NASA's Earth Observatory, which the script fetches and verifies by SHA-256:

| Shipped file | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/textures/day.ktx` | NASA Earth Observatory, *Blue Marble: Next Generation* (October 2004, with topography & bathymetry), Reto Stöckli: [`world.topo.bathy.200410.3x21600x10800.jpg`](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/bmng/bmng-topography-bathymetry/october/world.topo.bathy.200410.3x21600x10800.jpg), SHA-256 `af9bea6c86e684923d72842e629be0a9401d0d4f0cb76411199c8519519114ce` | Public domain (US government work; [NASA media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/)). Credit: "NASA Earth Observatory" | A faulty pale stripe beside 180° north of 83.6° N given the colour of the sea beside it. Resized from 21600×10800 to 8192×4096 in linear light (Lanczos), packed with its smaller mip levels into one 8192×6144 picture and BC1-compressed (sRGB) in a KTX 1.1 file |
| `contents/textures/night-linear.ktx` | NASA Earth Observatory, *Black Marble 2016*: [`BlackMarble_2016_3km.jpg`](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/imagerecords/144000/144898/BlackMarble_2016_3km.jpg), SHA-256 `230aac448ae68c358be433dd518888cccb3a85ccf66f7b44326441c324ad6725` | Public domain (US government work; [NASA media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/)). Credit: "NASA Earth Observatory / Suomi NPP VIIRS" | Converted to linear light and resized from 13500×6750 to 8192×4096 (Lanczos), packed with its smaller mip levels into one 8192×6144 picture and BC1-compressed in a KTX 1.1 file |

The other files are produced by [`tools/build-textures.sh`](tools/build-textures.sh) from Earth Now's
`web/textures/` files at commit `3688d667ab5c31df7db08966ccb49c839b381006`, which the script fetches
and verifies by SHA-256. The water in the two relief-and-water pictures comes from the exact water map
[`tools/water/water-2004.png`](tools/water/water-2004.png), which is in this repository and not in the
package. [`tools/build-water-map.sh`](tools/build-water-map.sh) makes it from NASA's land-water mask of
2004, NASA's *Blue Marble: Next Generation* and the river lines of Natural Earth, all verified against
[`tools/water/sources.sha256`](tools/water/sources.sha256):

| Shipped file | Original source (via Earth Now `web/textures/<file>`) | Licence / required credit | Modification |
|---|---|---|---|
| `contents/textures/relief-water.ktx` | **Relief:** three.js example textures (`examples/textures/planets`); Earth Now `web/textures/normal.jpg`. **Water:** *MODIS/Terra Land Water Mask Derived from MODIS and SRTM L3 Global 250m SIN Grid V061* (MOD44W), year 2004, M. Carroll, C. DiMiceli, J. Townshend and others, NASA Land Processes Distributed Active Archive Center, <https://doi.org/10.5067/MODIS/MOD44W.061>. River lines used for the selection: Made with Natural Earth | **Relief:** MIT License, Copyright © 2010-2023 three.js authors. The permission notice is the same text as in [`LICENSE`](LICENSE) ([three.js licence](https://github.com/mrdoob/three.js/blob/dev/LICENSE)). **Water:** No restrictions on reuse, sale or redistribution. "We acknowledge the use of imagery provided by services from NASA's Global Imagery Browse Services (GIBS), part of NASA's Earth Science Data and Information System (ESDIS)." *Blue Marble: Next Generation*, Reto Stöckli: public domain, credit: "NASA Earth Observatory". Natural Earth: public domain | Relief in red and green: the normal map's red and green, enlarged from 2048×1024 to 4096×2048, block-compressed; blue carries no data. Water in alpha: waters below 50 km² removed (pieces of rivers from 3 km² kept), corrected from NASA's *Blue Marble: Next Generation* (October 2004), gaps of at most 2 km beside 180° filled, reduced and block-compressed. Both packed with their smaller levels into one 4096×3072 BC3 picture in a KTX 1.1 file |
| `contents/textures/relief-water-coarse.ktx` | **Relief:** three.js example textures (`examples/textures/planets`); Earth Now `web/textures/normal.jpg`. **Water:** *MODIS/Terra Land Water Mask Derived from MODIS and SRTM L3 Global 250m SIN Grid V061* (MOD44W), year 2004, M. Carroll, C. DiMiceli, J. Townshend and others, NASA Land Processes Distributed Active Archive Center, <https://doi.org/10.5067/MODIS/MOD44W.061>. River lines used for the selection: Made with Natural Earth | **Relief:** MIT License, Copyright © 2010-2023 three.js authors. The permission notice is the same text as in [`LICENSE`](LICENSE) ([three.js licence](https://github.com/mrdoob/three.js/blob/dev/LICENSE)). **Water:** No restrictions on reuse, sale or redistribution. "We acknowledge the use of imagery provided by services from NASA's Global Imagery Browse Services (GIBS), part of NASA's Earth Science Data and Information System (ESDIS)." *Blue Marble: Next Generation*, Reto Stöckli: public domain, credit: "NASA Earth Observatory". Natural Earth: public domain | Relief in red and green: the normal map's red and green, reduced from 2048×1024 to 1536×768, block-compressed; blue carries no data. Water in alpha: waters below 50 km² removed (pieces of rivers from 3 km² kept), corrected from NASA's *Blue Marble: Next Generation* (October 2004), gaps of at most 2 km beside 180° filled, reduced and block-compressed. Both packed with their smaller levels into one 1536×1152 BC3 picture in a KTX 1.1 file |
| `contents/textures/clouds.jpg` | three.js example textures (`examples/textures/planets`); Earth Now `web/textures/clouds.png` | MIT License, Copyright © 2010-2023 three.js authors. The permission notice is the same text as in [`LICENSE`](LICENSE) ([three.js licence](https://github.com/mrdoob/three.js/blob/dev/LICENSE)) | Alpha channel (cloud coverage) extracted and re-encoded as a greyscale JPEG (quality 90) |

The three.js copyright line is the one in the three.js licence file Earth Now ships with three.js
0.160.0.

### Shipped data

The two place files in the package's data directory, `contents/data/`. Both are produced by
[`tools/build-places.mjs`](tools/build-places.mjs) from the GeoNames dump
`https://download.geonames.org/export/dump/cities15000.zip` with SHA-256
`b2640b2b66ca8c7e7852cab91c91f3baccce0f6bc5fe74a4446757f65a6dd86f`; the city list also from the
GeoNames alternate names `https://download.geonames.org/export/dump/alternateNamesV2.zip` with
SHA-256 `ecdf969b845644ee0906cfaa1a54bb82b5d482852bbb23d16db8324dcb5a6992` and country information
`https://download.geonames.org/export/dump/countryInfo.txt` with SHA-256
`79f8f59ea01cbb40438bf1856dd6c2ff201f03f8fc72d0530b2646aaf603ef04`, both also GeoNames data under
CC BY 4.0 ([docs/place.md](docs/place.md)).

| Shipped file | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/data/cities.mjs` | [GeoNames](https://www.geonames.org), dump `cities15000.zip` ("all cities with a population > 15000 or capitals", GeoNames readme), alternate names `alternateNamesV2.zip` and country information `countryInfo.txt` | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Contains data from GeoNames (https://www.geonames.org), licensed under CC BY 4.0, modified." | Rows with a population of at least 20 000 kept; only name, ASCII name (omitted when equal to the name), country code, latitude, longitude and population kept; coordinates rounded to 2 decimals; sorted by population; for cities with a population of at least 55 000, their alternate names in a language of their country (from `countryInfo.txt`) in Latin script added, without colloquial, historic or ended names and without names equal after folding to the name, the ASCII name or another kept name; encoded as a JavaScript module |
| `contents/data/default-places.mjs` | [GeoNames](https://www.geonames.org), dump `cities15000.zip` | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Contains data from GeoNames (https://www.geonames.org), licensed under CC BY 4.0, modified." | Reduced to the most populous city per time zone and per country code: name, country code, latitude and longitude rounded to 2 decimals; encoded as a JavaScript module |

### Night sky

The night-sky files are produced by [`tools/build-sky.sh`](tools/build-sky.sh) from three pinned
sources, which the script fetches and verifies by SHA-256 ([`tools/sky-sources.sh`](tools/sky-sources.sh),
[docs/development.md](docs/development.md#night-sky-data)): the Yale Bright Star Catalogue file
`http://tdc-www.harvard.edu/catalogs/bsc5.dat.gz`, d3-celestial at commit
`7e720a3de062059d4c5400a379146a601d9010e0` and Earth Now at commit
`3688d667ab5c31df7db08966ccb49c839b381006`.

| Shipped file | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/textures/star-table.png` | *Yale Bright Star Catalogue*, 5th revised edition (D. Hoffleit, W. H. Warren Jr., 1991), Harvard TDC copy `bsc5.dat.gz` | The TDC files carry no licence or copyright statement; a freely distributed astronomical catalogue | Positions moved by proper motion to the epoch J2030.0 (J2000.0 equinox); position, V magnitude and B−V of every star with a position, encoded as 24-bit RGB data texels in a PNG |
| `contents/textures/sky-lines.png` | [d3-celestial](https://github.com/ofrohn/d3-celestial) by Olaf Frohn, `data/constellations.lines.json` | BSD 3-Clause, notice below | Figure segments rounded to 3 decimals as Earth Now's `design/stars/labels.py` (MIT, Henning Sobota) rounds them, encoded as 24-bit RGB data texels in a PNG |
| `contents/data/sky-labels.mjs` | d3-celestial by Olaf Frohn, `data/constellations.json`, `data/messier.json`, `data/dsos.bright.json`; selection and English common names after Earth Now `design/stars/labels.py` (MIT, Henning Sobota) | BSD 3-Clause, notice below | Constellation names and deep-sky objects selected, positions rounded to 3 decimals, encoded as a JavaScript module |
| `contents/ui/SkyNames.qml` | d3-celestial by Olaf Frohn, `data/constellations.json`; English common names after Earth Now `design/stars/labels.py` (MIT, Henning Sobota) | BSD 3-Clause, notice below | The Latin constellation names and the common names as translatable messages, generated as a QML file |
| `contents/textures/milkyway.ktx` | NASA/Goddard Space Flight Center Scientific Visualization Studio, *Deep Star Maps 2020* ([SVS 4851](https://svs.gsfc.nasa.gov/4851/)); Earth Now `web/textures/milkyway.jpg`, `web/textures/milkyway-wide.jpg`, `web/textures/milkyway-tint.jpg` (Earth Now's derivation, MIT) | [NASA media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/). Credit: "NASA/Goddard Space Flight Center Scientific Visualization Studio. Gaia DR2: ESA/Gaia/DPAC" | Earth Now's Milky Way shader baked from the three maps into one equirectangular 4096×2048 map, normalised to its maximum, BC1-compressed in a KTX 1.1 file |
| `contents/data/sky-tables.mjs` | The record counts of `contents/textures/star-table.png` and `contents/textures/sky-lines.png` and the scale of `contents/textures/milkyway.ktx`; sources as for those files | As for those files | Generated as a JavaScript module |

The d3-celestial licence (its `LICENSE` file at the pinned commit), which covers
`contents/textures/sky-lines.png`, `contents/data/sky-labels.mjs` and `contents/ui/SkyNames.qml`:

```text
Copyright (c) 2015, Olaf Frohn
All rights reserved.

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### The Moon and the planets

The Moon map of the night sky and the maps of the bodies shown instead of the Earth are produced by
[`tools/build-planets.sh`](tools/build-planets.sh) from Solar System Scope's textures
`https://www.solarsystemscope.com/textures/download/<texture>`, which the script fetches and
verifies by SHA-256:

| Texture | SHA-256 |
|---|---|
| `8k_moon.jpg` | `d1875bcec83588ca25e4802e576f6bb9f88b39e1e403cb41ff55867419c54796` |
| `8k_mars.jpg` | `4cc52149924abc6ae507d63032f994e1d42a55cb82c09e002d1a567ff66c23ee` |
| `8k_jupiter.jpg` | `0bd844bf20822c4e3e80882b077859833c0dac44c7e4e1e0cd63d1b1b6d43085` |
| `8k_saturn.jpg` | `0d39a4a490c87c3edabe00a3881a29bb3418364178c79c534fe0986e97e09853` |
| `8k_saturn_ring_alpha.png` | `f1f826933c9ff87d64ecf0518d6256b8ed990b003722794f67e96e3d2b876ae4` |
| `2k_mercury.jpg` | `5a5c80607f643496bac9a631e71957def35ed788895f18b678ac849c2b38e48a` |
| `2k_venus_atmosphere.jpg` | `225012ad4911730605c4e189ca2a3bf674fce50cc48aab4102b936b47d6991ac` |
| `2k_uranus.jpg` | `d15239d46f82d3ea13d2b260b5b29b2a382f42f2916dae0694d0387b1204a09d` |
| `2k_neptune.jpg` | `cb42ea82709741d28b0af44d8b283cbc6dbd0c521a7f0e1e1e010ade00977df6` |

| Shipped file | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/textures/moon-sky.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `8k_moon.jpg` (8192×4096), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Resized from 8192×4096 to 1024×512 in linear light (Lanczos), its northern and southern halves placed side by side (2048×256), and re-encoded as JPEG quality 86, metadata stripped |
| `contents/textures/planets/moon.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `8k_moon.jpg` (8192×4096), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Resized from 8192×4096 to 4096×2048 in linear light (Lanczos) and re-encoded as JPEG quality 86, metadata stripped |
| `contents/textures/planets/mars.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `8k_mars.jpg` (8192×4096), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Resized from 8192×4096 to 4096×2048 in linear light (Lanczos) and re-encoded as JPEG quality 86, metadata stripped |
| `contents/textures/planets/jupiter.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `8k_jupiter.jpg` (4096×2048), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Re-encoded as JPEG quality 86 at the source size, metadata stripped |
| `contents/textures/planets/saturn.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `8k_saturn.jpg` (4096×2048), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Re-encoded as JPEG quality 86 at the source size, metadata stripped |
| `contents/textures/planets/saturn-ring.png` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `8k_saturn_ring_alpha.png` (8192×500), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Averaged from 8192×500 to a 2048×4 RGBA strip (box filter), metadata stripped |
| `contents/textures/planets/mercury.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `2k_mercury.jpg` (2048×1024), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Re-encoded as JPEG quality 86 at the source size, metadata stripped |
| `contents/textures/planets/venus.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `2k_venus_atmosphere.jpg` (2048×1024), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Re-encoded as JPEG quality 86 at the source size, metadata stripped |
| `contents/textures/planets/uranus.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `2k_uranus.jpg` (2048×1024), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Re-encoded as JPEG quality 86 at the source size, metadata stripped |
| `contents/textures/planets/neptune.jpg` | [Solar System Scope](https://www.solarsystemscope.com/textures/) (www.solarsystemscope.com), "Invented and Developed by INOVE": the texture `2k_neptune.jpg` (2048×1024), based on NASA elevation and imagery data | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: "Solar System Scope (www.solarsystemscope.com), CC BY 4.0". The licensed material is provided as is, without warranties (licence §5) | Re-encoded as JPEG quality 86 at the source size, metadata stripped |

The licence sentence of the source page: "Textures in this pack are based on NASA elevation and
imagery data. [...] Distributed under Attribution 4.0 International license: You may use, adapt, and
share these textures for any purpose, even commercially." The same page notes that parts of the
planets not yet mapped are filled with fictional terrain and that the colours are slightly more
saturated than in true-colour photographs.

### Coefficient tables

Tables of coefficients in the package's code, transcribed from pinned sources
([docs/development.md](docs/development.md#shadow-module)).

| Shipped file | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/ui/astronomy.mjs` | The Moon's rotation model (pole, prime meridian and their periodic terms in the arguments E1…E13) of the "Report of the IAU Working Group on Cartographic Coordinates and Rotational Elements: 2009" (Archinal et al. 2011, Table 2), as transcribed in the NASA/JPL NAIF planetary constants kernel [`pck00011.tpc`](https://naif.jpl.nasa.gov/pub/naif/generic_kernels/pck/pck00011.tpc) (sha256 `3dff7b1dbeceaa01f25467767d3fa25816051c85d162d1edf04acb310ee28bb1`, `BODY301_POLE_RA`, `BODY301_POLE_DEC`, `BODY301_PM`, `BODY301_NUT_PREC_RA`, `BODY301_NUT_PREC_DEC`, `BODY301_NUT_PREC_PM`, `BODY3_NUT_PREC_ANGLES`) | Scientific data published by the IAU Working Group on Cartographic Coordinates and Rotational Elements (WGCCRE) and distributed by NASA/JPL NAIF; the kernel states no licence or conditions of use. Credit: "IAU WGCCRE 2009 report (Archinal et al. 2011), via NASA/JPL NAIF pck00011.tpc" | The coefficients copied with the same numbers into a JavaScript table; the evaluation written in the module |
| `contents/data/moon-series.mjs` (evaluated by `contents/ui/shadow.mjs`) | The lunar theory ELP/MPP02 of J. Chapront and G. Francou ("The lunar theory ELP revisited", *Astronomy & Astrophysics* 404, 735, 2003) with its constants fitted to JPL's DE405, as given in [commenthol/astronomia](https://github.com/commenthol/astronomia) (commit `ff66c5c39e64e3e39d87a4db4b7f496d8627c4e6`; `data/elpMppDe.js`, sha256 `5a4b02da73f365edaf7018e07681edd0851e20df4835d4e29e585c4823ab4b20`, and the precession in `src/elp.js`, sha256 `54c5e725a85b6a4018b0692f48b6ec073cd07426ad3901f2fb39202ae344bfe7`) | MIT License, Copyright (c) 2013 Sonia Keys, Copyright (c) 2016 Commenthol (the repository's licence); `src/elp.js` Copyright 2020 mdmunir, Copyright 2020 commenthol. The permission notice is the same text as in [`LICENSE`](LICENSE) ([commenthol/astronomia licence](https://github.com/commenthol/astronomia/blob/master/LICENSE)) | The 785 of the 4862 rows with an amplitude of at least 0.02″ (distance: 0.0372 km), their numbers rounded, written as JavaScript arrays by [`tools/moon-series.mjs`](tools/moon-series.mjs); the evaluation rewritten in `shadow.mjs` |
| `contents/ui/shadow.mjs` | VSOP87 (Bretagnon & Francou) for the Earth, truncated to 51 terms, and the ecliptic-to-equator rotation, from [Astronomy Engine](https://github.com/cosinekitty/astronomy) by Don Cross (commit `865d3da7d8112bbc7911238052c6af4aaf877181`, `source/js/astronomy.js`) | MIT License, Copyright (c) 2019-2025 Don Cross <cosinekitty@gmail.com>. The permission notice is the same text as in [`LICENSE`](LICENSE) ([Astronomy Engine licence](https://github.com/cosinekitty/astronomy/blob/master/LICENSE)) | The Earth's series copied with the same numbers; the evaluation rewritten in the module |
| `contents/ui/shadow.mjs` | The observed ΔT table (ΔT = 32.184 s + (TAI−UTC) − (UT1−UTC) at 0h UTC on 1 January of every year from 2000 and on the last observed day, and the last year's rate), computed by [`tools/deltat-reference.mjs`](tools/deltat-reference.mjs) from the IERS EOP 20 C04 series (`eopc04.1962-now`) and the IERS leap-second table (`Leap_Second.dat`) of the [IERS Earth Orientation Centre](https://hpiers.obspm.fr/eop-pc/) (Earth Orientation Parameter Product Center, Paris Observatory, International Earth Rotation and Reference Systems Service) | Credit: "IERS Earth Orientation Centre (Paris Observatory), IERS EOP 20 C04 series and leap-second table". The IERS pages and files state no conditions of use or required acknowledgement wording; the credit names the producer as the files' headers name it | Values computed from the series and rounded to 0.001 s (the rate to 0.0001 s per year), written as JavaScript constants |
| `contents/ui/skybodies.mjs` | The visual magnitude models of the Moon and the planets of [Astronomy Engine](https://github.com/cosinekitty/astronomy) by Don Cross (commit `865d3da7d8112bbc7911238052c6af4aaf877181`, `source/js/astronomy.js`, `MoonMagnitude`, `VisualMagnitude` and `SaturnMagnitude`: the polynomials after Hilton 2005 and the Astronomical Almanac, Saturn's ring term after Schlyter) | MIT License, Copyright (c) 2019-2025 Don Cross <cosinekitty@gmail.com>. The permission notice is the same text as in [`LICENSE`](LICENSE) ([Astronomy Engine licence](https://github.com/cosinekitty/astronomy/blob/master/LICENSE)) | The coefficients copied with the same numbers; the evaluation rewritten in the module with the astronomy module's distances and phase angle |

### International Space Station

| Shipped file | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/textures/iss-model.png`, `contents/data/iss-model.mjs` | NASA, *International Space Station (ISS) (D) (IGOAL)*, [NASA-3D-Resources](https://github.com/nasa/NASA-3D-Resources) commit `11ebb4ee043715aefbba6aeec8a61746fad67fa7`, SHA-256 `57cecfaf332efb2127d07796c4b65ca570d95a11516c8e046feb5a12efee491d` | NASA media, free of copyright; NASA's [media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/). Credit: "NASA" | By [`tools/build-iss-model.mjs`](tools/build-iss-model.mjs): small parts dropped (the list is Earth Now's, `design/iss/optimize.mjs`, MIT, Henning Sobota), mirrored left to right to undo the file's mirroring, simplified to at most 10922 triangles, textures averaged to one colour per corner; encoded as RGB data texels in a PNG and a JavaScript module |
| `contents/ui/sgp4.mjs` | The equations of SGP4: F. R. Hoots, R. L. Roehrich, "Models for Propagation of NORAD Element Sets", Spacetrack Report No. 3 (1980); D. A. Vallado, P. Crawford, R. Hujsak, T. S. Kelso, "Revisiting Spacetrack Report #3", AIAA 2006-6753 | Own code, MIT | – |
| `contents/ui/iss.mjs`, `contents/ui/isspasses.mjs`, `contents/ui/IssLayer.qml`, `contents/ui/IssModel.qml` and the shaders `isspath.vert`, `isspath.frag`, `issmarker.frag`, `issmodel.vert` and `issmodel.frag` | [Earth Now](https://github.com/Hensobo/earth-now) (commit `3688d667ab5c31df7db08966ccb49c839b381006`), `web/iss.js` and `web/index.html` | MIT License, Copyright (c) 2026 Henning Sobota ([`LICENSE`](LICENSE)) | Ported in parts: the station's local frame, the Earth's shadow, the globe in front of the station, the cameras of the two ISS views, the rule for a visible pass, the marker, the path and the label, and the strength and the colours of the lights on the station's model |
| The fallback orbit in `contents/ui/iss.mjs` | [CelesTrak](https://celestrak.org) (T. S. Kelso), GP data for catalogue number 25544 | Public orbital data; CelesTrak's [usage policy](https://celestrak.org/usage-policy.php) | The drag set to 0 |

### The detail pack

The detail pack is a separate, optional download (package `io.github.m5x.earthlive.detail`); its files
are not part of the wallpaper package. [`tools/build-detail-pack.sh`](tools/build-detail-pack.sh)
produces them from the same two files of NASA's Earth Observatory as the day and night maps, which it
fetches and verifies by SHA-256, and from the exact water map of this repository,
[`tools/water/water-2004.png`](tools/water/water-2004.png)
([docs/development.md](docs/development.md#the-detail-pack)):

| File in the pack | Original source | Licence / required credit | Modification |
|---|---|---|---|
| `contents/tiles-1/day-<column>-<row>.ktx` (18 files) | NASA Earth Observatory, *Blue Marble: Next Generation* (October 2004, with topography & bathymetry), Reto Stöckli: [`world.topo.bathy.200410.3x21600x10800.jpg`](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/bmng/bmng-topography-bathymetry/october/world.topo.bathy.200410.3x21600x10800.jpg), SHA-256 `af9bea6c86e684923d72842e629be0a9401d0d4f0cb76411199c8519519114ce` | Public domain (US government work; [NASA media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/)). Credit: "NASA Earth Observatory" | A faulty pale stripe beside 180° north of 83.6° N given the colour of the sea beside it. Cut into tiles of 60° with a gutter of the neighbouring pixels, not resampled, and BC1-compressed (sRGB) in KTX 1.1 files |
| `contents/tiles-1/night-<column>-<row>.ktx` (18 files) | **City lights:** NASA Earth Observatory, *Black Marble 2016*: [`BlackMarble_2016_3km.jpg`](https://assets.science.nasa.gov/content/dam/science/esd/eo/images/imagerecords/144000/144898/BlackMarble_2016_3km.jpg), SHA-256 `230aac448ae68c358be433dd518888cccb3a85ccf66f7b44326441c324ad6725`. **Water:** *MODIS/Terra Land Water Mask Derived from MODIS and SRTM L3 Global 250m SIN Grid V061* (MOD44W), year 2004, M. Carroll, C. DiMiceli, J. Townshend and others, NASA Land Processes Distributed Active Archive Center, <https://doi.org/10.5067/MODIS/MOD44W.061>. River lines used for the selection: Made with Natural Earth | **City lights:** Public domain (US government work; [NASA media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/)). Credit: "NASA Earth Observatory / Suomi NPP VIIRS". **Water:** No restrictions on reuse, sale or redistribution. "We acknowledge the use of imagery provided by services from NASA's Global Imagery Browse Services (GIBS), part of NASA's Earth Science Data and Information System (ESDIS)." *Blue Marble: Next Generation*, Reto Stöckli: public domain, credit: "NASA Earth Observatory". Natural Earth: public domain | City lights in red, green and blue: converted to linear light, not resampled. Water in alpha: waters below 50 km² removed (pieces of rivers from 3 km² kept), corrected from NASA's *Blue Marble: Next Generation* (October 2004), gaps of at most 2 km beside 180° filled, reduced to 13500×6750. Both cut into tiles of 60° with a gutter of the neighbouring pixels and block-compressed (BC3) in KTX 1.1 files |

### Loaded at runtime

| Content | Source | Licence / notice |
|---|---|---|
| Live clouds (loaded at runtime): the JPEG cloud maps `https://clouds.matteason.co.uk/images/<size>/clouds.jpg` with the sizes `4096x2048` and `8192x4096` | [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps), images CC0 1.0 | **Required notice:** *Contains modified EUMETSAT data* ([EUMETSAT data licensing](https://www.eumetsat.int/eumetsat-data-licensing)) |
| The Sun's live image (loaded at runtime while the Sun is shown with the live image on): `https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg`, NASA's latest HMI continuum picture of the Sun, 1024×1024 JPEG | NASA's [Solar Dynamics Observatory](https://sdo.gsfc.nasa.gov) (NASA/SDO), not copyrighted unless noted, per SDO's data rules | **Requested credit:** *Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams.* |
| The aurora forecast (loaded at runtime while the Earth is shown with auroras on): `https://services.swpc.noaa.gov/json/ovation_aurora_latest.json`, NOAA SWPC's OVATION 30-minute aurora forecast, a JSON grid of 360×181 cells | NOAA [Space Weather Prediction Center](https://www.swpc.noaa.gov) | Public domain (US government work; [NWS disclaimer](https://www.weather.gov/disclaimer)). **Credit:** *Aurora forecast: NOAA SWPC* |
| The orbit of the ISS (loaded at runtime while the Earth is shown with the station on or in an ISS view): `https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV`, the current GP element set of catalogue number 25544, one row of CSV | [CelesTrak](https://celestrak.org) (T. S. Kelso) | Public orbital data under CelesTrak's [usage policy](https://celestrak.org/usage-policy.php). **Credit:** *ISS orbit: CelesTrak (T. S. Kelso)* |

### README pictures

The pictures `docs/images/earth-live-*.jpg` in the repository (not part of the package) are renders
of the shipped textures above, the day map, the night lights, the relief and water map
`relief-water.ktx` and the bundled cloud map, made by [`tools/readme-pictures.sh`](tools/readme-pictures.sh). They carry
those textures' credits: "NASA Earth Observatory", "NASA Earth Observatory / Suomi NPP VIIRS", the three.js licence, and
for the water NASA's land-water mask MOD44W of 2004 with its acknowledgement of NASA's GIBS and Natural Earth. The pictures of the views ISS Chase and Above the ISS also show the station's model ("NASA"), and
the three `earth-live-iss-*.jpg` use an orbit from CelesTrak ([International Space Station](#international-space-station),
[Test reference data](#test-reference-data)).

### Test reference data

The files in `tests/node/fixtures/sky-reference/` in the repository (not part of the package) are the
reference the night-sky tests compare the shipped files with, written by
[`tools/sky-reference.sh`](tools/sky-reference.sh). `stars.bin` and `sky.json` are Earth Now's
`web/data/` files (MIT); the figure lines, positions and Latin names in `sky.json` come from
d3-celestial (BSD 3-Clause, notice above). `proper-motion.json` holds the proper motions of the
*Yale Bright Star Catalogue*.

The files in `tests/node/fixtures/horizons/` in the repository (not part of the package) are the
reference the Moon and planet accuracy tests compare the astronomy and sky bodies modules with:
observer tables of the Moon, the Sun and the planets from the Earth's centre and of the Moon from
Prague Castle (`moon-prague.txt`), the raw responses of
[JPL Horizons](https://ssd.jpl.nasa.gov/horizons/) (Solar System Dynamics Group, NASA/JPL-Caltech;
the Moon, the Sun, Mercury and Venus from the DE441 ephemeris, Mars to Neptune from the system
solutions the response headers name), written with their queries by
[`tools/horizons-reference.mjs`](tools/horizons-reference.mjs).

The file `tests/node/fixtures/shadow-horizons.json` in the repository (not part of the package) is the
reference the shadow module's Moon and Sun are compared with: apparent vectors of the Moon and the
Sun from the Earth's centre at the instants of three solar and three lunar eclipses and over 2000 to
2050, from [JPL Horizons](https://ssd.jpl.nasa.gov/horizons/) (Solar System Dynamics Group,
NASA/JPL-Caltech; the DE441 ephemeris), written with their queries by
[`tools/shadow-horizons-reference.mjs`](tools/shadow-horizons-reference.mjs).

The file `tests/node/fixtures/solar-eclipses.json` in the repository (not part of the package) is the
reference the solar-eclipse tests compare the shadow module with: the central lines, the greatest
eclipses, ΔT and the polynomial Besselian elements of the solar eclipses of 2023-10-14, 2024-04-08
and 2026-08-12 from the [NASA Eclipse Web Site](https://eclipse.gsfc.nasa.gov/) by Fred Espenak,
written by [`tools/eclipse-reference.mjs`](tools/eclipse-reference.mjs). The pages grant permission to
reproduce the data with this acknowledgment: "Eclipse Predictions by Fred Espenak, NASA's GSFC".

The file `tests/node/fixtures/delta-t.json` in the repository (not part of the package) holds the
observed ΔT that the shadow module's ΔT table comes from and that the eclipse tests convert NASA's
predictions to: values computed from the IERS EOP 20 C04 series (UT1−UTC) and the IERS leap-second
table (TAI−UTC) of the [IERS Earth Orientation Centre](https://hpiers.obspm.fr/eop-pc/) (Paris
Observatory), written by [`tools/deltat-reference.mjs`](tools/deltat-reference.mjs) with the files'
URLs, retrieval times and SHA-256. Credit: "IERS Earth Orientation Centre (Paris Observatory), IERS
EOP 20 C04 series and leap-second table".

The file `tests/node/fixtures/lunar-eclipses.json` in the repository (not part of the package) is the
reference the lunar-eclipse tests compare the shadow module with: the contact times, the greatest
eclipses, ΔT, the shadow's radii, gamma and the magnitudes of the total lunar eclipses of 2025-03-14
and 2025-09-07 and the penumbral lunar eclipse of 2024-03-25, transcribed from the lunar-eclipse
figures of the [NASA Eclipse Web Site](https://eclipse.gsfc.nasa.gov/) by Fred Espenak (Danjon's
shadow rule). The pages grant permission to reproduce the data with this acknowledgment: "Eclipse
Predictions by Fred Espenak, NASA's GSFC".

The file `tests/node/fixtures/iss-reference.mjs` in the repository (not part of the package) is the
reference the ISS modules are compared with, written by
[`tools/iss-reference.mjs`](tools/iss-reference.mjs) from saved answers: the verification cases of
SGP4 published with AIAA 2006-6753 (Vallado, Crawford, Hujsak, Kelso); states of the station's
trajectory file by the TOPO office of NASA's Johnson Space Center (a US government work); the points
under the station and its elevations over four places from [JPL
Horizons](https://ssd.jpl.nasa.gov/horizons/) (Solar System Dynamics Group, NASA/JPL-Caltech), as
numbers and as visible passes computed from them; and element sets of the station from
[CelesTrak](https://celestrak.org) (T. S. Kelso), some of them through the histories of the GitHub
repositories `csanfilippo/iss-tle` and `TukhaTukha/iss-tle`.

## Not affiliated

Earth Live is an independent open-source project. It is not affiliated with, endorsed or sponsored
by NASA, EUMETSAT, NOAA, CelesTrak, Solar System Scope, GeoNames, KDE or the Earth Now project.
NASA imagery is used under NASA's media usage guidelines; its use does not imply endorsement.

## Notes for redistribution

- **EUMETSAT data:** EUMETSAT's licensing distinguishes between non-commercial and commercial use for
  some data sets. Earth Live is free and non-commercial. If you build a paid product on this code,
  check the conditions first.
- **Cloud server:** `clouds.matteason.co.uk` is run privately by the author of live-cloud-maps. Treat
  it politely; Earth Live's fetch policy is described in [`docs/clouds.md`](docs/clouds.md). If
  your fork gets a lot of users, host the cloud maps yourself.
