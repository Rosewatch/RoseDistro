{ config, pkgs, lib, ... }:

{
  # Raspberry Pi Touch Display 2 (7" DSI, 720x1280, rotated 90 degrees)

  # Touch input calibration and device permissions
  # libinput calibration matrix for 90 degrees clockwise:
  # Original: portrait 720x1280
  # Rotated: landscape 1280x720
  # Matrix: [0 1 0 -1 0 1 0 0 1] for 90 degrees CW
  services.udev.extraRules = lib.mkAfter ''
    # Touch Display 2 calibration for 90-degree rotation
    # The ili9881 touch controller
    SUBSYSTEM=="input", ATTRS{name}=="*ili9881*", ENV{LIBINPUT_CALIBRATION_MATRIX}="0 1 0 -1 0 1"

    # Alternative matching for generic DSI touch
    SUBSYSTEM=="input", ATTRS{name}=="*DSI*", ENV{LIBINPUT_CALIBRATION_MATRIX}="0 1 0 -1 0 1"
    SUBSYSTEM=="input", ATTRS{name}=="*Touch*", ENV{LIBINPUT_CALIBRATION_MATRIX}="0 1 0 -1 0 1"

    # Goodix touch controller (used by some variants)
    SUBSYSTEM=="input", ATTRS{name}=="Goodix*", ENV{LIBINPUT_CALIBRATION_MATRIX}="0 1 0 -1 0 1"

    # DRM device access
    KERNEL=="card[0-9]*", SUBSYSTEM=="drm", GROUP="video", MODE="0660"
    KERNEL=="renderD*", SUBSYSTEM=="drm", GROUP="video", MODE="0660"

    # Framebuffer access
    KERNEL=="fb[0-9]*", GROUP="video", MODE="0660"
  '';

  # Console configuration for rotated display
  boot.kernelParams = lib.mkAfter [
    # Framebuffer console rotation (1 = 90 degrees CW)
    "fbcon=rotate:1"
    # DSI display mode
    "video=DSI-1:720x1280@60"
  ];

  # Environment variables for DRM applications
  environment.variables = {
    # Default DRM device
    DRM_DEVICE = "/dev/dri/card0";
    # Force Mesa to use V3D
    MESA_LOADER_DRIVER_OVERRIDE = "v3d";
  };

  # Kernel modules for display
  boot.kernelModules = lib.mkAfter [
    "vc4"
    "v3d"
    "drm"
  ];

  # Display power management
  # Note: Display blanking is handled by the rosewatch app via SIGUSR1
  systemd.services.display-blank-setup = {
    description = "Configure display power management";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-settle.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      # Disable console blanking (we handle this in the app)
      echo 0 > /sys/class/graphics/fb0/blank 2>/dev/null || true

      # Set console blank timeout to 0 (disabled)
      for tty in /dev/tty[1-7]; do
        ${pkgs.kbd}/bin/setterm --blank 0 --powerdown 0 > "$tty" 2>/dev/null || true
      done
    '';
  };
}
