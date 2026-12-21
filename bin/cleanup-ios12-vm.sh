#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
QEMU_SRC="$ROOT/xnu-qemu-arm64-master"
DRIVER_DIR="$ROOT/xnu-qemu-arm64-tools-master/aleph_bdev_drv"
MODE="${1:---dry-run}"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

case "$MODE" in
  --dry-run) ;;
  --apply) ;;
  *) die "Usage: $0 [--dry-run|--apply]" ;;
esac
[[ "$#" -le 1 ]] || die "Usage: $0 [--dry-run|--apply]"
[[ -d "$ROOT/xnu-qemu-arm64-master" ]] || die "This does not look like the 12*86 project directory: $ROOT"
[[ "$ROOT" != "/" && "$ROOT" != "/home/jigsaw" ]] || die "Refusing to clean an unexpected project root: $ROOT"

remove_paths=(
  "$ROOT/firmware"
  "$ROOT/hfs.main"
  "$ROOT/hfs.sec"
  "$ROOT/.hfs.main.prepare"
  "$ROOT/.hfs.sec.prepare"
  "$ROOT/symbols.nm"
  "$ROOT/.cache"
  "$ROOT/xnu-qemu-arm64-master.zip"
  "$ROOT/xnu-qemu-arm64-tools-master.zip"
)

printf '12*86 cleanup (%s)\n' "$MODE"
printf 'Project root: %s\n' "$ROOT"
printf '\nGenerated items selected for removal:\n'
for path in "${remove_paths[@]}"; do
  if [[ -e "$path" || -L "$path" ]]; then
    du -sh -- "$path" 2>/dev/null || printf 'present\t%s\n' "$path"
  fi
done
printf '%s\n' "$DRIVER_DIR/kernel.ld"
printf '%s\n' "$DRIVER_DIR/bin/aleph_bdev_drv.elf"
printf '%s\n' "$DRIVER_DIR/bin/aleph_bdev_drv.bin"
printf '%s\n' "$QEMU_SRC/aarch64-softmmu and QEMU configured build outputs"
printf '%s\n' "Python __pycache__ directories under $ROOT"
printf '\nPreserved: the IPSW, source directories and their local source edits, project scripts, README, and .tools/ldid.\n'

if [[ "$MODE" == "--dry-run" ]]; then
  printf '\nDry run only. Pass --apply after the VM is shut down and disks are unmounted.\n'
  exit 0
fi

for command_name in pgrep findmnt losetup make; do
  command -v "$command_name" >/dev/null 2>&1 || die "Cannot safely apply cleanup because $command_name is missing."
done

if pgrep -f '[q]emu-system-aarch64.*iPhone6splus-n66-s8000' >/dev/null; then
  die "The 12*86 QEMU machine is running. Stop it from the QEMU monitor before cleanup."
fi
if pgrep -f '[p]repare-ios12-vm[.]sh|[p]atch-ios12-vm[.]sh|[b]uild-qemu[.]sh|[p]repare_firmware[.]py|[d]ownload-required-files[.]sh' >/dev/null; then
  die "A 12*86 preparation or build script is running. Let it finish before cleanup."
fi

for disk in "$ROOT/hfs.main" "$ROOT/hfs.sec"; do
  [[ -e "$disk" ]] || continue
  if findmnt -rn -S "$disk" >/dev/null 2>&1; then
    die "The disk is mounted: $disk"
  fi
  while IFS= read -r loop_device; do
    [[ -n "$loop_device" ]] || continue
    if findmnt -rn -S "$loop_device" >/dev/null 2>&1; then
      die "The disk is mounted through $loop_device: $disk"
    fi
  done < <(losetup -j "$disk" 2>/dev/null | cut -d: -f1)
done

if command -v fuser >/dev/null 2>&1; then
  for disk in "$ROOT/hfs.main" "$ROOT/hfs.sec"; do
    [[ -e "$disk" ]] || continue
    if fuser -s -- "$disk"; then
      die "A process still has the disk open: $disk"
    fi
  done
fi

if [[ -f "$QEMU_SRC/Makefile" && ( -f "$QEMU_SRC/config-host.mak" || -d "$QEMU_SRC/aarch64-softmmu" ) ]]; then
  printf '\n==> Removing QEMU build products while preserving its source changes\n'
  make -C "$QEMU_SRC" distclean
fi
rm -rf -- "$QEMU_SRC/aarch64-softmmu"

printf '\n==> Removing generated Aleph block driver products\n'
rm -f -- \
  "$DRIVER_DIR/kernel.ld" \
  "$DRIVER_DIR/bin/aleph_bdev_drv.elf" \
  "$DRIVER_DIR/bin/aleph_bdev_drv.bin"
rmdir -- "$DRIVER_DIR/bin" 2>/dev/null || true

printf '\n==> Removing generated firmware, guest disks, caches, and archives\n'
for path in "${remove_paths[@]}"; do
  case "$path" in
    "$ROOT"/*) rm -rf -- "$path" ;;
    *) die "Refusing to remove a path outside the project: $path" ;;
  esac
done

while IFS= read -r -d '' cache_dir; do
  rm -rf -- "$cache_dir"
done < <(find "$ROOT" -type d -name __pycache__ -prune -print0)

printf '\nCleanup complete. The IPSW and source trees were preserved. Run README.md setup steps to rebuild the VM.\n'
