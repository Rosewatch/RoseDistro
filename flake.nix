{
  description = "RoseWatch - Custom Raspberry Pi 4 Distribution";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-24.11";

    raspberry-pi-nix = {
      url = "github:nix-community/raspberry-pi-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, raspberry-pi-nix, ... }@inputs: let
    # Build system (your Fedora machine)
    buildSystem = "x86_64-linux";

    # Target system (Raspberry Pi 4)
    targetSystem = "aarch64-linux";

    # Cross-compilation pkgs
    pkgs = import nixpkgs {
      system = buildSystem;
      crossSystem = {
        config = "aarch64-unknown-linux-gnu";
        system = targetSystem;
      };
      overlays = [ self.overlays.default ];
    };

    # Native pkgs for build tools
    pkgsNative = import nixpkgs {
      system = buildSystem;
    };

    # Target pkgs (for emulated builds)
    pkgsTarget = import nixpkgs {
      system = targetSystem;
      overlays = [ self.overlays.default ];
    };

  in {
    overlays.default = final: prev: {
      # RoseWatch application package
      rosewatch-app = final.stdenv.mkDerivation {
        pname = "rosewatch-app";
        version = "0.1.0";

        src = ./app;

        nativeBuildInputs = with final; [
          cmake
          pkg-config
        ];

        buildInputs = with final; [
          raylib
          libdrm
          mesa
          libglvnd
        ];

        cmakeFlags = [
          "-DPLATFORM=DRM"
          "-DOPENGL_VERSION=ES2"
        ];

        installPhase = ''
          mkdir -p $out/bin
          cp rosewatch $out/bin/
        '';
      };

      # GPIO daemon package
      gpio-daemon = final.stdenv.mkDerivation {
        pname = "gpio-daemon";
        version = "0.1.0";

        src = ./gpio-daemon;

        nativeBuildInputs = with final; [ pkg-config ];
        buildInputs = with final; [ libgpiod ];

        buildPhase = ''
          $CC -o gpio-daemon gpio-daemon.c $(pkg-config --cflags --libs libgpiod) -Wall -O2
        '';

        installPhase = ''
          mkdir -p $out/bin
          cp gpio-daemon $out/bin/
        '';
      };
    };

    # NixOS configuration for Raspberry Pi 4
    nixosConfigurations.rosewatch = nixpkgs.lib.nixosSystem {
      system = targetSystem;

      modules = [
        raspberry-pi-nix.nixosModules.raspberry-pi
        raspberry-pi-nix.nixosModules.sd-image

        ./configuration.nix
        ./modules/display.nix
        ./modules/rosewatch.nix
        ./modules/gpio-daemon.nix
        ./modules/power-management.nix

        {
          nixpkgs.overlays = [ self.overlays.default ];
        }
      ];

      specialArgs = {
        inherit inputs;
      };
    };

    # SD card image output
    packages.${buildSystem} = {
      # Cross-compiled SD image (requires QEMU aarch64 emulation)
      sdImage = self.nixosConfigurations.rosewatch.config.system.build.sdImage;

      # Individual packages for testing
      rosewatch-app = pkgsTarget.rosewatch-app;
      gpio-daemon = pkgsTarget.gpio-daemon;

      # Default package for `nix build`
      default = self.nixosConfigurations.rosewatch.config.system.build.sdImage;
    };

    # Development shell
    devShells.${buildSystem}.default = pkgsNative.mkShell {
      packages = with pkgsNative; [
        # For local development/testing
        cmake
        pkg-config
        raylib
        libdrm
        mesa
        libgpiod

        # Nix tools
        nixos-rebuild

        # SD card tools
        zstd
      ];

      shellHook = ''
        echo "RoseWatch Development Shell"
        echo ""
        echo "Build commands:"
        echo "  nix build .#sdImage --extra-platforms aarch64-linux"
        echo "  nix build .#rosewatch-app --extra-platforms aarch64-linux"
        echo ""
        echo "Flash to SD card:"
        echo "  zstd -d result/sd-image/*.img.zst -o rosewatch.img"
        echo "  sudo dd if=rosewatch.img of=/dev/sdX bs=4M status=progress"
      '';
    };
  };
}
