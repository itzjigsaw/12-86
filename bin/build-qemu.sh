#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
QEMU_SRC="$ROOT/xnu-qemu-arm64-master"
QEMU_BIN="$QEMU_SRC/aarch64-softmmu/qemu-system-aarch64"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

[[ -x "$QEMU_SRC/configure" ]] || die "QEMU source/configure is missing: $QEMU_SRC"
for command_name in make cc pkg-config python3; do
  command -v "$command_name" >/dev/null 2>&1 || die "Required build command is missing: $command_name"
done

printf '==> Configuring the Aleph QEMU fork for AArch64 software emulation\n'
(
  cd "$QEMU_SRC"
  ./configure \
    --target-list=aarch64-softmmu \
    --disable-capstone \
    --disable-pie \
    --disable-slirp \
    --disable-libnfs \
    --disable-nettle \
    --disable-werror

  jobs="${QEMU_BUILD_JOBS:-2}"
  [[ "$jobs" =~ ^[1-9][0-9]*$ ]] || die "QEMU_BUILD_JOBS must be a positive integer."
  printf '==> Building with %s job(s)\n' "$jobs"
  make -j"$jobs"
)

[[ -x "$QEMU_BIN" ]] || die "QEMU build finished without creating $QEMU_BIN"
printf 'Built QEMU binary: %s\n' "$QEMU_BIN"
