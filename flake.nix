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
      in
      {
        devShells.default = pkgs.mkShell {
          buildInputs = [
            pkgs.nodejs_20
            (pkgs.yarn.override { nodejs = pkgs.nodejs_20; })
            pkgs.go
            pkgs.wails
            pkgs.webkitgtk_4_1
            pkgs.glib-networking
            pkgs.pkg-config
            pkgs.gcc
            pkgs.calibre
          ];

          # nixpkgs only exposes the webkit2gtk-4.1 pkg-config name; Wails
          # defaults to looking for the older webkit2gtk-4.0 one, so `dev`
          # and `build` need the webkit2_41 build tag every time.
          #
          # WebKitGTK does its own HTTPS requests (e.g. <img src="https://...">)
          # through GIO's TLS backend, which lives in glib-networking rather
          # than webkitgtk itself. Without GIO_EXTRA_MODULES pointing at it,
          # those requests fail with "TLS support is not available" even
          # though our Go backend's own HTTPS calls (which use Go's own TLS
          # stack) work fine.
          shellHook = ''
            export GIO_EXTRA_MODULES="${pkgs.glib-networking}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}"
            wails() {
              case "$1" in
                dev|build)
                  command wails "$1" -tags webkit2_41 "''${@:2}"
                  ;;
                *)
                  command wails "$@"
                  ;;
              esac
            }
            export -f wails
          '';
        };
      });
}
