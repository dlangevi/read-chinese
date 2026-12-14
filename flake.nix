{
  description = "read-chinese dev environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };
        lib = pkgs.lib;

        # nixpkgs only exposes the webkit2gtk-4.1 pkg-config name; Wails
        # defaults to looking for the older webkit2gtk-4.0 one, so `dev` and
        # `build` need the webkit2_41 build tag every time. A real script on
        # PATH (rather than a shell function exported via the bash-only
        # `export -f`) so this keeps working no matter which shell the
        # devShell's interactive session ends up using.
        wails = pkgs.writeShellScriptBin "wails" ''
          case "$1" in
            dev|build)
              exec ${pkgs.wails}/bin/wails "$1" -tags webkit2_41 "''${@:2}"
              ;;
            *)
              exec ${pkgs.wails}/bin/wails "$@"
              ;;
          esac
        '';

        version = "0.1.0";

        # Fixed-output derivation of the frontend's yarn dependencies, so
        # the actual build is sandboxed/hermetic (no network) while still
        # being able to install exactly what yarn.lock pins. Bump the hash
        # via the standard fakeHash -> build -> copy "got:" dance whenever
        # yarn.lock changes.
        yarnOfflineCache = pkgs.fetchYarnDeps {
          src = ./frontend;
          hash = "sha256-zQpm//AGof+2Q6BmxoPRplFjgXrlYbEVQxwLoSOJOwA=";
        };

        frontendDist = pkgs.stdenv.mkDerivation {
          pname = "read-chinese-frontend";
          inherit version;
          src = ./frontend;

          nativeBuildInputs = [
            pkgs.nodejs_20
            (pkgs.yarn.override { nodejs = pkgs.nodejs_20; })
            pkgs.yarnConfigHook
          ];
          yarnOfflineCache = yarnOfflineCache;

          buildPhase = ''
            runHook preBuild
            yarn build-only
            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall
            cp -r dist $out
            runHook postInstall
          '';
        };

        # Builds the app via the real `wails build` pipeline (not a bare `go
        # build`), so icons/resources/the NSIS installer come out the same
        # as a normal native build. windows cross-compiles via nixpkgs'
        # mingw-w64 toolchain; everything else about the recipe is shared.
        mkReadChinese = { platform, wailsArgs, crossPkgs ? null }:
          pkgs.buildGoModule {
            pname = "read-chinese-${platform}";
            inherit version;
            src = ./.;
            vendorHash = "sha256-FADyNeWHhPmDlYrtbRN9owf3AYmYOROq9OEHgteNTLw=";
            # wails build's own go invocation wants -mod=mod (a plain build,
            # not `go mod vendor`'s stricter all-platforms consistency
            # check, which the vendor/ dir buildGoModule would otherwise
            # force via -mod=vendor fails on this Go version). proxyVendor
            # exposes the fetched modules as a local file:// GOPROXY instead
            # of materializing vendor/, which is the documented way to get
            # that behavior rather than fighting GOFLAGS by hand.
            proxyVendor = true;

            # wails build drives its own go build internally; buildGoModule
            # is only used here for its module-vendoring machinery (fetched
            # as its own sandboxed FOD keyed on vendorHash) and the custom
            # phases below replace its default build/install entirely.
            doCheck = false;

            nativeBuildInputs = [
              pkgs.go
              wails
              pkgs.pkg-config
            ]
            ++ lib.optionals (crossPkgs != null) [ crossPkgs.stdenv.cc pkgs.nsis ]
            ++ lib.optionals (crossPkgs == null) [ pkgs.webkitgtk_4_1 pkgs.glib-networking pkgs.gcc ];

            env = lib.optionalAttrs (crossPkgs != null) {
              CGO_ENABLED = "1";
            };

            # buildGoModule's own (default, un-overridden) configurePhase is
            # what sets up GOPROXY/the fetched modules from the vendorHash
            # fetch - postConfigure runs after that, not instead of it.
            #
            # GOOS/GOARCH/CC/CXX can't be set via the `env` attribute above:
            # buildGoModule itself does `args.env // { inherit (go) GOOS
            # GOARCH; ...}` (pkgs/build-support/go/module.nix), which
            # unconditionally stomps any GOOS/GOARCH we pass back to the
            # host's native linux/amd64; and crossPkgs.stdenv.cc's own
            # setup-hook (sourced as part of every nativeBuildInput's hooks,
            # which run as shell code *after* derivation attrs are turned
            # into env vars) does its own unconditional `export CC=gcc`
            # relying on PATH ordering, clobbering any CC we set via `env`
            # too - and since there's no plain "gcc" inside the mingw
            # wrapper's own bin dir (only the "x86_64-w64-mingw32-gcc"
            # prefixed name), that PATH lookup resolves back to the host's
            # native gcc. So export all four for real here instead, after
            # every setup hook has already run.
            postConfigure = ''
              rm -rf frontend/dist
              cp -r ${frontendDist} frontend/dist
              export HOME=$TMPDIR
            '' + lib.optionalString (crossPkgs != null) ''
              export GOOS=windows
              export GOARCH=amd64
              export CC="${crossPkgs.stdenv.cc}/bin/${crossPkgs.stdenv.cc.targetPrefix}gcc"
              export CXX="${crossPkgs.stdenv.cc}/bin/${crossPkgs.stdenv.cc.targetPrefix}g++"
              # Statically link the C++ runtime gojieba needs, so the
              # resulting .exe doesn't depend on mingw runtime DLLs being
              # present on the target Windows machine.
              export CGO_LDFLAGS="-static-libstdc++ -static-libgcc -static"
            '';

            buildPhase = ''
              runHook preBuild
              wails build -m -s ${wailsArgs}
              runHook postBuild
            '';

            installPhase = ''
              runHook preInstall
              mkdir -p $out
              cp -r build/bin/* $out/
              runHook postInstall
            '';
          };
      in
      {
        packages = {
          linux = mkReadChinese {
            platform = "linux";
            wailsArgs = "-tags webkit2_41 -skipbindings -nopackage";
          };
          windows = mkReadChinese {
            platform = "windows";
            wailsArgs = "-platform windows/amd64 -skipbindings -nsis";
            crossPkgs = pkgs.pkgsCross.mingwW64;
          };
          default = self.packages.${system}.linux;
        };

        devShells.default = pkgs.mkShell {
          buildInputs = [
            pkgs.nodejs_20
            (pkgs.yarn.override { nodejs = pkgs.nodejs_20; })
            pkgs.go
            wails
            pkgs.webkitgtk_4_1
            pkgs.glib-networking
            pkgs.pkg-config
            pkgs.gcc
            pkgs.calibre
          ];

          # WebKitGTK does its own HTTPS requests (e.g. <img src="https://...">)
          # through GIO's TLS backend, which lives in glib-networking rather
          # than webkitgtk itself. Without GIO_EXTRA_MODULES pointing at it,
          # those requests fail with "TLS support is not available" even
          # though our Go backend's own HTTPS calls (which use Go's own TLS
          # stack) work fine.
          shellHook = ''
            export GIO_EXTRA_MODULES="${pkgs.glib-networking}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}"
          '';
        };
      });
}
