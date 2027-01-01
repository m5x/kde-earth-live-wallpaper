{
  description = "Earth Live: a KDE Plasma 6 wallpaper plugin in pure QML and GLSL";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      metadata = builtins.fromJSON (builtins.readFile ./package/metadata.json);
      pluginId = metadata.KPlugin.Id;
      detailMetadata = builtins.fromJSON (builtins.readFile ./tools/detail-pack/metadata.json);
      earthMapSources = builtins.fromJSON (builtins.readFile ./tools/earth-map-sources.json);

      # The one toolset and environment shared by the dev shell and the gate check,
      # so `nix develop --command tools/verify.sh` and `nix flake check` cannot diverge.
      gateFor =
        pkgs:
        let
          kde = pkgs.kdePackages;
          # Packages providing QML modules and Qt plugins needed by the package and the gate
          # (one consistent Qt set, so libplasma and qtdeclarative share a Qt version).
          qtModules = [
            kde.qtbase
            kde.qtdeclarative
            kde.qtshadertools
            kde.kpackage
            # The unwrapped package: the wrapper's output has no lib/qt-6/qml, so org.kde.kirigami
            # (the settings page's form layout) would not resolve. Listed before libplasma, which
            # installs a Kirigami style under org/kde/kirigami: Kirigami takes the first
            # QML_IMPORT_PATH entry with that directory as its installation root.
            kde.kirigami.unwrapped
            kde.libplasma
            # org.kde.ki18n: KI18nContext, the translation context of the settings page and the
            # info line (docs/development.md "Translations").
            kde.ki18n
            kde.kcmutils
            kde.ksvg
            # org.kde.plasma.plasma5support and its time data engine: the system time-zone id
            # for the default place (package/contents/ui/TimeZoneSource.qml, docs/place.md).
            kde.plasma5support
          ];
          # The real hosts of the wallpaper for tools/plasma-host.sh: plasmashell and the lock screen's greeter
          # with what they need to start, and the shim that stands in for KWin's screen order
          # (tools/plasma-host/output-order.cpp), built against the pinned plasma-workspace.
          plasmaHost = pkgs.stdenv.mkDerivation {
            name = "earthlive-plasma-host";
            src = ./tools/plasma-host;
            nativeBuildInputs = [ pkgs.pkg-config ];
            buildInputs = [
              kde.qtbase
              kde.plasma-workspace
            ];
            dontWrapQtApps = true;
            buildPhase = ''
              $CXX -std=c++20 -O1 -fPIC -shared -Wall -Werror output-order.cpp -o liboutput-order.so \
                $(pkg-config --cflags Qt6Gui) -I${lib.getDev kde.plasma-workspace}/include/kworkspace6 \
                -Wl,--no-as-needed -L${lib.getLib kde.plasma-workspace}/lib -l:libkworkspace6.so.6 -Wl,-rpath,${lib.getLib kde.plasma-workspace}/lib \
                $(pkg-config --libs Qt6Gui) -Wl,--allow-shlib-undefined
            '';
            installPhase = ''
              mkdir -p $out/bin $out/lib
              cp liboutput-order.so $out/lib/
              ln -s ${kde.plasma-workspace}/bin/plasmashell ${kde.kscreenlocker}/libexec/kscreenlocker_greet \
                ${pkgs.dbus}/bin/dbus-run-session ${pkgs.dbus}/bin/dbus-send ${pkgs.dbus}/bin/dbus-daemon \
                ${pkgs.xrandr}/bin/xrandr $out/bin/
              ln -s ${pkgs.dbus}/share/dbus-1/session.conf $out/session.conf
              cat > $out/env.sh <<EOF
              export NIXPKGS_QT6_QML_IMPORT_PATH=${
                lib.makeSearchPath "lib/qt-6/qml" [
                  kde.plasma-desktop
                  kde.plasma-workspace
                  kde.kscreenlocker
                ]
              }
              export XDG_DATA_DIRS=${
                lib.makeSearchPath "share" [
                  kde.plasma-workspace
                  kde.plasma-desktop
                  kde.kactivitymanagerd
                  kde.breeze-icons
                ]
              }
              export QT_PLUGIN_PATH=${
                lib.makeSearchPath "lib/qt-6/plugins" [
                  kde.plasma5support
                  # The panel (org.kde.panel): plasmashell gives its first screen its default one.
                  kde.plasma-desktop
                ]
              }
              EOF
            '';
          };
        in
        {
          tools = qtModules ++ [
            pkgs.mesa
            # glxinfo: the render test logs and checks the GL renderer of the Xvfb display.
            pkgs.mesa-demos
            pkgs.xvfb-run
            pkgs.imagemagick
            # xgettext and msgfmt: the translation template and the settings tests' pseudo catalog.
            pkgs.gettext
            pkgs.nodejs
            pkgs.bash
            pkgs.coreutils
            pkgs.findutils
            pkgs.gnugrep
          ];
          env = {
            QML_IMPORT_PATH = lib.concatMapStringsSep ":" (p: "${p}/lib/qt-6/qml") qtModules;
            QT_PLUGIN_PATH = lib.concatMapStringsSep ":" (p: "${p}/lib/qt-6/plugins") qtModules;
            # Mesa software rendering (llvmpipe) through glvnd, independent of the host's GL stack.
            LD_LIBRARY_PATH = "${pkgs.mesa}/lib:${pkgs.libglvnd}/lib";
            LIBGL_DRIVERS_PATH = "${pkgs.mesa}/lib/dri";
            __EGL_VENDOR_LIBRARY_FILENAMES = "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json";
            __GLX_VENDOR_LIBRARY_NAME = "mesa";
            LIBGL_ALWAYS_SOFTWARE = "1";
            GALLIUM_DRIVER = "llvmpipe";
            QSG_RHI_BACKEND = "opengl";
            LANG = "C.UTF-8";
            # One fixed font set and fixed rules, so text renders identically in the dev shell, in the
            # sandbox and on CI. pkgs.makeFontsConf would also read the host's /etc/fonts/conf.d and
            # /usr/share/fonts, which choose another font or smoothing on each host.
            FONTCONFIG_FILE = "${pkgs.writeText "earthlive-fonts.conf" ''
              <?xml version="1.0"?>
              <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
              <fontconfig>
                <dir>${pkgs.dejavu_fonts}</dir>
                <cachedir prefix="xdg">fontconfig</cachedir>
                <match target="pattern">
                  <test qual="any" name="family"><string>sans serif</string></test>
                  <edit name="family" mode="assign" binding="same"><string>sans-serif</string></edit>
                </match>
                <match target="pattern">
                  <edit name="antialias" mode="append"><bool>true</bool></edit>
                  <edit name="hintstyle" mode="append"><const>hintslight</const></edit>
                  <edit name="rgba" mode="append"><const>rgb</const></edit>
                  <edit name="lcdfilter" mode="append"><const>lcddefault</const></edit>
                </match>
                <alias><family>sans-serif</family><prefer><family>DejaVu Sans</family></prefer></alias>
                <alias><family>serif</family><prefer><family>DejaVu Serif</family></prefer></alias>
                <alias><family>monospace</family><prefer><family>DejaVu Sans Mono</family></prefer></alias>
              </fontconfig>
            ''}";
            # The hosts for tools/plasma-host.sh (docs/development.md "Plasma hosts").
            EARTHLIVE_PLASMA_HOST = "${plasmaHost}";
            # KI18n's QML library, preloaded by the UI test scripts so it starts on the main thread as
            # in plasmashell and kscreenlocker_greet, which link it (docs/development.md "Settings page").
            EARTHLIVE_KI18N_QML_LIBRARY = "${kde.ki18n}/lib/libKF6I18nQml.so.6";
            # A glibc locale archive with de_DE.UTF-8 only, for the settings tests' translation pass:
            # gettext, which KI18n uses, translates only under a locale that setlocale() accepts.
            EARTHLIVE_TEST_LOCALE_ARCHIVE = "${
              pkgs.glibcLocales.override {
                allLocales = false;
                locales = [ "de_DE.UTF-8/UTF-8" ];
              }
            }/lib/locale/locale-archive";
          };
        };
    in
    {
      packages = forAllSystems (pkgs: {
        default = pkgs.stdenvNoCC.mkDerivation {
          pname = "earthlive";
          version = metadata.KPlugin.Version;
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./package
              ./shaders
              ./tools
            ];
          };
          nativeBuildInputs = [ pkgs.kdePackages.qtshadertools ];
          env.LANG = "C.UTF-8";
          dontWrapQtApps = true;
          dontConfigure = true;
          buildPhase = ''
            runHook preBuild
            patchShebangs tools
            tools/build.sh
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            mkdir -p "$out/share/plasma/wallpapers"
            cp -r build/package "$out/share/plasma/wallpapers/${pluginId}"
            runHook postInstall
          '';
          meta = {
            description = "Earth Live wallpaper plugin for KDE Plasma 6";
            homepage = metadata.KPlugin.Website;
            license = lib.licenses.mit;
            platforms = systems;
          };
        };

        # The release tarball (installable with kpackagetool6) and its SHA-256,
        # built from the default package and checked by installing it.
        release =
          let
            plugin = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
            pluginDir = "${plugin}/share/plasma/wallpapers/${pluginId}";
            gate = gateFor pkgs;
          in
          pkgs.stdenvNoCC.mkDerivation {
            pname = "${pluginId}-release";
            version = plugin.version;
            src = lib.fileset.toSource {
              root = ./.;
              fileset = lib.fileset.unions [
                ./LICENSE
                ./CREDITS.md
                ./tools/release-tarball.sh
                ./tools/check-release-tarball.sh
                ./tools/scratch-env.sh
              ];
            };
            nativeBuildInputs = [
              pkgs.coreutils
              pkgs.findutils
              pkgs.gnutar
              pkgs.gzip
            ];
            nativeInstallCheckInputs = gate.tools ++ [
              pkgs.gnused
              pkgs.diffutils
            ];
            # The tarball check starts no desktop.
            env = removeAttrs gate.env [ "EARTHLIVE_PLASMA_HOST" ];
            dontWrapQtApps = true;
            dontConfigure = true;
            buildPhase = ''
              runHook preBuild
              patchShebangs tools
              tools/release-tarball.sh ${pluginDir} LICENSE CREDITS.md "$out" ${plugin.version}
              runHook postBuild
            '';
            dontInstall = true;
            doInstallCheck = true;
            installCheckPhase = ''
              runHook preInstallCheck
              # kpackagetool6 picks the archive reader by MIME type; without the
              # shared-mime-info database Qt sees a .tar.gz as plain application/gzip.
              export XDG_DATA_DIRS="${pkgs.shared-mime-info}/share''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
              tools/check-release-tarball.sh "$out/${pluginId}-${plugin.version}.tar.gz" ${pluginDir}
              runHook postInstallCheck
            '';
          };

        # The detail pack: NASA's full-resolution maps as tiles, for close views, installed beside the
        # wallpaper. It downloads NASA's two pinned files and derives the tiles from them, and the water
        # of the night tiles from the exact water map of this repository, so nothing else builds it: it
        # is in no check and not used by the gate (docs/development.md "The detail pack").
        detail-pack = pkgs.stdenvNoCC.mkDerivation {
          pname = "earthlive-detail-pack";
          version = detailMetadata.KPlugin.Version;
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./tools/bc1.mjs
              ./tools/build-detail-pack.sh
              ./tools/day-picture.mjs
              ./tools/detail-pack.sh
              ./tools/detail-pack/metadata.json
              ./tools/detail-tiles.mjs
              ./tools/earth-map-sources.json
              ./tools/earth-map-sources.sh
              ./tools/sky/milkyway.mjs
              ./tools/water-map.mjs
              ./tools/water/water-2004.png
            ];
          };
          nativeBuildInputs = [
            pkgs.imagemagick
            pkgs.nodejs
          ];
          env.LANG = "C.UTF-8";
          dontConfigure = true;
          buildPhase = ''
            runHook preBuild
            patchShebangs tools
            tools/build-detail-pack.sh --no-archive --sources ${
              pkgs.linkFarm "earthlive-earth-map-sources" (
                lib.mapAttrsToList (_: source: {
                  inherit (source) name;
                  path = pkgs.fetchurl { inherit (source) url sha256; };
                }) earthMapSources
              )
            } build
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            mkdir -p "$out/share/kpackage/generic"
            cp -r build/${detailMetadata.KPlugin.Id} "$out/share/kpackage/generic/"
            runHook postInstall
          '';
          meta = {
            description = "NASA's full-resolution maps of the Earth for the Earth Live wallpaper";
            homepage = detailMetadata.KPlugin.Website;
            license = lib.licenses.publicDomain;
            platforms = systems;
          };
        };
      });

      devShells = forAllSystems (
        pkgs:
        let
          gate = gateFor pkgs;
          # The tools of tools/build-water-map.sh, the only user of the shell water-map.
          waterMapPython = pkgs.python3.withPackages (python: [
            python.numpy
            python.scipy
            python.pillow
            python.gdal
            python.numba
          ]);
        in
        {
          default = pkgs.mkShell {
            packages = gate.tools;
            env = gate.env;
          };
          # For rebuilding the exact water map by hand (docs/development.md "The exact water map"). The dev shell, the
          # gate and CI have no Python.
          water-map = pkgs.mkShellNoCC {
            packages = [
              waterMapPython
              pkgs.curl
            ];
            env = {
              LANG = "C.UTF-8";
              EARTHLIVE_WATER_MAP_PYTHON = "${waterMapPython}";
            };
          };
        }
      );

      checks = forAllSystems (
        pkgs:
        let
          gate = gateFor pkgs;
        in
        {
          gate = pkgs.stdenvNoCC.mkDerivation {
            name = "earthlive-gate";
            src = ./.;
            nativeBuildInputs = gate.tools;
            env = gate.env;
            dontWrapQtApps = true;
            dontConfigure = true;
            buildPhase = ''
              runHook preBuild
              patchShebangs tools
              set -o pipefail
              tools/verify.sh 2>&1 | tee gate.log
              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              mkdir -p "$out"
              cp gate.log "$out/gate.log"
              runHook postInstall
            '';
          };
          package = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
          release = self.packages.${pkgs.stdenv.hostPlatform.system}.release;
        }
      );
    };
}
