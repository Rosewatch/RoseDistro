{ config, pkgs, lib, ... }:

{
  # RoseWatch Application Service
  # Runs the raylib DRM application on VT7

  systemd.services.rosewatch = {
    description = "RoseWatch Display Application";
    documentation = [ "https://github.com/rosewatch/rosewatch" ];

    # Start after basic system is up
    after = [
      "systemd-udev-settle.service"
      "multi-user.target"
      "display-blank-setup.service"
    ];
    wantedBy = [ "multi-user.target" ];

    # Restart policy
    restartIfChanged = true;
    stopIfChanged = true;

    serviceConfig = {
      Type = "simple";

      # Run as rosewatch user
      User = "rosewatch";
      Group = "rosewatch";

      # Supplementary groups for device access
      SupplementaryGroups = [
        "video"
        "input"
        "tty"
      ];

      # Run on VT7
      TTYPath = "/dev/tty7";
      StandardInput = "tty";
      StandardOutput = "tty";
      StandardError = "journal";

      # TTY settings
      TTYReset = true;
      TTYVHangup = true;
      TTYVTDisallocate = true;

      # Switch to VT7 before starting
      ExecStartPre = "${pkgs.kbd}/bin/chvt 7";

      # Main application
      ExecStart = "${pkgs.rosewatch-app}/bin/rosewatch";

      # Restart on failure
      Restart = "always";
      RestartSec = "2s";

      # Kill signal - use SIGTERM for clean shutdown
      KillSignal = "SIGTERM";
      TimeoutStopSec = "10s";

      # Environment
      Environment = [
        # DRM device path
        "DRM_DEVICE=/dev/dri/card0"
        # Mesa driver
        "MESA_LOADER_DRIVER_OVERRIDE=v3d"
        # Disable vsync for lower latency (optional)
        # "vblank_mode=0"
        # XDG runtime dir
        "XDG_RUNTIME_DIR=/run/user/1000"
      ];

      # Resource limits
      LimitNOFILE = 65536;

      # Security hardening (but allow device access)
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      PrivateTmp = true;

      # Allow access to required devices
      DeviceAllow = [
        "/dev/dri/card0 rw"
        "/dev/dri/renderD128 rw"
        "/dev/fb0 rw"
        "/dev/tty7 rw"
        "/dev/input/* rw"
      ];

      # Capabilities
      CapabilityBoundingSet = "";
      AmbientCapabilities = "";
    };
  };

  # Create XDG_RUNTIME_DIR for rosewatch user
  systemd.tmpfiles.rules = [
    "d /run/user/1000 0700 rosewatch rosewatch -"
  ];

  # Add rosewatch user to required groups (if not already in configuration.nix)
  users.users.rosewatch = {
    extraGroups = lib.mkForce [
      "video"
      "input"
      "gpio"
      "tty"
      "dialout"
    ];
  };

  # Helper service to ensure VT7 is allocated
  systemd.services.vt7-allocate = {
    description = "Allocate VT7 for RoseWatch";
    before = [ "rosewatch.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      # Ensure VT7 exists and is usable
      ${pkgs.kbd}/bin/openvt -c 7 -f -- ${pkgs.coreutils}/bin/true || true
    '';
  };

  # Systemd socket to write rosewatch PID for gpio-daemon
  systemd.services.rosewatch-pid = {
    description = "Track RoseWatch PID";
    after = [ "rosewatch.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      # Wait for rosewatch to start
      sleep 2
      # Write PID to file for gpio-daemon
      PID=$(${pkgs.procps}/bin/pgrep -x rosewatch || echo "")
      if [ -n "$PID" ]; then
        echo "$PID" > /run/rosewatch.pid
        chmod 644 /run/rosewatch.pid
      fi
    '';
  };

  # Reload PID tracking when rosewatch restarts
  systemd.paths.rosewatch-pid-watcher = {
    description = "Watch for RoseWatch restarts";
    wantedBy = [ "multi-user.target" ];
    pathConfig = {
      PathChanged = "/run/systemd/units/rosewatch.service";
      Unit = "rosewatch-pid.service";
    };
  };
}
