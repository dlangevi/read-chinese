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
            pkgs.pkg-config
            pkgs.gcc
            pkgs.calibre
          ];

          # nixpkgs only exposes the webkit2gtk-4.1 pkg-config name; Wails
          # defaults to looking for the older webkit2gtk-4.0 one, so `dev`
          # and `build` need the webkit2_41 build tag every time.
          shellHook = ''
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
