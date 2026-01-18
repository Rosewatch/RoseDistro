{ config, pkgs, lib, ... }:

{
  # System identification
  system.stateVersion = "24.11";
  networking.hostName = "rosewatch";

  # Raspberry Pi 4 specific settings
  raspberry-pi-nix.board = "bcm2711";

  # Boot configuration
  boot = {
    # Enable KMS/DRM for direct rendering
    kernelParams = [
      "console=tty1"
    ];

    # Minimal initrd
    initrd.availableKernelModules = [
      "usbhid"
      "usb_storage"
    ];

    # Load DRM modules
    kernelModules = [
      "vc4"
      "v3d"
    ];

    # Blacklist power-hungry modules
    blacklistedKernelModules = [
      "brcmfmac"      # WiFi
      "brcmutil"
      "bluetooth"
      "btbcm"
      "hci_uart"
    ];
  };

  # Hardware configuration
  hardware = {
    # Enable GPU acceleration
    graphics = {
      enable = true;
    };
  };

  # Minimal system packages
  environment.systemPackages = with pkgs; [
    # Custom packages
    rosewatch-app
    gpio-daemon

    # System utilities
    libgpiod
    htop
    vim

    # Graphics/DRM debugging
    libdrm
  ];

  # User configuration
  users.users.rosewatch = {
    isNormalUser = true;
    home = "/home/rosewatch";
    description = "RoseWatch Application User";
    extraGroups = [
      "video"    # DRM device access
      "input"    # Input device access
      "gpio"     # GPIO access
      "tty"      # TTY access
      "dialout"  # Serial port access
    ];
    # No password - auto-login
    initialPassword = "rosewatch";
  };

  # Create gpio group
  users.groups.gpio = {};

  # Allow rosewatch user to run without password for specific commands
  security.sudo = {
    enable = true;
    wheelNeedsPassword = true;
    extraRules = [{
      users = [ "rosewatch" ];
      commands = [
        {
          command = "/run/current-system/sw/bin/poweroff";
          options = [ "NOPASSWD" ];
        }
        {
          command = "/run/current-system/sw/bin/reboot";
          options = [ "NOPASSWD" ];
        }
      ];
    }];
  };

  # Disable unnecessary services for minimal system
  services = {
    # Disable network discovery
    avahi.enable = false;

    # Disable disk automounting
    udisks2.enable = false;

    # Disable printing
    printing.enable = false;

    # Disable sound (not needed)
    pipewire.enable = false;

    # Enable SSH for debugging (can disable in production)
    openssh = {
      enable = true;
      settings = {
        PermitRootLogin = "no";
        PasswordAuthentication = true;
      };
    };

    # Disable X11 - we use DRM directly
    xserver.enable = false;

    # Enable getty on TTY2-4 for debugging
    getty = {
      autologinUser = "rosewatch";
    };
  };

  # Enable GPIO udev rules
  services.udev.extraRules = lib.mkAfter ''
    # GPIO access for gpio group
    SUBSYSTEM=="gpio", KERNEL=="gpiochip*", GROUP="gpio", MODE="0660"
    SUBSYSTEM=="gpio", KERNEL=="gpio*", GROUP="gpio", MODE="0660"

    # DRM device access for video group
    SUBSYSTEM=="drm", GROUP="video", MODE="0660"

    # Input devices for input group
    SUBSYSTEM=="input", GROUP="input", MODE="0660"
  '';

  # Timezone
  time.timeZone = "UTC";

  # Locale
  i18n.defaultLocale = "en_US.UTF-8";

  # Nix settings
  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      auto-optimise-store = true;
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 7d";
    };
  };

  # Networking - minimal
  networking = {
    # Disable WiFi/Bluetooth
    wireless.enable = false;
    networkmanager.enable = false;

    # Static IP via DHCP on ethernet
    useDHCP = true;

    # Firewall
    firewall = {
      enable = true;
      allowedTCPPorts = [ 22 ];  # SSH only
    };
  };

  # Journald - minimize writes to SD card
  services.journald = {
    extraConfig = ''
      Storage=volatile
      RuntimeMaxUse=32M
      RuntimeMaxFileSize=8M
    '';
  };

  # Disable documentation to save space
  documentation = {
    enable = false;
    man.enable = false;
    info.enable = false;
    doc.enable = false;
    nixos.enable = false;
  };
}
