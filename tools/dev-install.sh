#!/usr/bin/env bash
# Build the wallpaper and install or upgrade it for the current user on a Plasma
# desktop (into ~/.local/share/plasma/wallpapers/). Uses the dev shell for tools
# that are not on PATH.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

plugin_id=io.github.m5x.earthlive

if command -v qsb >/dev/null 2>&1; then
    tools/build.sh
else
    nix develop --command tools/build.sh
fi

kpackagetool() {
    if command -v kpackagetool6 >/dev/null 2>&1; then
        kpackagetool6 "$@"
    else
        nix develop --command kpackagetool6 "$@"
    fi
}

if kpackagetool --type Plasma/Wallpaper --show "$plugin_id" >/dev/null 2>&1; then
    kpackagetool --type Plasma/Wallpaper --upgrade build/package
else
    kpackagetool --type Plasma/Wallpaper --install build/package
fi

cat <<EOF

Earth Live ($plugin_id) is installed for the current user.
Pick it in Desktop and Wallpaper settings (right-click the desktop, "Desktop and
Wallpaper...", wallpaper type "Earth Live").
A running plasmashell keeps the previously loaded version: reselect the wallpaper,
or restart the shell with: systemctl --user restart plasma-plasmashell
EOF
