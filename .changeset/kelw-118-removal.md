---
"io.github.m5x.earthlive": minor
---

The relief and ocean map of the Earth is removed from the package: `contents/textures/normal-specular.png`, with the tool
that corrected it, `tools/ocean-mask.mjs`.

It is replaced by `contents/textures/relief-water.ktx`, which holds the same relief and, in alpha, a water map made from
NASA's land-water mask of 2004 at twice the resolution (`tools/build-water-map.sh`, `tools/build-textures.sh`). The old map
had no rivers and called ice, dry lake beds and islands sea. The new one decides where the Sun is reflected, with and
without the detail pack, so the shader's guess from the colour of brown ground is gone too: river mouths, big rivers and
lakes reflect as one surface with soft banks. No code loads the old file. The shader still samples ordinary pictures,
whose blue it takes for the water; the tests use them as maps.
