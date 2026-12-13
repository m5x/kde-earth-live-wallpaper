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
            kde.libplasma
            kde.kirigami
            kde.kcmutils
            kde.ksvg
            # org.kde.plasma.plasma5support and its time data engine: the system time-zone id
            # for the default place (package/contents/ui/TimeZoneSource.qml, docs/place.md).
            kde.plasma5support
          ];
        in
        {
          tools = qtModules ++ [
            pkgs.mesa
            # glxinfo: the render test logs and checks the GL renderer of the Xvfb display.
            pkgs.mesa-demos
            pkgs.xvfb-run
            pkgs.imagemagick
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
            env = gate.env;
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
      });

      devShells = forAllSystems (
        pkgs:
        let
          gate = gateFor pkgs;
        in
        {
          default = pkgs.mkShell {
            packages = gate.tools;
            env = gate.env;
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
