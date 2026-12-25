#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
FW="$ROOT/firmware"
TOOLS="$ROOT/xnu-qemu-arm64-tools-master"
QEMU_SRC="$ROOT/xnu-qemu-arm64-master"
XNU_SRC="$ROOT/darwin-xnu"
XNU_TAG="xnu-4903.221.2"
DRIVER="$TOOLS/aleph_bdev_drv/bin/aleph_bdev_drv.bin"
HFS_MAIN="$ROOT/hfs.main"
HFS_SEC="$ROOT/hfs.sec"
BINPACK="$ROOT/.cache/iosbinpack64-9de6d1213550dab85a0cb4f49322d9cd2fd49595"
TMP_MAIN="$ROOT/.hfs.main.prepare"
TMP_SEC="$ROOT/.hfs.sec.prepare"
WORK="$(mktemp -d /tmp/ios12-vm-prepare.XXXXXX)"
APFS_MNT="$WORK/apfs"
MAIN_MNT="$WORK/main"
DATA_MNT="$WORK/data"
APFS_PID=""
APFS_ROOT=""
SUDO_READY=0
PROMOTED=0
TEMP_CREATED=0
MAIN_PROMOTED=0

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

cleanup() {
  local status=$?
  set +e
  if (( SUDO_READY )); then
    sudo -n mountpoint -q "$DATA_MNT" && sudo -n umount "$DATA_MNT"
    sudo -n mountpoint -q "$MAIN_MNT" && sudo -n umount "$MAIN_MNT"
    sudo -n mountpoint -q "$APFS_MNT" && sudo -n umount "$APFS_MNT"
  fi
  if [[ -n "$APFS_PID" ]]; then
    sudo -n kill "$APFS_PID" 2>/dev/null
    wait "$APFS_PID" 2>/dev/null
  fi
  if (( TEMP_CREATED && ! PROMOTED )); then
    rm -f "$TMP_MAIN" "$TMP_SEC"
  fi
  if (( MAIN_PROMOTED && ! PROMOTED )); then
    rm -f "$HFS_MAIN"
  fi
  rm -rf "$WORK"
  return "$status"
}
trap cleanup EXIT

[[ "$EUID" -ne 0 ]] || die "Run this script as your normal user; it calls sudo only for package and disk operations."
"$ROOT/bin/download-required-files.sh"
[[ -f "$ROOT/downloads/iPhone_5.5_12.1_16B92_Restore.ipsw" ]] || die "Required IPSW is missing from $ROOT/downloads."
[[ -d "$TOOLS/aleph_bdev_drv" && -d "$QEMU_SRC" ]] || die "The Aleph source folders are missing from $ROOT."

for path in "$HFS_MAIN" "$HFS_SEC" "$TMP_MAIN" "$TMP_SEC"; do
  [[ ! -e "$path" ]] || die "Refusing to overwrite existing file: $path"
done

available_bytes="$(df -B1 --output=avail "$ROOT" | awk 'NR == 2 { print $1 }')"
minimum_bytes=$((15 * 1024 * 1024 * 1024))
(( available_bytes >= minimum_bytes )) || die "At least 15 GiB free space is required; run df -h $ROOT to check."

if ! command -v yay >/dev/null 2>&1 && ! command -v paru >/dev/null 2>&1; then
  die "Install yay or paru first so the script can install the AUR build tools."
fi

say "Installing the AArch64 compiler and filesystem tools"
if command -v yay >/dev/null 2>&1; then
  yay -S --needed aarch64-none-elf-gcc-bin apfs-fuse-git hfsprogs rsync
else
  paru -S --needed aarch64-none-elf-gcc-bin apfs-fuse-git hfsprogs rsync
fi

for command_name in aarch64-none-elf-gcc aarch64-none-elf-objcopy apfs-fuse mkfs.hfsplus llvm-nm rsync qemu-img; do
  command -v "$command_name" >/dev/null 2>&1 || die "Required command is still missing after package installation: $command_name"
done
"$ROOT/bin/prepare-ldid.sh"
LDID_BIN="$ROOT/.tools/ldid"
[[ -x "$LDID_BIN" ]] || die "Project-local ldid is missing; run ./bin/prepare-ldid.sh."

say "Preparing iOS 12.1 firmware files"
if [[ ! -s "$FW/kernelcache.release.n66.out" || ! -s "$FW/DeviceTree.n66ap.im4p.out" || ! -s "$FW/048-31952-103.raw" ]]; then
  python3 "$ROOT/bin/prepare_firmware.py"
fi

say "Preparing the guide's iOS userland tools"
"$ROOT/bin/prepare-iosbinpack.sh"
[[ -x "$BINPACK/bin/bash" ]] || die "The guide's bash executable was not prepared."
SSH_READY=0
if "$ROOT/bin/prepare-tcp-tunnel.sh"; then
  SSH_READY=1
else
  say "SSH tunnel preparation did not complete; the serial Bash shell will still be installed."
fi

if [[ ! -d "$XNU_SRC/.git" ]]; then
  [[ ! -e "$XNU_SRC" ]] || die "$XNU_SRC exists but is not a Git checkout; move it aside and rerun."
  say "Getting Apple's XNU headers for iOS 12.1 ($XNU_TAG)"
  git clone --depth 1 --branch "$XNU_TAG" https://github.com/apple/darwin-xnu.git "$XNU_SRC"
else
  current_tag="$(git -C "$XNU_SRC" describe --tags --exact-match 2>/dev/null || true)"
  [[ "$current_tag" == "$XNU_TAG" ]] || die "$XNU_SRC is not checked out at $XNU_TAG."
fi

say "Building the Aleph block-device driver"
llvm-nm "$FW/kernelcache.release.n66.out" > "$ROOT/symbols.nm"
XNU_SOURCES="$XNU_SRC" \
KERNEL_SYMBOLS_FILE="$ROOT/symbols.nm" \
QEMU_DIR="$QEMU_SRC" \
NUM_BLOCK_DEVS=2 \
make -C "$TOOLS/aleph_bdev_drv"
[[ -s "$DRIVER" ]] || die "The driver build finished without creating $DRIVER."

say "Checking HFS+ support"
sudo -v
SUDO_READY=1
sudo modprobe hfsplus || die "This Linux kernel could not load its hfsplus filesystem driver."
grep -q 'hfsplus' /proc/filesystems || die "The Linux kernel does not expose hfsplus filesystem support."

mkdir -p "$APFS_MNT" "$MAIN_MNT" "$DATA_MNT"
say "Mounting the IPSW APFS system volume read-only"
sudo apfs-fuse -v 0 "$FW/048-31952-103.raw" "$APFS_MNT" >"$WORK/apfs-fuse.log" 2>&1 &
APFS_PID=$!
for _ in {1..80}; do
  sudo -n mountpoint -q "$APFS_MNT" && break
  if ! ps -p "$APFS_PID" -o pid= >/dev/null 2>&1; then
    cat "$WORK/apfs-fuse.log" >&2
    die "apfs-fuse exited before mounting the system image."
  fi
  sleep 0.25
done
sudo -n mountpoint -q "$APFS_MNT" || {
  cat "$WORK/apfs-fuse.log" >&2
  die "Timed out waiting for the APFS mount."
}

for candidate in "$APFS_MNT" "$APFS_MNT/root"; do
  candidate_cache="$candidate/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64"
  if sudo -n test -f "$candidate_cache"; then
    APFS_ROOT="$candidate"
    DYLD_CACHE="$candidate_cache"
    break
  fi
done
if [[ -z "$APFS_ROOT" ]]; then
  printf 'Could not read the expected dyld cache. APFS mount contents:\n' >&2
  sudo -n find "$APFS_MNT" -maxdepth 3 -mindepth 1 -print 2>/dev/null | sed -n '1,80p' >&2
  die "Could not find the iOS filesystem root in the APFS mount."
fi
sudo -n test -d "$APFS_ROOT/private/var" || die "The APFS system volume has no private/var directory to move to the second disk."

say "Creating two fresh 6 GiB HFS+ disk images"
TEMP_CREATED=1
truncate -s 6G "$TMP_MAIN"
truncate -s 6G "$TMP_SEC"
sudo mkfs.hfsplus -v PeaceB16B92 "$TMP_MAIN"
sudo mkfs.hfsplus -v PeaceB16B92Var "$TMP_SEC"
sudo mount -t hfsplus -o loop,rw "$TMP_MAIN" "$MAIN_MNT"
sudo mount -t hfsplus -o loop,rw "$TMP_SEC" "$DATA_MNT"

say "Copying iOS system files and separating /private/var"
# Linux's hfsplus driver cannot store the macOS extended attributes exposed by
# apfs-fuse (including com.apple.decmpfs). Preserve ACLs, file data, and Unix
# metadata, but don't ask rsync to reproduce xattrs on the HFS+ destination.
sudo rsync -aHAS --numeric-ids -- "$APFS_ROOT/" "$MAIN_MNT/"
sudo rsync -aHAS --numeric-ids -- "$APFS_ROOT/private/var/" "$DATA_MNT/"
sudo find "$MAIN_MNT/private/var" -mindepth 1 -delete
# The rsync above preserves Apple's full /private/var skeleton (db/, mobile/,
# root/, installd/, networkd/, preferences/, Keychains/, ...). These mkdirs are
# idempotent insurance for paths that skeleton may lack. M1 audit (notes/
# NOTES-M1-implementation.md §B1-B2): the only required dir Apple's skeleton
# does NOT ship is containers/Bundle/Application — the installd app-install
# target. Create it root:root 0755, matching the runtime-created containers/
# Bundle observed on real boots.
sudo mkdir -p \
  "$DATA_MNT/tmp" \
  "$DATA_MNT/run" \
  "$DATA_MNT/mobile/Library/Caches" \
  "$DATA_MNT/containers/Bundle/Application"
sudo chmod 1777 "$DATA_MNT/tmp"
sudo chown 0:0 "$DATA_MNT/run"
sudo chmod 0755 "$DATA_MNT/run"
sudo chown 501:501 \
  "$DATA_MNT/mobile" \
  "$DATA_MNT/mobile/Library" \
  "$DATA_MNT/mobile/Library/Caches"
sudo chown 0:0 \
  "$DATA_MNT/containers" \
  "$DATA_MNT/containers/Bundle" \
  "$DATA_MNT/containers/Bundle/Application"
sudo chmod 0755 \
  "$DATA_MNT/containers" \
  "$DATA_MNT/containers/Bundle" \
  "$DATA_MNT/containers/Bundle/Application"
if sudo test -L "$MAIN_MNT/tmp"; then
  TMP_TARGET="$(sudo readlink -- "$MAIN_MNT/tmp")"
  case "$TMP_TARGET" in
    /private/var/tmp|private/var/tmp) ;;
    *)
      sudo rm -f -- "$MAIN_MNT/tmp"
      sudo ln -s /private/var/tmp "$MAIN_MNT/tmp"
      ;;
  esac
elif ! sudo test -e "$MAIN_MNT/tmp"; then
  sudo ln -s /private/var/tmp "$MAIN_MNT/tmp"
fi
if sudo test -L "$MAIN_MNT/var"; then
  VAR_TARGET="$(sudo readlink -- "$MAIN_MNT/var")"
  case "$VAR_TARGET" in
    /private/var|private/var) ;;
    *)
      sudo rm -f -- "$MAIN_MNT/var"
      sudo ln -s /private/var "$MAIN_MNT/var"
      ;;
  esac
elif sudo test -d "$MAIN_MNT/var"; then
  if sudo find "$MAIN_MNT/var" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
    die "The system disk has a nonempty /var directory; refusing to replace it with the iOS /private/var symlink."
  fi
  sudo rmdir "$MAIN_MNT/var"
  sudo ln -s /private/var "$MAIN_MNT/var"
elif sudo test -e "$MAIN_MNT/var"; then
  sudo rm -f -- "$MAIN_MNT/var"
  sudo ln -s /private/var "$MAIN_MNT/var"
else
  sudo ln -s /private/var "$MAIN_MNT/var"
fi
# Some launchd jobs run before disk 1 is mounted. Keep empty fallback working
# directories under the mount point so those early chdir calls do not fail.
sudo mkdir -p \
  "$MAIN_MNT/private/var/tmp" \
  "$MAIN_MNT/private/var/run" \
  "$MAIN_MNT/private/var/mobile/Library/Caches"
sudo chmod 1777 "$MAIN_MNT/private/var/tmp"
sudo chown 0:0 "$MAIN_MNT/private/var/run"
sudo chmod 0755 "$MAIN_MNT/private/var/run"
sudo chown 501:501 \
  "$MAIN_MNT/private/var/mobile" \
  "$MAIN_MNT/private/var/mobile/Library" \
  "$MAIN_MNT/private/var/mobile/Library/Caches"
sudo mkdir -p "$MAIN_MNT/AppleInternal/Library/LaunchDaemons"

BINPACK_BYTES="$(du -sb "$BINPACK" | awk '{print $1}')"
if (( SSH_READY )); then
  BINPACK_BYTES=$((BINPACK_BYTES + $(stat -c '%s' "$ROOT/.cache/tunnel")))
fi
MAIN_FREE_BYTES="$(sudo df -B1 --output=avail "$MAIN_MNT" | awk 'NR == 2 { print $1 }')"
(( MAIN_FREE_BYTES >= BINPACK_BYTES * 2 )) || die "The prepared system image has too little free space for the guide's tools."

say "Installing the guide's interactive shell"
sudo mkdir -p "$MAIN_MNT/iosbinpack64"
sudo rsync -aH --numeric-ids -- "$BINPACK/" "$MAIN_MNT/iosbinpack64/"
sudo test -x "$MAIN_MNT/iosbinpack64/bin/bash" || die "The guest bash binary did not copy to hfs.main."
sudo test -x "$MAIN_MNT/iosbinpack64/usr/local/bin/dropbear" || die "The guest Dropbear binary did not copy to hfs.main."
if (( SSH_READY )); then
  sudo mkdir -p "$MAIN_MNT/bin" "$DATA_MNT/dropbear" "$MAIN_MNT/private/var/dropbear"
  sudo install -m 0755 "$ROOT/.cache/tunnel" "$MAIN_MNT/bin/tunnel"
  sudo install -m 0600 -o 0 -g 0 "$ROOT/.cache/dropbear_rsa_host_key" "$DATA_MNT/dropbear/dropbear_rsa_host_key"
  # Dropbear 2016.74's _buf_match_algo compares only the first 19 host-key
  # algorithms the client offers; modern OpenSSH offers 21 with ssh-rsa last,
  # so an RSA-only server never matches ("Exit before auth: No matching algo
  # hostkey"). The ECDSA key is offered at position 12 and matches modern
  # clients; the RSA key stays for legacy ones. See docs/SSH_INVESTIGATION.md §4.4.
  sudo install -m 0600 -o 0 -g 0 "$ROOT/.cache/dropbear_ecdsa_host_key" "$DATA_MNT/dropbear/dropbear_ecdsa_host_key"
  # Dropbear's RunAtLoad can start before mount_sec mounts disk1 at /private/var.
  # Keep an identical copy of the host key in the main disk's pre-mount
  # /private/var/dropbear so the first Dropbear start always finds a readable
  # key; once disk1 is mounted it shadows this fallback and the data-disk copy
  # is used thereafter. Without this, an early Dropbear exits with
  # "No hostkeys available" (launchd: "Service exited with abnormal code: 1").
  sudo install -m 0600 -o 0 -g 0 "$ROOT/.cache/dropbear_rsa_host_key" "$MAIN_MNT/private/var/dropbear/dropbear_rsa_host_key"
  sudo install -m 0600 -o 0 -g 0 "$ROOT/.cache/dropbear_ecdsa_host_key" "$MAIN_MNT/private/var/dropbear/dropbear_ecdsa_host_key"
fi
sudo tee "$MAIN_MNT/System/Library/LaunchDaemons/bash.plist" >/dev/null <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>EnablePressuredExit</key>
  <false/>
  <key>Label</key>
  <string>com.apple.bash</string>
  <key>POSIXSpawnType</key>
  <string>Interactive</string>
  <key>ProgramArguments</key>
  <array>
    <string>/iosbinpack64/bin/bash</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/iosbinpack64/usr/bin:/iosbinpack64/bin:/iosbinpack64/usr/sbin:/iosbinpack64/sbin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>/dev/console</string>
  <key>StandardInPath</key>
  <string>/dev/console</string>
  <key>StandardOutPath</key>
  <string>/dev/console</string>
  <key>Umask</key>
  <integer>0</integer>
  <key>UserName</key>
  <string>root</string>
</dict>
</plist>
PLIST
if (( SSH_READY )); then
  sudo tee "$MAIN_MNT/System/Library/LaunchDaemons/tcptunnel.plist" >/dev/null <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.apple.tcptunnel</string>
  <key>EnablePressuredExit</key>
  <false/>
  <key>EnableTransactions</key>
  <false/>
  <key>KeepAlive</key>
  <true/>
  <key>Label</key>
  <string>TcpTunnel</string>
  <key>POSIXSpawnType</key>
  <string>Interactive</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/tunnel</string>
    <string>2222:127.0.0.1:22</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>/dev/console</string>
  <key>StandardOutPath</key>
  <string>/dev/console</string>
  <key>Umask</key>
  <integer>0</integer>
  <key>UserName</key>
  <string>root</string>
</dict>
</plist>
PLIST
  sudo tee "$MAIN_MNT/System/Library/LaunchDaemons/dropbear.plist" >/dev/null <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.apple.dropbear</string>
  <key>EnablePressuredExit</key>
  <false/>
  <key>EnableTransactions</key>
  <false/>
  <key>KeepAlive</key>
  <true/>
  <key>Label</key>
  <string>Dropbear</string>
  <key>POSIXSpawnType</key>
  <string>Interactive</string>
  <key>ProgramArguments</key>
  <array>
    <string>/iosbinpack64/usr/local/bin/dropbear</string>
    <string>-r</string>
    <string>/private/var/dropbear/dropbear_rsa_host_key</string>
    <string>-r</string>
    <string>/private/var/dropbear/dropbear_ecdsa_host_key</string>
    <string>--shell</string>
    <string>/iosbinpack64/bin/bash</string>
    <string>-E</string>
    <string>-F</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>/dev/console</string>
  <key>StandardOutPath</key>
  <string>/dev/console</string>
  <key>Umask</key>
  <integer>0</integer>
  <key>UserName</key>
  <string>root</string>
</dict>
</plist>
PLIST
  sudo test -x "$MAIN_MNT/bin/tunnel" || die "The tunnel binary did not copy to hfs.main."
  sudo test -s "$DATA_MNT/dropbear/dropbear_rsa_host_key" || die "The Dropbear host key did not copy to hfs.sec."
  sudo test -s "$DATA_MNT/dropbear/dropbear_ecdsa_host_key" || die "The Dropbear ECDSA host key did not copy to hfs.sec."
fi

SEP_BINARY="$MAIN_MNT/System/Library/PrivateFrameworks/SEPProcessing.framework/SEPProcessing"
SPRINGBOARD_BINARY="$MAIN_MNT/System/Library/CoreServices/SpringBoard.app/SpringBoard"
if ! sudo test -s "$SEP_BINARY" && sudo test -s "$APFS_ROOT/System/Library/PrivateFrameworks/SEPProcessing.framework/SEPProcessing"; then
  sudo mkdir -p "$(dirname -- "$SEP_BINARY")"
  sudo rsync -aH --numeric-ids -- "$APFS_ROOT/System/Library/PrivateFrameworks/SEPProcessing.framework/" "$(dirname -- "$SEP_BINARY")/"
fi
if ! sudo test -x "$SPRINGBOARD_BINARY" && sudo test -x "$APFS_ROOT/System/Library/CoreServices/SpringBoard.app/SpringBoard"; then
  sudo mkdir -p "$(dirname -- "$SPRINGBOARD_BINARY")"
  sudo rsync -aH --numeric-ids -- "$APFS_ROOT/System/Library/CoreServices/SpringBoard.app/" "$(dirname -- "$SPRINGBOARD_BINARY")/"
fi
sudo test -s "$MAIN_MNT/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64" || die "The prepared system disk has no dyld shared cache."
sudo test -x "$MAIN_MNT/sbin/launchd" || die "The prepared system disk has no sbin/launchd."
if ! sudo test -x "$SPRINGBOARD_BINARY"; then
  say "SpringBoard is not present in this firmware image; a graphical SpringBoard session cannot start."
fi
if ! sudo test -s "$SEP_BINARY"; then
  say "SEPProcessing is not present in this firmware image; its launchd service cannot start."
fi
for required_dir in tmp run mobile/Library/Caches containers/Bundle/Application; do
  sudo test -d "$DATA_MNT/$required_dir" || die "The /private/var/$required_dir directory was not created on the data disk."
done
say "System path links and data-disk directories"
sudo ls -ld "$MAIN_MNT/tmp" "$MAIN_MNT/var" "$DATA_MNT/tmp" "$DATA_MNT/run" "$DATA_MNT/mobile/Library/Caches"
sudo chown 0:0 "$MAIN_MNT/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64"

if sudo -n test -f "$MAIN_MNT/System/Library/LaunchDaemons/com.apple.mobile.keybagd.plist"; then
  sudo rm -f "$MAIN_MNT/System/Library/LaunchDaemons/com.apple.mobile.keybagd.plist"
fi
sudo env IOS12_LDID="$LDID_BIN" python3 "$ROOT/bin/patch_ios12_launchd.py" "$MAIN_MNT/sbin/launchd"

sudo tee "$MAIN_MNT/etc/fstab" >/dev/null <<'FSTAB'
/dev/disk0 / hfs ro 0 1
/dev/disk1 /private/var hfs rw,nosuid,nodev 0 2
FSTAB
sudo tee "$MAIN_MNT/System/Library/LaunchDaemons/mount_sec.plist" >/dev/null <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.apple.mount_sec</string>
  <key>EnablePressuredExit</key>
  <false/>
  <key>EnableTransactions</key>
  <false/>
  <key>Label</key>
  <string>mount_sec</string>
  <key>POSIXSpawnType</key>
  <string>Interactive</string>
  <key>ProgramArguments</key>
  <array>
    <string>/sbin/mount</string>
    <string>/private/var</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>Umask</key>
  <integer>0</integer>
  <key>UserName</key>
  <string>root</string>
</dict>
</plist>
PLIST
# M1: pass the APFS source root so the verifier also runs the source-integrity
# audit (every IPSW path must exist on the prepared disks; catches restore-
# pipeline copy losses — roadmap risk R4).
sudo env PYTHONPATH="$ROOT/bin" python3 "$ROOT/bin/verify-ios12-guest.py" "$MAIN_MNT" "$DATA_MNT" "$SSH_READY" "$APFS_ROOT"

sudo umount "$DATA_MNT"
sudo umount "$MAIN_MNT"
sudo umount "$APFS_MNT"
APFS_PID=""
mv "$TMP_MAIN" "$HFS_MAIN"
MAIN_PROMOTED=1
mv "$TMP_SEC" "$HFS_SEC"
PROMOTED=1

say "VM preparation finished"
printf 'Driver: %s\n' "$DRIVER"
printf 'System disk: %s\n' "$HFS_MAIN"
printf 'Data disk: %s\n' "$HFS_SEC"
printf 'Start QEMU with: cd %q && ./bin/run-ios12.sh\n' "$ROOT"
printf '\nThe script keeps a backup of the original launchd beside the patched binary.\n'
printf "This follows Aleph's iOS 12.1 launchd patch; it does not add SEP, GPU, or touchscreen emulation.\n"
