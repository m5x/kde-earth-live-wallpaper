---
"io.github.m5x.earthlive": minor
---

The 4096×2048 maps of the Earth are removed from the package: `contents/textures/day.jpg` and
`contents/textures/night-linear.png`.

They are replaced by `contents/textures/day.ktx` and `contents/textures/night-linear.ktx`, maps of 8192×4096 texels made
directly from NASA's files (`tools/build-earth-maps.sh`). Each holds its smaller levels in one BC1-compressed texture,
which shows twice the detail in close views and takes 25.2 MB of graphics memory per screen instead of 44.7 MB. No code
loads the old files, so keeping them would only make the package larger. The shader still samples ordinary pictures,
which the tests use as maps.
