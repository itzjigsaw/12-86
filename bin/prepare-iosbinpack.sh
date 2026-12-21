#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE="$ROOT/.cache"
COMMIT="9de6d1213550dab85a0cb4f49322d9cd2fd49595"
EXPECTED_BLOB="411452f0febf2e175a3097c92bb40f79c3c3de60"
ARCHIVE="$CACHE/iosbinpack-$COMMIT.tar"
BINPACK="$CACHE/iosbinpack64-$COMMIT"
URL="https://raw.githubusercontent.com/jakeajames/rootlessJB/$COMMIT/rootlessJB/bootstrap/tars/iosbinpack.tar"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

for command_name in curl git tar; do
  command -v "$command_name" >/dev/null 2>&1 || die "Required command is missing: $command_name"
done

mkdir -p "$CACHE"
if [[ ! -s "$ARCHIVE" ]]; then
  download="$ARCHIVE.download.$$"
  trap 'rm -f -- "${download:-}"' EXIT
  curl --fail --location --retry 3 --output "$download" "$URL"
  actual_blob="$(git hash-object "$download")"
  [[ "$actual_blob" == "$EXPECTED_BLOB" ]] || die "The downloaded iosbinpack archive did not match its pinned Git blob hash."
  mv -- "$download" "$ARCHIVE"
  trap - EXIT
fi

actual_blob="$(git hash-object "$ARCHIVE")"
[[ "$actual_blob" == "$EXPECTED_BLOB" ]] || die "The cached iosbinpack archive is corrupt; remove $ARCHIVE and rerun."

if [[ ! -x "$BINPACK/bin/bash" || ! -x "$BINPACK/usr/local/bin/dropbear" ]]; then
  stage="$(mktemp -d "$CACHE/.iosbinpack.XXXXXX")"
  trap 'rm -rf -- "${stage:-}"' EXIT
  tar --no-same-owner -xf "$ARCHIVE" -C "$stage"
  [[ -x "$stage/iosbinpack64/bin/bash" ]] || die "The archive has no executable iosbinpack64/bin/bash."
  [[ -x "$stage/iosbinpack64/usr/local/bin/dropbear" ]] || die "The archive has no executable iosbinpack64/usr/local/bin/dropbear."
  rm -rf -- "$BINPACK"
  mv -- "$stage/iosbinpack64" "$BINPACK"
  trap - EXIT
  rmdir -- "$stage"
fi

printf 'Verified iOS userland tools: %s\n' "$BINPACK"
