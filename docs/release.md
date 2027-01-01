# Releasing

How a version of Earth Live is published: the version number, the tag, what the release workflow
builds and attaches, how a download is verified, and the steps the project owner performs. The build
internals of the tarball and the workflows are described in
[development.md](development.md#release-tarball). The optional detail pack has a release of its own
([The detail pack](#the-detail-pack)).

## The version

The version is `KPlugin.Version` in [`package/metadata.json`](../package/metadata.json). Everything
else reads it from there: the flake uses it as the version of `packages.default` and
`packages.release` and in the tarball's name. Changing it is an ordinary change that passes the gate
like any other. The version the flake sees:

```sh
nix eval --raw .#packages.x86_64-linux.release.version
```

## The tag

A release is a git tag named exactly `v<Version>`, for example `v0.1.0` for the version `0.1.0`. The
release workflow's first check, "Tag matches the package version", compares the tag with the version
the flake reads and fails the run when they differ.

## What the release workflow does

[`.github/workflows/release.yml`](../.github/workflows/release.yml) runs on every pushed tag that
starts with `v`, in two jobs:

1. **build** (read-only token): checks the tag against the version, runs `nix build -L .#release`,
   which builds the package, assembles the tarball and checks it (contents, and `kpackagetool6`
   installs, upgrades and removes it), and uploads the two release files as a workflow artifact:
   - `io.github.m5x.earthlive-<Version>.tar.gz`, the package installable with `kpackagetool6`, with
     `LICENSE` and `CREDITS.md`;
   - `io.github.m5x.earthlive-<Version>.tar.gz.sha256`, its SHA-256 in `sha256sum` format.
2. **publish** (the only job with `contents: write`): creates the GitHub release "Earth Live
   v<Version>" for the tag with generated release notes when it does not exist, and uploads both
   files to it, replacing files of the same name (`--clobber`). Re-running the workflow for the same
   tag therefore updates the release instead of failing.

The tarball is assembled deterministically ([development.md](development.md#release-tarball)), so
building `.#release` at the tagged commit gives a file with the same SHA-256 as the one attached to
the release.

## Verifying a download

Download both files from the release into one directory, then, in that directory:

```sh
sha256sum -c io.github.m5x.earthlive-<Version>.tar.gz.sha256
```

It prints `io.github.m5x.earthlive-<Version>.tar.gz: OK` when the tarball is intact. To check that
the tarball is the one the repository builds, build it at the tagged commit and compare:

```sh
git checkout v<Version>
nix build .#release
cat result/io.github.m5x.earthlive-<Version>.tar.gz.sha256
```

## The owner's steps

Releasing is done by hand by the project owner; nothing tags or publishes automatically.

1. On the commit to release, the gate and the flake checks pass:

   ```sh
   nix develop --command tools/verify.sh
   nix flake check
   ```

2. `KPlugin.Version` in `package/metadata.json` is the version to publish, and no tag `v<Version>`
   exists (`git tag --list 'v*'` lists the existing ones).
3. `main` with that commit is pushed to GitHub.
4. Tag the commit and push the tag:

   ```sh
   git tag v<Version> <commit>
   git push origin v<Version>
   ```

5. Watch the "Release" workflow run in the repository's Actions tab until both jobs succeed.
6. Download the two files from the release page and verify them as above.

## The detail pack

The detail pack holds NASA's full-resolution day and night maps for close views, and the water of the Earth from
the exact water map of this repository. It is a package of its
own with its own version, `KPlugin.Version` in
[`tools/detail-pack/metadata.json`](../tools/detail-pack/metadata.json), and a release of the wallpaper
needs no new pack. How it is built and laid out is in
[development.md](development.md#the-detail-pack).

What is published is one GitHub release, with the tag `detail-pack-1` and two files:

- `io.github.m5x.earthlive.detail-1.0.tar.xz`, installable with `kpackagetool6`;
- `io.github.m5x.earthlive.detail-1.0.tar.xz.sha256`, its SHA-256 in `sha256sum` format.

The tag does not start with `v`, so the release workflow does not run; the project owner builds and
attaches the files by hand.

### Publishing it

1. `main` with the commit to build from is pushed to GitHub, and that commit is checked out.
2. Build the pack and check it:

   ```sh
   nix develop --command tools/build-detail-pack.sh
   nix develop --command tools/build.sh
   nix develop --command tools/check-detail-pack.sh .scratch/detail-pack/io.github.m5x.earthlive.detail-1.0.tar.xz
   ```

   The last command ends with `check-detail-pack: PASS`. It refuses night tiles without the water, and tiles or an
   archive with another SHA-256 than the documented ones.
3. The SHA-256 of the archive is the documented one:

   ```
   44c2f9feb1401487368bca058f5c0bc3e7e99490d29626f69d61ceafca35f2db
   ```

   Another version of ImageMagick, its JPEG library, Node.js or xz may write other bytes. Then the check stops and
   names what differs: the tiles, or with equal tiles only the archive. Find out why before publishing. When the new bytes are
   right, write both values into `tools/check-detail-pack.sh`, this page and the table in
   [development.md](development.md#the-detail-pack), and check again.
4. Write the release notes into a file, for example `.scratch/detail-pack/notes.md`:

   ````markdown
   NASA's full-resolution day and night maps of the Earth for close views of the Earth Live wallpaper, and
   the water in the same detail: the Sun's reflection gets sharp banks, and narrow rivers shine too.
   Optional: about 38 MB to download, 209 MB on disk.
   Needs Earth Live 1.0.0 or later.

   Download both files into one directory, then check and install the pack:

   ```sh
   sha256sum -c io.github.m5x.earthlive.detail-1.0.tar.xz.sha256
   kpackagetool6 --type KPackage/Generic --install io.github.m5x.earthlive.detail-1.0.tar.xz
   ```

   To remove it again:

   ```sh
   kpackagetool6 --type KPackage/Generic --remove io.github.m5x.earthlive.detail
   ```

   Day map: NASA Earth Observatory (Blue Marble: Next Generation, October 2004, Reto Stöckli).
   Night map: NASA Earth Observatory / Suomi NPP VIIRS (Black Marble 2016). Public domain; NASA does not
   endorse this project.
   Water: MODIS/Terra Land Water Mask (MOD44W), 2004, NASA LP DAAC, through NASA's Global Imagery Browse
   Services (GIBS), modified.
   ````

5. Create the release. This also creates the tag on the commit; `--latest=false` leaves the newest
   version of the wallpaper marked as "Latest":

   ```sh
   cd .scratch/detail-pack
   gh release create detail-pack-1 --target <commit> --latest=false \
       --title "Earth Live detail pack 1.0" --notes-file notes.md \
       io.github.m5x.earthlive.detail-1.0.tar.xz io.github.m5x.earthlive.detail-1.0.tar.xz.sha256
   ```

6. Check what users get: download both files from the release page into an empty directory and run the
   three commands of the notes there.

A version of the wallpaper whose README describes the pack is released only once the pack is published: the README's
steps and the settings page's button lead to this release.

A published file is never replaced: users compare it with its published SHA-256.

### When a new version is needed

| Change | New pack |
|---|---|
| A release of the wallpaper; a toolchain that writes other bytes for the same picture | none |
| The tiles' content, with the same layout: another source, a corrected derivation | Version 1.1, two more files on the release `detail-pack-1`; users install it with `--upgrade` instead of `--install` |
| The grid, the names, the format, or a size that the renderer cannot read | Version 2.0 with the tiles in `contents/tiles-2/`, on a release `detail-pack-2`, published together with the version of the wallpaper that reads it |

The number in the folder's name is the format's version: a wallpaper finds only the format it can read.

## Not offered

Publishing to the KDE Store is not offered.
