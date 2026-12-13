# Releasing

How a version of Earth Live is published: the version number, the tag, what the release workflow
builds and attaches, how a download is verified, and the steps the project owner performs. The build
internals of the tarball and the workflows are described in
[development.md](development.md#release-tarball).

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

## Not offered

Publishing to the KDE Store is not offered.
