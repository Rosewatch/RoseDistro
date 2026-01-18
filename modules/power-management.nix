{ config, pkgs, lib, ... }:

{
  # Power Management Configuration
  # Optimized for battery operation with target <2W idle consumption
  #
  # Power Consumption Targets:
  # | State               | Target | Method                            |
  # |---------------------|--------|-----------------------------------|
  # | Idle (render off)   | <1.5W  | CPU powersave, display blanked    |
  # | Active rendering    | <2.5W  | Reduced GPU/CPU freq              |
  # | Sleep (future)      | <0.5W  | Suspend-to-RAM                    |

  # CPU power management
  powerManagement = {
    enable = true;
    # Use powersave governor by default
    cpuFreqGovernor = "powersave";
  };

  # Kernel parameters for power saving
  boot.kernelParams = lib.mkAfter [
    # USB power management
    "usbcore.autosuspend=1"
  ];

  # Blacklist power-hungry kernel modules
  boot.blacklistedKernelModules = lib.mkAfter [
    # WiFi
    "brcmfmac"
    "brcmutil"
    "cfg80211"

    # Bluetooth
    "bluetooth"
    "btbcm"
    "btintel"
    "btrtl"
    "btusb"
    "hci_uart"

    # Audio (not used)
    "snd_bcm2835"
    "snd_soc_hdmi_codec"
  ];

  # USB autosuspend configuration
  services.udev.extraRules = lib.mkAfter ''
    # Enable USB autosuspend for all devices
    ACTION=="add", SUBSYSTEM=="usb", ATTR{power/control}="auto"
    ACTION=="add", SUBSYSTEM=="usb", ATTR{power/autosuspend_delay_ms}="1000"

    # Disable USB autosuspend for HID devices (keyboard/mouse if connected)
    ACTION=="add", SUBSYSTEM=="usb", ATTR{bInterfaceClass}=="03", ATTR{power/control}="on"
  '';

  # Power management service to apply runtime settings
  systemd.services.power-management = {
    description = "Apply Power Management Settings";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-settle.service" ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      # Set CPU governor to powersave
      for cpu in /sys/devices/system/cpu/cpu[0-3]; do
        if [ -f "$cpu/cpufreq/scaling_governor" ]; then
          echo "powersave" > "$cpu/cpufreq/scaling_governor" 2>/dev/null || true
        fi
        # Set max frequency to 1000MHz
        if [ -f "$cpu/cpufreq/scaling_max_freq" ]; then
          echo "1000000" > "$cpu/cpufreq/scaling_max_freq" 2>/dev/null || true
        fi
      done

      # Disable turbo boost (if available)
      if [ -f /sys/devices/system/cpu/cpufreq/boost ]; then
        echo 0 > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || true
      fi

      # Turn off LEDs
      echo 0 > /sys/class/leds/ACT/brightness 2>/dev/null || true
      echo 0 > /sys/class/leds/PWR/brightness 2>/dev/null || true
      echo "none" > /sys/class/leds/ACT/trigger 2>/dev/null || true
      echo "none" > /sys/class/leds/PWR/trigger 2>/dev/null || true

      # USB autosuspend
      for usb in /sys/bus/usb/devices/*/power/control; do
        echo "auto" > "$usb" 2>/dev/null || true
      done

      echo "Power management settings applied"
    '';
  };

  # Aggressive memory management
  boot.kernel.sysctl = {
    # Reduce swappiness (less disk I/O)
    "vm.swappiness" = 10;

    # Reduce dirty page writeback (less SD card writes)
    "vm.dirty_ratio" = 20;
    "vm.dirty_background_ratio" = 5;
    "vm.dirty_expire_centisecs" = 6000;
    "vm.dirty_writeback_centisecs" = 6000;

    # Laptop mode (delays disk sync)
    "vm.laptop_mode" = 5;
  };

  # tmpfs for temporary directories (reduces SD card wear and power)
  fileSystems = {
    "/tmp" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [ "defaults" "nosuid" "nodev" "size=128M" ];
    };

    "/var/log" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [ "defaults" "nosuid" "nodev" "size=64M" ];
    };

    "/var/tmp" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [ "defaults" "nosuid" "nodev" "size=64M" ];
    };
  };
}
