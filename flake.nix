{
  description = "Development environment for herd";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (system: {
        clozy = (import nixpkgs { inherit system; }).callPackage ./nix/clozy.nix { };
      });

      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          # The shells `just test-cli-shells` runs the command-line tests
          # under, standing in for the sh of the platforms herd ships for.
          # busybox builds only for Linux, and its package links an applet for
          # every command into bin/, which would shadow coreutils on PATH. Only
          # the busybox binary itself goes into the shell.
          busybox-only = pkgs.runCommand "busybox-only" { } ''
            mkdir -p $out/bin
            ln -s ${pkgs.busybox}/bin/busybox $out/bin/busybox
          '';
          shells =
            with pkgs;
            [
              bash
              dash
              mksh
            ]
            ++ lib.optional stdenv.hostPlatform.isLinux busybox-only;
          # What the test suite and the release build reach for and nothing
          # else. CI uses this rather than the default shell, whose editor
          # tooling is built from source and would be rebuilt on every run.
          ci = pkgs.mkShell {
            packages =
              with pkgs;
              [
                gitMinimal
                # tools/make-archives.sh needs the options of GNU tar, and
                # the tar of macOS is not GNU tar.
                gnutar
                jujutsu
                just
                (callPackage ./nix/clozy.nix { })
              ]
              ++ shells;
          };
          # What treefmt runs, for the format check in CI. Without git,
          # treefmt also formats the files that .gitignore lists.
          fmt = pkgs.mkShell {
            packages = with pkgs; [
              gitMinimal
              just
              nixfmt
              prettier
              ruff
              shfmt
              treefmt
              uv
              zprint
            ];
          };
        in
        {
          inherit ci fmt;

          default = pkgs.mkShell {
            inputsFrom = [
              ci
              fmt
            ];
            packages = with pkgs; [
              coreutils
            ];
          };
        }
      );
    };
}
