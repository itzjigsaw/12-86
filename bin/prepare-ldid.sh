#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
LDID="$ROOT/.tools/ldid"
LDID_VERSION="v2.1.5-procursus8"
LDID_URL="https://github.com/ProcursusTeam/ldid/releases/download/$LDID_VERSION/ldid_linux_x86_64"
LDID_SHA256="d7d8c8b06ec913b2778e3e2e0306b5383e83fafe994a3f8acf25f4a525e2a9e9"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ "$(uname -m)" == "x86_64" ]] || die "The pinned ldid release is for x86-64 Linux."

if [[ -x "$LDID" ]]; then
  printf 'Project-local ldid is already present: %s\n' "$LDID"
  exit 0
fi

for command_name in curl sha256sum; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required to download and verify ldid."
done

mkdir -p "$(dirname -- "$LDID")"
partial="$(mktemp "$(dirname -- "$LDID")/.ldid.part.XXXXXX")"
cleanup() {
  [[ -z "$partial" ]] || rm -f -- "$partial"
}
trap cleanup EXIT

printf '==> Downloading ldid %s for x86-64 Linux\n' "$LDID_VERSION"
curl --fail --location --retry 5 --retry-delay 2 --output "$partial" "$LDID_URL"
printf '%s  %s\n' "$LDID_SHA256" "$partial" | sha256sum --check --status ||
  die "The downloaded ldid checksum did not match the pinned Procursus release."

chmod 0755 "$partial"
mv -f -- "$partial" "$LDID"
partial=""
printf 'Installed verified ldid at %s\n' "$LDID"
