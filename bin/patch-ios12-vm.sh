#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="$ROOT/hfs.main"
DATA_IMAGE="$ROOT/hfs.sec"
WORK="$(mktemp -d /tmp/ios12-vm-patch.XXXXXX)"
MNT="$WORK/main"
DATA_MNT="$WORK/data"
APFS_MNT="$WORK/apfs"
MAIN_MOUNTED=0
DATA_MOUNTED=0
APFS_PID=""

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

cleanup() {
  local status=$?
  set +e
  if (( DATA_MOUNTED )); then
    sudo -n umount "$DATA_MNT"
  fi
  if (( MAIN_MOUNTED )); then
    sudo -n umount "$MNT"
  fi
  if [[ -n "$APFS_PID" ]]; then
    sudo -n mountpoint -q "$APFS_MNT" && sudo -n umount "$APFS_MNT"
    sudo -n kill "$APFS_PID" 2>/dev/null
    wait "$APFS_PID" 2>/dev/null
  fi
  rm -rf "$WORK"
  return "$status"
}
trap cleanup EXIT

[[ "$EUID" -ne 0 ]] || die "Run this script as your normal user; it calls sudo for the HFS+ mount."
[[ -f "$IMAGE" ]] || die "System disk not found: $IMAGE"
[[ -f "$DATA_IMAGE" ]] || die "Data disk not found: $DATA_IMAGE"
[[ -f "$ROOT/bin/patch_ios12_launchd.py" ]] || die "Missing bin/patch_ios12_launchd.py."
[[ -f "$ROOT/firmware/048-31952-103.raw" ]] || die "Missing firmware/048-31952-103.raw; run prepare_firmware.py first."

if pgrep -f '[q]emu-system-aarch64.*iPhone6splus-n66-s8000' >/dev/null; then
  die "Stop the iOS QEMU VM before patching hfs.main."
fi

"$ROOT/bin/prepare-ldid.sh"
LDID_BIN="$ROOT/.tools/ldid"
[[ -x "$LDID_BIN" ]] || die "Project-local ldid is missing; run ./bin/prepare-ldid.sh."

say "Verifying the guide's iOS userland tools"
"$ROOT/bin/prepare-iosbinpack.sh"
BINPACK="$ROOT/.cache/iosbinpack64-9de6d1213550dab85a0cb4f49322d9cd2fd49595"
[[ -x "$BINPACK/bin/bash" ]] || die "The guide's bash executable was not prepared."
SSH_READY=0
if "$ROOT/bin/prepare-tcp-tunnel.sh"; then
  SSH_READY=1
else
  say "SSH tunnel preparation did not complete; the serial Bash shell will still be installed."
fi

sudo -v
sudo modprobe hfsplus || die "This Linux kernel could not load its hfsplus filesystem driver."
command -v apfs-fuse >/dev/null 2>&1 || die "apfs-fuse is needed to verify and recover system files from the IPSW."
command -v rsync >/dev/null 2>&1 || die "rsync is needed to install the guide's userland tools."
mkdir -p "$MNT"
mkdir -p "$DATA_MNT"
mkdir -p "$APFS_MNT"

say "Preening both HFS+ disks after the previous guest run"
sudo fsck.hfsplus -p "$IMAGE"
sudo fsck.hfsplus -p "$DATA_IMAGE"

say "Mounting the system and data disks"
sudo mount -t hfsplus -o loop,rw "$IMAGE" "$MNT"
MAIN_MOUNTED=1
MAIN_MOUNT_OPTIONS="$(sudo findmnt -no OPTIONS --target "$MNT")"
case ",$MAIN_MOUNT_OPTIONS," in
  *,rw,*) ;;
  *) die "The system disk mounted read-only (options: $MAIN_MOUNT_OPTIONS)." ;;
esac
sudo mount -t hfsplus -o loop,rw "$DATA_IMAGE" "$DATA_MNT"
DATA_MOUNTED=1
DATA_MOUNT_OPTIONS="$(sudo findmnt -no OPTIONS --target "$DATA_MNT")"
case ",$DATA_MOUNT_OPTIONS," in
  *,rw,*) ;;
  *) die "The data disk mounted read-only (options: $DATA_MOUNT_OPTIONS). The disk repair did not make it writable." ;;
esac

BINPACK_BYTES="$(du -sb "$BINPACK" | awk '{print $1}')"
if (( SSH_READY )); then
  BINPACK_BYTES=$((BINPACK_BYTES + $(stat -c '%s' "$ROOT/.cache/tunnel")))
fi
MAIN_FREE_BYTES="$(sudo df -B1 --output=avail "$MNT" | awk 'NR == 2 { print $1 }')"
(( MAIN_FREE_BYTES >= BINPACK_BYTES * 2 )) || die "hfs.main has too little free space to install the guide's tools safely."

say "Creating launchd working directories, removing the keybag daemon, and patching launchd"
sudo mkdir -p \
  "$DATA_MNT/tmp" \
  "$DATA_MNT/run" \
  "$DATA_MNT/mobile/Library/Caches"
sudo chmod 1777 "$DATA_MNT/tmp"
sudo chown 0:0 "$DATA_MNT/run"
sudo chmod 0755 "$DATA_MNT/run"
sudo chown 501:501 \
  "$DATA_MNT/mobile" \
  "$DATA_MNT/mobile/Library" \
  "$DATA_MNT/mobile/Library/Caches"
if sudo test -L "$MNT/tmp"; then
  TMP_TARGET="$(sudo readlink -- "$MNT/tmp")"
  case "$TMP_TARGET" in
    /private/var/tmp|private/var/tmp) ;;
    *)
      sudo rm -f -- "$MNT/tmp"
      sudo ln -s /private/var/tmp "$MNT/tmp"
      ;;
  esac
elif ! sudo test -e "$MNT/tmp"; then
  sudo ln -s /private/var/tmp "$MNT/tmp"
fi
if sudo test -L "$MNT/var"; then
  VAR_TARGET="$(sudo readlink -- "$MNT/var")"
  case "$VAR_TARGET" in
    /private/var|private/var) ;;
    *)
      sudo rm -f -- "$MNT/var"
      sudo ln -s /private/var "$MNT/var"
      ;;
  esac
elif sudo test -d "$MNT/var"; then
  if sudo find "$MNT/var" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
    die "The system disk has a nonempty /var directory; refusing to replace it with the iOS /private/var symlink."
  fi
  sudo rmdir "$MNT/var"
  sudo ln -s /private/var "$MNT/var"
elif sudo test -e "$MNT/var"; then
  sudo rm -f -- "$MNT/var"
  sudo ln -s /private/var "$MNT/var"
else
  sudo ln -s /private/var "$MNT/var"
fi
# Some launchd jobs run before disk 1 is mounted. Keep empty fallback working
# directories under the mount point so those early chdir calls do not fail.
sudo mkdir -p \
  "$MNT/private/var/tmp" \
  "$MNT/private/var/run" \
  "$MNT/private/var/mobile/Library/Caches"
sudo chmod 1777 "$MNT/private/var/tmp"
sudo chown 0:0 "$MNT/private/var/run"
sudo chmod 0755 "$MNT/private/var/run"
sudo chown 501:501 \
  "$MNT/private/var/mobile" \
  "$MNT/private/var/mobile/Library" \
  "$MNT/private/var/mobile/Library/Caches"
sudo mkdir -p "$MNT/AppleInternal/Library/LaunchDaemons"
for required_dir in tmp run mobile/Library/Caches; do
  sudo test -d "$DATA_MNT/$required_dir" || die "The /private/var/$required_dir directory was not created on the data disk."
done
say "Installing the guide's interactive shell"
sudo mkdir -p "$MNT/iosbinpack64"
sudo rsync -aH --numeric-ids -- "$BINPACK/" "$MNT/iosbinpack64/"
sudo test -x "$MNT/iosbinpack64/bin/bash" || die "The guest bash binary did not copy to hfs.main."
sudo test -x "$MNT/iosbinpack64/usr/local/bin/dropbear" || die "The guest Dropbear binary did not copy to hfs.main."
if (( SSH_READY )); then
  sudo mkdir -p "$MNT/bin" "$DATA_MNT/dropbear" "$MNT/private/var/dropbear"
  sudo install -m 0755 "$ROOT/.cache/tunnel" "$MNT/bin/tunnel"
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
  sudo install -m 0600 -o 0 -g 0 "$ROOT/.cache/dropbear_rsa_host_key" "$MNT/private/var/dropbear/dropbear_rsa_host_key"
  sudo install -m 0600 -o 0 -g 0 "$ROOT/.cache/dropbear_ecdsa_host_key" "$MNT/private/var/dropbear/dropbear_ecdsa_host_key"
fi
sudo tee "$MNT/System/Library/LaunchDaemons/bash.plist" >/dev/null <<'PLIST'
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
  sudo tee "$MNT/System/Library/LaunchDaemons/tcptunnel.plist" >/dev/null <<'PLIST'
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
  sudo tee "$MNT/System/Library/LaunchDaemons/dropbear.plist" >/dev/null <<'PLIST'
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
  sudo test -x "$MNT/bin/tunnel" || die "The tunnel binary did not copy to hfs.main."
  sudo test -s "$DATA_MNT/dropbear/dropbear_rsa_host_key" || die "The Dropbear host key did not copy to hfs.sec."
  sudo test -s "$DATA_MNT/dropbear/dropbear_ecdsa_host_key" || die "The Dropbear ECDSA host key did not copy to hfs.sec."
else
  sudo rm -f "$MNT/System/Library/LaunchDaemons/tcptunnel.plist" \
    "$MNT/System/Library/LaunchDaemons/dropbear.plist"
fi

say "Checking the system files that launchd needs"
SEP_BINARY="$MNT/System/Library/PrivateFrameworks/SEPProcessing.framework/SEPProcessing"
SPRINGBOARD_BINARY="$MNT/System/Library/CoreServices/SpringBoard.app/SpringBoard"
if ! sudo test -s "$SEP_BINARY" || ! sudo test -x "$SPRINGBOARD_BINARY"; then
  say "Checking the IPSW source for system files that did not copy"
  sudo apfs-fuse -v 0 "$ROOT/firmware/048-31952-103.raw" "$APFS_MNT" >"$WORK/apfs-fuse.log" 2>&1 &
  APFS_PID=$!
  for _ in {1..80}; do
    sudo -n mountpoint -q "$APFS_MNT" && break
    if ! ps -p "$APFS_PID" -o pid= >/dev/null 2>&1; then
      cat "$WORK/apfs-fuse.log" >&2
      die "apfs-fuse exited before the missing system files could be checked."
    fi
    sleep 0.25
  done
  sudo -n mountpoint -q "$APFS_MNT" || die "Timed out waiting for the APFS firmware mount."

  APFS_ROOT=""
  for candidate in "$APFS_MNT" "$APFS_MNT/root"; do
    if sudo -n test -f "$candidate/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64"; then
      APFS_ROOT="$candidate"
      break
    fi
  done
  [[ -n "$APFS_ROOT" ]] || die "The IPSW APFS mount has no recognizable iOS system root."

  if ! sudo test -s "$SEP_BINARY" && sudo -n test -s "$APFS_ROOT/System/Library/PrivateFrameworks/SEPProcessing.framework/SEPProcessing"; then
    sudo mkdir -p "$(dirname -- "$SEP_BINARY")"
    sudo rsync -aH --numeric-ids -- "$APFS_ROOT/System/Library/PrivateFrameworks/SEPProcessing.framework/" "$(dirname -- "$SEP_BINARY")/"
  fi
  if ! sudo test -x "$SPRINGBOARD_BINARY" && sudo -n test -x "$APFS_ROOT/System/Library/CoreServices/SpringBoard.app/SpringBoard"; then
    sudo mkdir -p "$(dirname -- "$SPRINGBOARD_BINARY")"
    sudo rsync -aH --numeric-ids -- "$APFS_ROOT/System/Library/CoreServices/SpringBoard.app/" "$(dirname -- "$SPRINGBOARD_BINARY")/"
  fi
fi

sudo test -s "$MNT/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64" || die "The system disk is missing its dyld shared cache."
sudo test -x "$MNT/sbin/launchd" || die "The system disk is missing sbin/launchd."
sudo test -x "$MNT/System/Library/CoreServices/SpringBoard.app/SpringBoard" || say "SpringBoard is not available in the copied system image; this IPSW cannot reach the SpringBoard UI."
sudo test -s "$SEP_BINARY" || say "SEPProcessing is absent from both the copied system image and the APFS source; its launchd job will continue to fail."
say "System path links and data-disk directories"
sudo ls -ld "$MNT/tmp" "$MNT/var" "$DATA_MNT/tmp" "$DATA_MNT/run" "$DATA_MNT/mobile/Library/Caches"
if sudo test -f "$MNT/System/Library/LaunchDaemons/com.apple.mobile.keybagd.plist"; then
  sudo rm -f "$MNT/System/Library/LaunchDaemons/com.apple.mobile.keybagd.plist"
fi
sudo tee "$MNT/etc/fstab" >/dev/null <<'FSTAB'
/dev/disk0 / hfs ro 0 1
/dev/disk1 /private/var hfs rw,nosuid,nodev 0 2
FSTAB
sudo tee "$MNT/System/Library/LaunchDaemons/mount_sec.plist" >/dev/null <<'PLIST'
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
sudo env IOS12_LDID="$LDID_BIN" python3 "$ROOT/bin/patch_ios12_launchd.py" "$MNT/sbin/launchd"
sudo env PYTHONPATH="$ROOT/bin" python3 "$ROOT/bin/verify-ios12-guest.py" "$MNT" "$DATA_MNT" "$SSH_READY"

say "Unmounting the system disk"
sudo umount "$DATA_MNT"
DATA_MOUNTED=0
sudo umount "$MNT"
MAIN_MOUNTED=0
printf '\nSystem disk patch finished. Start QEMU with: cd %q && ./bin/run-ios12.sh\n' "$ROOT"
