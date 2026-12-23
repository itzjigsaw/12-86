#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
DOWNLOADS="$ROOT/downloads"
IPSW_NAME="iPhone_5.5_12.1_16B92_Restore.ipsw"
IPSW_URL="http://updates-http.cdn-apple.com/2018FallFCS/fullrestores/091-91479/964118EC-D4BE-11E8-BC75-A45C715A3354/iPhone_5.5_12.1_16B92_Restore.ipsw"

QEMU_DIR="$ROOT/xnu-qemu-arm64-master"
TOOLS_DIR="$ROOT/xnu-qemu-arm64-tools-master"
XNU_DIR="$ROOT/darwin-xnu"
QEMU_COMMIT="2694993f9281a8678d519704c3cd29d4c9d39415"
TOOLS_COMMIT="92fd8db223d48b57724605b1cb5d6d691f10d69d"
XNU_TAG="xnu-4903.221.2"
QEMU_PATCH="$ROOT/patches/0001-linux-guest-socket-compat.patch"
TOOLS_PATCH="$ROOT/patches/0002-tcp-tunnel-send-eagain-retry.patch"
SOURCE_STAGE=""

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [[ -n "$SOURCE_STAGE" ]]; then
    rm -rf -- "$SOURCE_STAGE"
  fi
}
trap cleanup EXIT

[[ "$EUID" -ne 0 ]] || die "Run this script as your normal user."
mkdir -p "$DOWNLOADS"

printf '==> Ensuring the project-local code-signing helper is available\n'
"$ROOT/bin/prepare-ldid.sh"

IPSW_PATH="$DOWNLOADS/$IPSW_NAME"
LEGACY_IPSW="$ROOT/$IPSW_NAME"
if [[ ! -s "$IPSW_PATH" && -s "$LEGACY_IPSW" ]]; then
  printf '==> Moving the existing IPSW into %s\n' "$DOWNLOADS"
  mv -- "$LEGACY_IPSW" "$IPSW_PATH"
fi

if [[ ! -s "$IPSW_PATH" ]]; then
  command -v curl >/dev/null 2>&1 || die "curl is required to download the IPSW."
  partial="$IPSW_PATH.part"
  printf '==> Downloading the iOS 12.1 IPSW into %s\n' "$DOWNLOADS"
  curl --fail --location --retry 5 --retry-delay 2 --continue-at - \
    --output "$partial" "$IPSW_URL"
  [[ -s "$partial" ]] || die "The IPSW download did not produce a non-empty file."
  python3 - "$partial" <<'PY'
import sys
import zipfile

path = sys.argv[1]
required = {
    "kernelcache.release.n66",
    "Firmware/all_flash/DeviceTree.n66ap.im4p",
    "048-32651-104.dmg",
    "048-31952-103.dmg",
}
try:
    with zipfile.ZipFile(path) as archive:
        missing = sorted(required.difference(archive.namelist()))
except (OSError, zipfile.BadZipFile) as error:
    raise SystemExit(f"Downloaded file is not a readable IPSW ZIP archive: {error}")
if missing:
    raise SystemExit("Downloaded IPSW is missing required files: " + ", ".join(missing))
PY
  mv -- "$partial" "$IPSW_PATH"
else
  printf '==> IPSW already present: %s\n' "$IPSW_PATH"
fi

need_qemu=0
need_tools=0
need_xnu=0
if [[ -e "$QEMU_DIR" ]]; then
  [[ -d "$QEMU_DIR" && -x "$QEMU_DIR/configure" ]] || die "QEMU source path exists but is incomplete: $QEMU_DIR"
  printf '==> Keeping existing QEMU source tree: %s\n' "$QEMU_DIR"
else
  need_qemu=1
fi
if [[ -e "$TOOLS_DIR" ]]; then
  [[ -d "$TOOLS_DIR/aleph_bdev_drv" && -f "$TOOLS_DIR/aleph_bdev_drv/Makefile" ]] ||
    die "Aleph tools source path exists but is incomplete: $TOOLS_DIR"
  [[ -s "$TOOLS_PATCH" ]] || die "The tracked tools patch is missing: $TOOLS_PATCH"
  if git -C "$TOOLS_DIR" apply --reverse --check "$TOOLS_PATCH" 2>/dev/null; then
    printf '==> Keeping existing Aleph tools source tree: %s\n' "$TOOLS_DIR"
  else
    printf '==> Applying TCP tunnel patch to existing Aleph tools source tree\n'
    git -C "$TOOLS_DIR" apply "$TOOLS_PATCH" ||
      die "Could not apply $TOOLS_PATCH to $TOOLS_DIR; the tree may have local changes."
  fi
else
  need_tools=1
fi
if [[ -e "$XNU_DIR" ]]; then
  [[ -d "$XNU_DIR/.git" ]] || die "XNU source path exists but is not a Git checkout: $XNU_DIR"
  current_xnu_tag="$(git -C "$XNU_DIR" describe --tags --exact-match 2>/dev/null || true)"
  [[ "$current_xnu_tag" == "$XNU_TAG" ]] || die "$XNU_DIR is not checked out at $XNU_TAG."
  printf '==> Keeping XNU source at %s\n' "$XNU_TAG"
else
  need_xnu=1
fi

if (( need_qemu || need_tools || need_xnu )); then
  command -v git >/dev/null 2>&1 || die "git is required to fetch missing source trees."
  SOURCE_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/12x86-sources.XXXXXX")"
  if (( need_qemu )); then
    [[ -s "$QEMU_PATCH" ]] || die "The tracked QEMU patch is missing: $QEMU_PATCH"
    printf '==> Fetching pinned Aleph QEMU source\n'
    git init -q "$SOURCE_STAGE/qemu"
    git -C "$SOURCE_STAGE/qemu" remote add origin https://github.com/alephsecurity/xnu-qemu-arm64.git
    git -C "$SOURCE_STAGE/qemu" fetch --depth 1 origin "$QEMU_COMMIT"
    git -C "$SOURCE_STAGE/qemu" checkout --detach FETCH_HEAD
    git -C "$SOURCE_STAGE/qemu" apply "$QEMU_PATCH"
  fi
  if (( need_tools )); then
    [[ -s "$TOOLS_PATCH" ]] || die "The tracked tools patch is missing: $TOOLS_PATCH"
    printf '==> Fetching pinned Aleph QEMU tools source\n'
    git init -q "$SOURCE_STAGE/tools"
    git -C "$SOURCE_STAGE/tools" remote add origin https://github.com/alephsecurity/xnu-qemu-arm64-tools.git
    git -C "$SOURCE_STAGE/tools" fetch --depth 1 origin "$TOOLS_COMMIT"
    git -C "$SOURCE_STAGE/tools" checkout --detach FETCH_HEAD
    git -C "$SOURCE_STAGE/tools" apply "$TOOLS_PATCH"
  fi
  if (( need_xnu )); then
    printf '==> Fetching Apple XNU headers at %s\n' "$XNU_TAG"
    git init -q "$SOURCE_STAGE/xnu"
    git -C "$SOURCE_STAGE/xnu" remote add origin https://github.com/apple/darwin-xnu.git
    git -C "$SOURCE_STAGE/xnu" fetch --depth 1 origin "refs/tags/$XNU_TAG:refs/tags/$XNU_TAG"
    git -C "$SOURCE_STAGE/xnu" checkout --detach "$XNU_TAG"
  fi

  (( ! need_qemu )) || mv -- "$SOURCE_STAGE/qemu" "$QEMU_DIR"
  (( ! need_tools )) || mv -- "$SOURCE_STAGE/tools" "$TOOLS_DIR"
  (( ! need_xnu )) || mv -- "$SOURCE_STAGE/xnu" "$XNU_DIR"
fi

printf '\nRequired input and source files are ready.\n'
printf 'IPSW: %s\n' "$IPSW_PATH"
