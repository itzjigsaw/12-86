#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE="$ROOT/.cache"
SDK_REPO="$CACHE/iOS-SDKs"
SDK_DIR="${IOS12_IOS_SDK:-$SDK_REPO/iPhoneOS12.1.2.sdk}"
SDK_COMMIT="e006ed40fc54e646622695c057bf430cc4babd57"
QEMU_DIR="$ROOT/xnu-qemu-arm64-master"
TUNNEL_DIR="$ROOT/xnu-qemu-arm64-tools-master/tcp-tunnel"
OUTPUT="$CACHE/tunnel"
LDID="$ROOT/.tools/ldid"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

for command_name in clang git; do
  command -v "$command_name" >/dev/null 2>&1 || die "Required command is missing: $command_name"
done
command -v ld64.lld >/dev/null 2>&1 || die "Install the LLVM lld package; ld64.lld is needed to link the iOS tunnel on Linux."
"$ROOT/bin/prepare-ldid.sh"
[[ -x "$LDID" ]] || die "The project-local ldid signer is missing: $LDID"
[[ -d "$TUNNEL_DIR/src" && -d "$QEMU_DIR/include" ]] || die "The Aleph TCP tunnel or QEMU source tree is missing."
grep -q 'static int send_all(' "$TUNNEL_DIR/src/main.c" ||
  die "The tools tree is missing patches/0002-tcp-tunnel-send-eagain-retry.patch (SSH EAGAIN-retry fix); run bin/download-required-files.sh or apply that patch first."

mkdir -p "$CACHE"
if [[ ! -d "$SDK_DIR" ]]; then
  if [[ "$SDK_DIR" != "$SDK_REPO/iPhoneOS12.1.2.sdk" ]]; then
    die "The requested iOS SDK directory does not exist: $SDK_DIR"
  fi
  if [[ ! -d "$SDK_REPO/.git" ]]; then
    git clone --depth 1 --filter=blob:none --sparse --branch master \
      https://github.com/xybp888/iOS-SDKs.git "$SDK_REPO"
  fi
  if [[ "$(git -C "$SDK_REPO" rev-parse HEAD)" != "$SDK_COMMIT" ]]; then
    git -C "$SDK_REPO" fetch --depth 1 origin "$SDK_COMMIT"
    git -C "$SDK_REPO" checkout --detach "$SDK_COMMIT"
  fi
  git -C "$SDK_REPO" sparse-checkout set iPhoneOS12.1.2.sdk
fi

[[ -f "$SDK_DIR/usr/include/sys/socket.h" ]] || die "The selected SDK has no iOS socket headers: $SDK_DIR"
[[ -f "$SDK_DIR/usr/lib/libSystem.tbd" ]] || die "The selected SDK has no iOS libSystem linker stub: $SDK_DIR"

if ! command -v dropbearkey >/dev/null 2>&1; then
  if command -v yay >/dev/null 2>&1; then
    yay -S --needed dropbear
  elif command -v paru >/dev/null 2>&1; then
    paru -S --needed dropbear
  else
    die "dropbearkey is missing; install the host dropbear package to create the guest SSH host key."
  fi
fi
command -v dropbearkey >/dev/null 2>&1 || die "dropbearkey is still missing after package installation."

build_dir="$(mktemp -d "$CACHE/.tcp-tunnel.XXXXXX")"
trap 'rm -rf -- "${build_dir:-}"' EXIT
mapfile -d '' sources < <(find "$TUNNEL_DIR/src" -type f -name '*.c' -print0)
(( ${#sources[@]} > 0 )) || die "No TCP tunnel source files were found."
clang --target=arm64-apple-ios12.1 \
  -isysroot "$SDK_DIR" \
  -fuse-ld=lld \
  -DOUT_OF_TREE_BUILD \
  -I"$QEMU_DIR/include" \
  -fno-stack-check -fno-stack-protector \
  "${sources[@]}" -o "$build_dir/tunnel"
"$LDID" -S"$TUNNEL_DIR/ent.xml" -Icom.apple.tunnel "$build_dir/tunnel"
file "$build_dir/tunnel" | rg -q 'Mach-O 64-bit arm64' || die "The tunnel output is not an arm64 iOS Mach-O binary."
install -m 0755 "$build_dir/tunnel" "$OUTPUT"

HOST_KEY="$CACHE/dropbear_rsa_host_key"
if [[ -s "$HOST_KEY" ]] && ! dropbearkey -y -f "$HOST_KEY" >/dev/null 2>&1; then
  rm -f -- "$HOST_KEY"
fi
if [[ ! -s "$HOST_KEY" ]]; then
  dropbearkey -t rsa -s 2048 -f "$HOST_KEY" >/dev/null
fi
dropbearkey -y -f "$HOST_KEY" >/dev/null 2>&1 || die "The generated Dropbear host key cannot be read by dropbearkey."
chmod 0600 "$HOST_KEY"

ECDSA_HOST_KEY="$CACHE/dropbear_ecdsa_host_key"
if [[ -s "$ECDSA_HOST_KEY" ]] && ! dropbearkey -y -f "$ECDSA_HOST_KEY" >/dev/null 2>&1; then
  rm -f -- "$ECDSA_HOST_KEY"
fi
if [[ ! -s "$ECDSA_HOST_KEY" ]]; then
  # Dropbear 2016.74's _buf_match_algo compares only the first 19 host-key
  # algorithms the client offers; modern OpenSSH offers 21 with ssh-rsa last,
  # so an RSA-only server never matches ("Exit before auth: No matching algo
  # hostkey"). ecdsa-sha2-nistp256 is offered at position 12, so an ECDSA key
  # makes key exchange succeed with modern clients. RSA stays for legacy ones.
  dropbearkey -t ecdsa -s 256 -f "$ECDSA_HOST_KEY" >/dev/null
fi
dropbearkey -y -f "$ECDSA_HOST_KEY" >/dev/null 2>&1 || die "The generated Dropbear ECDSA host key cannot be read by dropbearkey."
chmod 0600 "$ECDSA_HOST_KEY"

printf 'Verified iOS TCP tunnel: %s\n' "$OUTPUT"
printf 'Dropbear host keys: %s, %s\n' "$HOST_KEY" "$ECDSA_HOST_KEY"
