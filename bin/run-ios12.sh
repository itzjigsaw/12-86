#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
QEMU="$ROOT/xnu-qemu-arm64-master/aarch64-softmmu/qemu-system-aarch64"
FIRMWARE="$ROOT/firmware"
DRIVER="${IOS12_BDEV_DRIVER:-$ROOT/xnu-qemu-arm64-tools-master/aleph_bdev_drv/bin/aleph_bdev_drv.bin}"
ROOT_DISK="${IOS12_ROOT_DISK:-$ROOT/hfs.main}"
DATA_DISK="${IOS12_DATA_DISK:-$ROOT/hfs.sec}"

usage() {
  cat <<USAGE
Usage: $(basename "$0") [--log[=PATH]]

Start the iOS 12.1 VM. The serial console stays interactive; --log adds a
plaintext copy of everything the guest prints to PATH (default:
logs/serial.log in the project root). The log file is truncated at each start.

Options:
  --log        Log serial console output to $ROOT/logs/serial.log
  --log=PATH   Log serial console output to PATH
  -h, --help   Show this help
USAGE
}

SERIAL_LOG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --log)
      SERIAL_LOG="$ROOT/logs/serial.log"
      ;;
    --log=*)
      SERIAL_LOG="${1#--log=}"
      if [[ -z "$SERIAL_LOG" ]]; then
        printf '%s\n' '--log requires a path (or use it without =PATH for the default).' >&2
        exit 2
      fi
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

required=(
  "$QEMU"
  "$FIRMWARE/kernelcache.release.n66.out"
  "$FIRMWARE/DeviceTree.n66ap.im4p.out"
  "$DRIVER"
  "$ROOT_DISK"
  "$DATA_DISK"
)
for path in "${required[@]}"; do
  if [[ ! -f "$path" ]]; then
    printf 'Missing required file: %s\n' "$path" >&2
    printf 'See README.md for the remaining iOS disk and driver preparation steps.\n' >&2
    exit 1
  fi
done

if pgrep -f '[q]emu-system-aarch64.*iPhone6splus-n66-s8000' >/dev/null; then
  printf 'The iOS QEMU VM is already running; refusing to check or open its disk images.\n' >&2
  exit 1
fi
for disk in "$ROOT_DISK" "$DATA_DISK"; do
  if [[ "$(stat -c '%s' "$disk")" -ne 6442450944 ]]; then
    printf 'Unexpected disk image size (expected 6 GiB): %s\n' "$disk" >&2
    exit 1
  fi
done
if ! command -v fsck.hfsplus >/dev/null 2>&1; then
  printf 'fsck.hfsplus is missing; install the hfsprogs package first.\n' >&2
  exit 1
fi
printf 'Checking the HFS+ disks after the previous guest run...\n'
sudo fsck.hfsplus -p "$ROOT_DISK"
sudo fsck.hfsplus -p "$DATA_DISK"

# M1: best-effort guest clock synchronization. The iOS 12.1 device tree has
# no RTC node, so every fresh boot starts at Jan 1 1970 (see
# notes/NOTES-M1-implementation.md §C1). Launch the one-shot SSH sync in the
# background; it is a no-op when the guest clock is already valid and never
# touches it. Results land in logs/clock-sync.log. Disable with
# IOS12_CLOCK_SYNC=0; tune the port-wait with IOS12_CLOCK_SYNC_WAIT.
if [[ "${IOS12_CLOCK_SYNC:-1}" != "0" ]]; then
  ( "$ROOT/bin/sync-guest-clock.sh" >/dev/null 2>&1 & )
fi

# serial=3 enables both serial console output (0x1) and serial keyboard input
# (0x2), so all /dev/console output (launchd, Bash, kernel printf) is emitted
# to the serial line as plaintext instead of only being drawn to the framebuffer.
QEMU_ARGS=(
  -machine "iPhone6splus-n66-s8000,kernel-filename=$FIRMWARE/kernelcache.release.n66.out,dtb-filename=$FIRMWARE/DeviceTree.n66ap.im4p.out,driver-filename=$DRIVER,qc-file-0-filename=$ROOT_DISK,qc-file-1-filename=$DATA_DISK,kern-cmd-args=debug=0x8 kextlog=0xfff cpus=1 rd=disk0 serial=3,xnu-ramfb=on"
  -cpu max
  -m 6G
  -display gtk
)

if [[ -n "$SERIAL_LOG" ]]; then
  # An explicit stdio chardev with mux=on and signal=off reproduces
  # -serial mon:stdio (interactive console, Ctrl-A C monitor toggle, Ctrl-C
  # delivered to the guest) while logfile= records every byte the guest prints
  # (plus monitor output) into SERIAL_LOG. Keystrokes are not logged.
  mkdir -p "$(dirname "$SERIAL_LOG")"
  printf 'Serial console output is also logged to: %s\n' "$SERIAL_LOG"
  exec "$QEMU" "${QEMU_ARGS[@]}" \
    -chardev "stdio,id=ios12_serial,mux=on,signal=off,logfile=$SERIAL_LOG" \
    -serial "chardev:ios12_serial" \
    -monitor "chardev:ios12_serial"
else
  exec "$QEMU" "${QEMU_ARGS[@]}" -serial mon:stdio
fi
