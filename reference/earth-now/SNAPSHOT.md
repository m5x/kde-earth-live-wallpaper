# Earth Now reference snapshot

This directory holds a read-only, text-only snapshot of
[Earth Now](https://github.com/Hensobo/earth-now), the macOS live wallpaper that Earth Live ports
to KDE Plasma 6.

- Upstream: https://github.com/Hensobo/earth-now
- Pinned commit: `3688d667ab5c31df7db08966ccb49c839b381006` (upstream version 1.1.1)

## Included files

The files keep their upstream relative paths:

- `web/index.html`
- `web/planets.js`
- `web/iss.js`
- `web/tests/planets.test.mjs`
- `web/tests/run.sh`
- `app/main.swift`
- `CREDITS.md`
- `LICENSE`
- `README.md`
- `VERSION`

They are unmodified, byte-identical copies of upstream at the pinned commit, distributed under
upstream's MIT licence ([`LICENSE`](LICENSE) in this directory, Copyright (c) 2026 Henning Sobota).
`README.md`, `CREDITS.md` and `LICENSE` in this directory are upstream's own files and describe
Earth Now, not Earth Live.

Textures, models, minified libraries and upstream's `site`, `design` and `docs` directories are
deliberately not included. Paths that upstream's files mention outside this list do not exist here.

## Purpose

The snapshot is a reference for the port, so that the original renderer, astronomy and parameter
model can be read inside the repository. It is not part of the installed plugin: do not edit,
import or package these files.

The parameter documentation at the top of `web/index.html` and most comments in that file are in
German; the other files are commented in English.

## Refreshing the snapshot

1. Fetch the new upstream commit into the git-ignored scratch directory, never into this
   repository's object store:

   ```sh
   git init -q .scratch/earth-now
   git -C .scratch/earth-now fetch --depth 1 https://github.com/Hensobo/earth-now.git <commit>
   ```

2. For each file in the list above, write the exact blob content into this directory:

   ```sh
   git -C .scratch/earth-now cat-file blob "<commit>:<path>" > "reference/earth-now/<path>"
   ```

   Keep the file mode upstream records (`web/tests/run.sh` is executable).

3. Verify every file: `git hash-object "reference/earth-now/<path>"` must equal
   `git -C .scratch/earth-now rev-parse "<commit>:<path>"`.
4. Update the pinned commit and upstream version in this note.
5. Commit the result.
