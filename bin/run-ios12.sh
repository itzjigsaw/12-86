#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
QEMU="$ROOT/xnu-qemu-arm64-master/aarch64-softmmu/qemu-system-aarch64"
FIRMWARE="$ROOT/firmware"
DRIVER="${IOS12_BDEV_DRIVER:-$ROOT/xnu-qemu-arm64-tools-master/aleph_bdev_drv/bin/aleph_bdev_drv.bin}"
ROOT_DISK="${IOS12_ROOT_DISK:-$ROOT/hfs.main}"
DATA_DISK="${IOS12_DATA_DISK:-$ROOT/hfs.sec}"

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

exec "$QEMU" \
  -machine "iPhone6splus-n66-s8000,kernel-filename=$FIRMWARE/kernelcache.release.n66.out,dtb-filename=$FIRMWARE/DeviceTree.n66ap.im4p.out,driver-filename=$DRIVER,qc-file-0-filename=$ROOT_DISK,qc-file-1-filename=$DATA_DISK,kern-cmd-args=debug=0x8 kextlog=0xfff cpus=1 rd=disk0 serial=2,xnu-ramfb=on" \
  -cpu max \
  -m 6G \
  -display gtk \
  -serial mon:stdio
