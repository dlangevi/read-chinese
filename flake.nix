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
      in
      {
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
