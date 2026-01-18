{ config, pkgs, lib, ... }:

{
  # GPIO Button Daemon
  # Monitors GPIO pins for button presses and triggers actions
  #
  # GPIO Pin Assignments (active-low with internal pull-up):
  # | GPIO | Function    | Short Press          | Long Press (10s)  |
  # |------|-------------|----------------------|-------------------|
  # | 17   | Power       | Toggle render        | Shutdown          |
  # | 27   | VT App      | Switch to VT7 (app)  | -                 |
  # | 22   | VT TTY2     | Switch to TTY2       | -                 |
  # | 23   | VT TTY3     | Switch to TTY3       | -                 |
  # | 24   | VT TTY4     | Switch to TTY4       | -                 |

  systemd.services.gpio-daemon = {
    description = "GPIO Button Handler Daemon";
    documentation = [ "https://github.com/rosewatch/rosewatch" ];

    # Start early, after udev settles
    after = [
      "systemd-udev-settle.service"
      "local-fs.target"
    ];
    wantedBy = [ "multi-user.target" ];

    # Restart on failure
    restartIfChanged = true;
    stopIfChanged = true;

    serviceConfig = {
      Type = "simple";

      # Run as root for GPIO and VT access
      User = "root";
      Group = "root";

      # Main daemon
      ExecStart = "${pkgs.gpio-daemon}/bin/gpio-daemon";

      # Restart policy
      Restart = "always";
      RestartSec = "5s";

      # Kill signal
      KillSignal = "SIGTERM";
      TimeoutStopSec = "10s";

      # Environment
      Environment = [
        "ROSEWATCH_PID_FILE=/run/rosewatch.pid"
      ];

      # Resource limits
      LimitNOFILE = 1024;

      # Security - minimal hardening (needs root for VT switching)
      NoNewPrivileges = false;
      ProtectSystem = "full";
      ProtectHome = true;
      PrivateTmp = true;

      # Allow access to GPIO and console devices
      DeviceAllow = [
        "/dev/gpiochip0 rw"
        "/dev/gpiochip1 rw"
        "/dev/tty0 rw"
        "/dev/tty1 rw"
        "/dev/tty2 rw"
        "/dev/tty3 rw"
        "/dev/tty4 rw"
        "/dev/tty5 rw"
        "/dev/tty6 rw"
        "/dev/tty7 rw"
        "/dev/console rw"
      ];

      # Capabilities needed for VT switching and sending signals
      CapabilityBoundingSet = [
        "CAP_SYS_TTY_CONFIG"
        "CAP_KILL"
        "CAP_SYS_BOOT"
      ];
      AmbientCapabilities = [
        "CAP_SYS_TTY_CONFIG"
        "CAP_KILL"
        "CAP_SYS_BOOT"
      ];
    };
  };

  # Ensure GPIO device is accessible
  services.udev.extraRules = lib.mkAfter ''
    # GPIO chip access for gpio-daemon
    SUBSYSTEM=="gpio", KERNEL=="gpiochip*", MODE="0660", GROUP="gpio"

    # Also allow root access explicitly
    SUBSYSTEM=="gpio", KERNEL=="gpiochip*", TAG+="systemd"
  '';

  # Create gpio group if not exists
  users.groups.gpio = {};
}
