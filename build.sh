#!/usr/bin/env bash
#
# RoseDistro Build Script
#
# Builds a NixOS-based Raspberry Pi 4 SD card image for RoseWatch.
#
# Prerequisites:
#   - Nix package manager with flakes enabled
#   - QEMU aarch64 emulation (for cross-compilation)
#
# Usage:
#   ./build.sh [command]
#
# Commands:
#   image     Build SD card image (default)
#   app       Build only the rosewatch-app package
#   gpio      Build only the gpio-daemon package
#   shell     Enter development shell
#   clean     Clean build artifacts
#   flash     Flash image to SD card (requires DEVICE env var)
#   emulate   Run image in QEMU emulator
#   emu-setup Setup persistent QEMU disk from image
#   help      Show this help message
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."

    # Check for Nix
    if ! command -v nix &> /dev/null; then
        log_error "Nix is not installed. Install with:"
        echo "  sh <(curl -L https://nixos.org/nix/install) --daemon"
        exit 1
    fi

    # Check for flakes support
    if ! nix --version 2>&1 | grep -q "nix"; then
        log_error "Nix flakes may not be enabled. Add to ~/.config/nix/nix.conf:"
        echo "  experimental-features = nix-command flakes"
        exit 1
    fi

    # Check for aarch64 emulation (required for building)
    if [[ -f /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
        local status=$(cat /proc/sys/fs/binfmt_misc/qemu-aarch64 | head -1)
        if [[ "$status" == "enabled" ]]; then
            log_success "QEMU aarch64 emulation available and enabled"
        else
            log_error "QEMU aarch64 binfmt is registered but not enabled"
            log_info "Try: sudo systemctl restart systemd-binfmt"
            exit 1
        fi
    else
        log_error "QEMU aarch64 emulation is NOT configured (required for building)"
        echo ""
        log_info "To fix this, run:"
        echo "  sudo dnf install -y qemu-user-static qemu-user-binfmt"
        echo "  sudo systemctl restart systemd-binfmt"
        echo ""
        log_info "Then verify with:"
        echo "  cat /proc/sys/fs/binfmt_misc/qemu-aarch64"
        exit 1
    fi

    log_success "Prerequisites check passed"
}

# Build SD card image
build_image() {
    check_prerequisites
    log_info "Building SD card image (this may take a while)..."

    nix build .#sdImage --extra-platforms aarch64-linux --show-trace

    if [[ -L result ]]; then
        IMG_PATH=$(find result/sd-image -name "*.img.zst" 2>/dev/null | head -1)
        if [[ -n "$IMG_PATH" ]]; then
            log_success "Build complete!"
            log_info "Image location: $IMG_PATH"
            log_info "Image size: $(du -h "$IMG_PATH" | cut -f1)"
            echo ""
            log_info "To flash to SD card:"
            echo "  zstd -d $IMG_PATH -o rosewatch.img"
            echo "  sudo dd if=rosewatch.img of=/dev/sdX bs=4M status=progress"
        else
            log_success "Build complete! Check result/ directory"
        fi
    else
        log_error "Build may have failed - no result symlink found"
        exit 1
    fi
}

# Build only the app
build_app() {
    check_prerequisites
    log_info "Building rosewatch-app..."

    nix build .#rosewatch-app --extra-platforms aarch64-linux --show-trace

    if [[ -L result ]]; then
        log_success "App build complete!"
        log_info "Binary location: result/bin/rosewatch"
    fi
}

# Build only the gpio daemon
build_gpio() {
    check_prerequisites
    log_info "Building gpio-daemon..."

    nix build .#gpio-daemon --extra-platforms aarch64-linux --show-trace

    if [[ -L result ]]; then
        log_success "GPIO daemon build complete!"
        log_info "Binary location: result/bin/gpio-daemon"
    fi
}

# Enter development shell
dev_shell() {
    log_info "Entering development shell..."
    nix develop
}

# Clean build artifacts
clean() {
    log_info "Cleaning build artifacts..."

    # Remove result symlinks
    rm -f result result-*

    # Remove any decompressed images
    rm -f *.img

    # Remove QEMU disk images
    rm -f "$QEMU_IMG" rosewatch-raw.img

    log_success "Clean complete"
}

# Flash image to SD card
flash() {
    if [[ -z "${DEVICE:-}" ]]; then
        log_error "DEVICE environment variable not set"
        log_info "Usage: DEVICE=/dev/sdX ./build.sh flash"
        exit 1
    fi

    if [[ ! -b "$DEVICE" ]]; then
        log_error "Device $DEVICE does not exist or is not a block device"
        exit 1
    fi

    # Find the image
    IMG_ZST=$(find result/sd-image -name "*.img.zst" 2>/dev/null | head -1)
    if [[ -z "$IMG_ZST" ]]; then
        log_error "No image found. Run './build.sh image' first"
        exit 1
    fi

    log_warn "This will ERASE ALL DATA on $DEVICE"
    read -p "Are you sure? (y/N) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_info "Aborted"
        exit 0
    fi

    log_info "Decompressing image..."
    zstd -d "$IMG_ZST" -o /tmp/rosewatch.img --force

    log_info "Flashing to $DEVICE..."
    sudo dd if=/tmp/rosewatch.img of="$DEVICE" bs=4M status=progress conv=fsync

    log_info "Syncing..."
    sync

    rm -f /tmp/rosewatch.img

    log_success "Flash complete! You can now safely remove the SD card."
}

# QEMU emulation configuration
QEMU_MEM="${QEMU_MEM:-2G}"
QEMU_CORES="${QEMU_CORES:-4}"
QEMU_IMG="qemu-rosewatch.qcow2"
QEMU_IMG_SIZE="8G"

# Check QEMU prerequisites
check_qemu() {
    if ! command -v qemu-system-aarch64 &> /dev/null; then
        log_error "qemu-system-aarch64 not found"
        log_info "Install with: sudo dnf install qemu-system-aarch64"
        exit 1
    fi

    if ! command -v qemu-img &> /dev/null; then
        log_error "qemu-img not found"
        log_info "Install with: sudo dnf install qemu-img"
        exit 1
    fi
}

# Setup persistent QEMU disk from built image
emulate_setup() {
    check_qemu

    # Find the compressed image
    IMG_ZST=$(find result/sd-image -name "*.img.zst" 2>/dev/null | head -1)
    if [[ -z "$IMG_ZST" ]]; then
        log_error "No image found. Run './build.sh image' first"
        exit 1
    fi

    log_info "Setting up QEMU disk image..."

    # Decompress if needed
    if [[ ! -f "rosewatch-raw.img" ]] || [[ "$IMG_ZST" -nt "rosewatch-raw.img" ]]; then
        log_info "Decompressing image..."
        zstd -d "$IMG_ZST" -o rosewatch-raw.img --force
    fi

    # Convert to qcow2 for better performance and snapshots
    log_info "Converting to qcow2 format..."
    qemu-img convert -f raw -O qcow2 rosewatch-raw.img "$QEMU_IMG"

    # Resize to give more space
    log_info "Resizing disk to $QEMU_IMG_SIZE..."
    qemu-img resize "$QEMU_IMG" "$QEMU_IMG_SIZE"

    log_success "QEMU disk setup complete: $QEMU_IMG"
    log_info "Run './build.sh emulate' to start the emulator"
}

# Run QEMU emulator
emulate() {
    check_qemu

    # Check for existing qcow2 image or set it up
    if [[ ! -f "$QEMU_IMG" ]]; then
        log_warn "QEMU disk image not found, setting up..."
        emulate_setup
    fi

    # Determine display mode
    local display_opts=""
    local serial_opts=""

    if [[ "${HEADLESS:-}" == "1" ]]; then
        log_info "Running in headless mode (serial console only)"
        display_opts="-nographic"
        serial_opts="-serial mon:stdio"
    elif [[ "${VNC:-}" == "1" ]]; then
        local vnc_display="${VNC_DISPLAY:-:0}"
        log_info "Running with VNC display on $vnc_display"
        display_opts="-vnc $vnc_display"
        serial_opts="-serial mon:stdio"
    else
        log_info "Running with SDL display"
        display_opts="-display sdl,gl=on"
        serial_opts="-serial pty"
    fi

    # Network mode
    local net_opts="-netdev user,id=net0,hostfwd=tcp::2222-:22 -device virtio-net-pci,netdev=net0"

    log_info "Starting QEMU emulator..."
    log_info "  Memory: $QEMU_MEM"
    log_info "  CPUs: $QEMU_CORES"
    log_info "  SSH: localhost:2222"
    echo ""
    log_info "Press Ctrl+A X to exit QEMU (in serial mode)"
    log_info "Or close the window (in SDL mode)"
    echo ""

    # Run QEMU with aarch64 virt machine
    # Note: We use 'virt' machine as Pi 4 (bcm2711) isn't fully supported in QEMU
    # The virt machine provides good compatibility for testing NixOS
    qemu-system-aarch64 \
        -machine virt,gic-version=3 \
        -cpu cortex-a72 \
        -m "$QEMU_MEM" \
        -smp "$QEMU_CORES" \
        -drive file="$QEMU_IMG",format=qcow2,if=virtio \
        -bios /usr/share/edk2/aarch64/QEMU_EFI.fd \
        $net_opts \
        $display_opts \
        $serial_opts \
        -device virtio-keyboard-pci \
        -device virtio-mouse-pci \
        -device virtio-gpu-pci \
        -usb \
        -device usb-tablet \
        "${@}"
}

# Run QEMU with snapshot (no persistent changes)
emulate_snapshot() {
    log_info "Running in snapshot mode (changes will not be saved)"
    emulate -snapshot "$@"
}

# Show help
show_help() {
    cat << EOF
RoseDistro Build Script

Usage: ./build.sh [command]

Commands:
  image        Build SD card image (default)
  app          Build only the rosewatch-app package
  gpio         Build only the gpio-daemon package
  shell        Enter development shell
  clean        Clean build artifacts
  flash        Flash image to SD card (requires DEVICE env var)
  emulate      Run image in QEMU emulator (SDL display)
  emu-setup    Setup/refresh persistent QEMU disk from image
  emu-snapshot Run QEMU without saving changes
  help         Show this help message

Examples:
  ./build.sh                        # Build SD card image
  ./build.sh app                    # Build just the app
  ./build.sh shell                  # Enter dev shell
  DEVICE=/dev/sdb ./build.sh flash  # Flash to SD card
  ./build.sh emulate                # Run in QEMU with SDL display
  HEADLESS=1 ./build.sh emulate     # Run headless (serial console)
  VNC=1 ./build.sh emulate          # Run with VNC display

QEMU Environment Variables:
  QEMU_MEM=2G       Memory allocation (default: 2G)
  QEMU_CORES=4      Number of CPU cores (default: 4)
  HEADLESS=1        Run without display (serial console)
  VNC=1             Use VNC display instead of SDL
  VNC_DISPLAY=:0    VNC display number (default: :0)

QEMU Notes:
  - SSH is forwarded to localhost:2222
  - Uses 'virt' machine (Pi 4 not fully supported in QEMU)
  - Exit with Ctrl+A X (serial) or close window (SDL)

Prerequisites (one-time setup on Fedora):
  1. Install Nix:
     sh <(curl -L https://nixos.org/nix/install) --daemon

  2. Enable flakes (add to ~/.config/nix/nix.conf):
     mkdir -p ~/.config/nix
     echo "experimental-features = nix-command flakes" >> ~/.config/nix/nix.conf
     echo "extra-platforms = aarch64-linux" >> ~/.config/nix/nix.conf

  3. Install QEMU for aarch64 emulation (REQUIRED for building):
     sudo dnf install -y qemu-user-static qemu-user-binfmt qemu-system-aarch64 edk2-aarch64
     sudo systemctl restart systemd-binfmt

  4. Verify binfmt is working:
     cat /proc/sys/fs/binfmt_misc/qemu-aarch64
     # Should show "enabled" on first line

EOF
}

# Main entry point
main() {
    local cmd="${1:-image}"

    case "$cmd" in
        image)
            build_image
            ;;
        app)
            build_app
            ;;
        gpio)
            build_gpio
            ;;
        shell)
            dev_shell
            ;;
        clean)
            clean
            ;;
        flash)
            flash
            ;;
        emulate|emu|run)
            shift || true
            emulate "$@"
            ;;
        emu-setup|emulate-setup)
            emulate_setup
            ;;
        emu-snapshot|snapshot)
            shift || true
            emulate_snapshot "$@"
            ;;
        help|--help|-h)
            show_help
            ;;
        *)
            log_error "Unknown command: $cmd"
            show_help
            exit 1
            ;;
    esac
}

main "$@"
