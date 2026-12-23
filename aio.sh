#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BIN="$ROOT/bin"

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RESET=$'\033[0m'
  C_CYAN=$'\033[1;36m'
  C_BLUE=$'\033[1;34m'
  C_MAGENTA=$'\033[1;35m'
  C_GREEN=$'\033[1;32m'
  C_YELLOW=$'\033[1;33m'
else
  C_RESET=''
  C_CYAN=''
  C_BLUE=''
  C_MAGENTA=''
  C_GREEN=''
  C_YELLOW=''
fi

print_banner() {
  printf '%s' "$C_CYAN"
  cat <<'BANNER'
    ▄▄▄▄      ▄▄▄▄▄▄▄▄▄▄▄  ▄  ▄  ▄  ▄▄▄▄▄▄▄▄▄▄▄  ▄▄▄▄▄▄▄▄▄▄▄
  ▄█░░░░▌    ▐░░░░░░░░░░░▌▐░▌▐░▌▐░▌▐░░░░░░░░░░░▌▐░░░░░░░░░░░▌
 ▐░░▌▐░░▌     ▀▀▀▀▀▀▀▀▀█░▌ ▐░▐░▌░▌ ▐░█▀▀▀▀▀▀▀█░▌▐░█▀▀▀▀▀▀▀▀▀
  ▀▀ ▐░░▌              ▐░▌  ▐░ ░▌  ▐░▌       ▐░▌▐░▌
     ▐░░▌              ▐░▌ ▄▄█░█▄▄ ▐░█▄▄▄▄▄▄▄█░▌▐░█▄▄▄▄▄▄▄▄▄
     ▐░░▌     ▄▄▄▄▄▄▄▄▄█░▌▐░░░░░░░▌ ▐░░░░░░░░░▌ ▐░░░░░░░░░░░▌
     ▐░░▌    ▐░░░░░░░░░░░▌ ▀▀█░█▀▀ ▐░█▀▀▀▀▀▀▀█░▌▐░█▀▀▀▀▀▀▀█░▌
     ▐░░▌    ▐░█▀▀▀▀▀▀▀▀▀   ▐░ ░▌  ▐░▌       ▐░▌▐░▌       ▐░▌
 ▄▄▄▄█░░█▄▄▄ ▐░█▄▄▄▄▄▄▄▄▄  ▐░▐░▌░▌ ▐░█▄▄▄▄▄▄▄█░▌▐░█▄▄▄▄▄▄▄█░▌
▐░░░░░░░░░░░▌▐░░░░░░░░░░░▌▐░▌▐░▌▐░▌▐░░░░░░░░░░░▌▐░░░░░░░░░░░▌
 ▀▀▀▀▀▀▀▀▀▀▀  ▀▀▀▀▀▀▀▀▀▀▀  ▀  ▀  ▀  ▀▀▀▀▀▀▀▀▀▀▀  ▀▀▀▀▀▀▀▀▀▀▀
BANNER
  printf '%s\n' "$C_RESET"
  printf '  %sIOS 12.1 · iPhone 6s Plus · x86-64 Linux%s\n\n' "$C_MAGENTA" "$C_RESET"
}

print_menu() {
  printf '%s' "$C_BLUE"
  cat <<'MENU'
  ╭────────────────────────── BUILD & SETUP ──────────────────────────╮
  │  [1] Download missing files  [2] Build patched QEMU                │
  │  [3] Extract firmware        [4] Prepare guest tools                │
  │  [5] Build SSH tunnel        [6] Prepare VM disks                   │
  │  [9] Full install                                                   │
  ╰────────────────────────────────────────────────────────────────────╯
MENU
  printf '%s' "$C_GREEN"
  cat <<'MENU'
  ╭──────────────────────────── VM CONTROL ───────────────────────────╮
  │  [7] Patch existing disks     [8] Run VM                            │
  ╰────────────────────────────────────────────────────────────────────╯
MENU
  printf '%s' "$C_MAGENTA"
  cat <<'MENU'
  ╭──────────────────────────── SETTINGS ─────────────────────────────╮
  │  [13] Settings (serial logging on/off)                            │
  ╰────────────────────────────────────────────────────────────────────╯
MENU
  printf '%s' "$C_YELLOW"
  cat <<'MENU'
  ╭──────────────────────────── MAINTENANCE ──────────────────────────╮
  │ [10] Verify mounted disks    [11] Preview cleanup                  │
  │ [12] Apply cleanup           [0] Exit                              │
  ╰────────────────────────────────────────────────────────────────────╯
MENU
  printf '%s\n' "$C_RESET"
}

usage() {
  cat <<'USAGE'
Usage: ./aio.sh [command]

Commands:
  menu           Show the interactive project menu (default)
  download       Download missing IPSW and pinned source trees
  build          Build the patched QEMU binary
  firmware [IPSW] Extract iOS firmware payloads
  binpack        Prepare the pinned guest Bash/Dropbear tools
  tunnel         Build the guest TCP tunnel and SSH host key
  prepare        Prepare guest tools and create the VM disks
  patch          Patch existing VM disks
  run            Start the VM; serial logging follows the Settings toggle,
                 and --log[=PATH] forces it on for a single run
  ssh            Open a root shell on the running VM (ssh -p 2222 root@127.0.0.1;
                 root password: alpine)
  verify MAIN DATA SSH_ENABLED
  install        Build QEMU and prepare the VM
  cleanup        Preview generated files selected for cleanup
  cleanup-apply  Remove generated files after the cleanup safety checks
USAGE
}

run_script() {
  local script="$1"
  shift
  case "$script" in
    *.py) python3 "$BIN/$script" "$@" ;;
    *) "$BIN/$script" "$@" ;;
  esac
}

settings_file() {
  printf '%s\n' "$ROOT/.aio.conf"
}

get_setting() {
  local key="$1" default="$2" value=""
  if [[ -f "$(settings_file)" ]]; then
    value="$(sed -n "s|^${key}=||p" "$(settings_file)" | tail -n1)"
  fi
  printf '%s' "${value:-$default}"
}

set_setting() {
  local key="$1" value="$2" conf
  conf="$(settings_file)"
  touch "$conf"
  if grep -q "^${key}=" "$conf"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$conf"
  else
    printf '%s=%s\n' "$key" "$value" >> "$conf"
  fi
}

# True when serial logging should be enabled for a run. Explicit --log /
# --log=PATH arguments win; otherwise fall back to the stored setting.
serial_log_wanted() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --log|--log=*) return 1 ;;
    esac
  done
  [[ "$(get_setting SERIAL_LOG off)" == "on" ]]
}

install_all() {
  printf '\n==> Step 1/3: download missing IPSW and pinned source trees\n'
  run_script download-required-files.sh || return $?
  printf '\n==> Step 2/3: build QEMU\n'
  run_script build-qemu.sh || return $?
  printf '\n==> Step 3/3: prepare firmware, guest tools, driver, and VM disks\n'
  run_script prepare-ios12-vm.sh || return $?
  printf '\n12*86 is prepared. Choose Run VM from the menu or use ./aio.sh run.\n'
}

menu() {
  local choice confirm
  while true; do
    print_menu
    printf 'Select an action: '
    if ! IFS= read -r choice; then
      return 0
    fi

    case "$choice" in
      1) run_script download-required-files.sh || printf '\nDownload/setup failed with status %s.\n' "$?" ;;
      2) run_script build-qemu.sh || printf '\nBuild failed with status %s.\n' "$?" ;;
      3)
        printf 'IPSW path (Enter for the project IPSW): '
        IFS= read -r ipsw || return 0
        if [[ -n "$ipsw" ]]; then
          run_script prepare_firmware.py "$ipsw" || printf '\nFirmware extraction failed with status %s.\n' "$?"
        else
          run_script prepare_firmware.py || printf '\nFirmware extraction failed with status %s.\n' "$?"
        fi
        ;;
      4) run_script prepare-iosbinpack.sh || printf '\nGuest tool preparation failed with status %s.\n' "$?" ;;
      5) run_script prepare-tcp-tunnel.sh || printf '\nTunnel build failed with status %s.\n' "$?" ;;
      6) run_script prepare-ios12-vm.sh || printf '\nVM preparation failed with status %s.\n' "$?" ;;
      7) run_script patch-ios12-vm.sh || printf '\nDisk patch failed with status %s.\n' "$?" ;;
      8)
        if serial_log_wanted; then
          run_script run-ios12.sh --log || printf '\nVM exited with status %s.\n' "$?"
        else
          run_script run-ios12.sh || printf '\nVM exited with status %s.\n' "$?"
        fi
        ;;
      9) install_all || printf '\nFull installation stopped with status %s.\n' "$?" ;;
      10)
        printf 'System disk mount path: '
        IFS= read -r system_mount || return 0
        printf 'Data disk mount path: '
        IFS= read -r data_mount || return 0
        printf 'SSH-enabled disk (0 or 1): '
        IFS= read -r ssh_enabled || return 0
        run_script verify-ios12-guest.py "$system_mount" "$data_mount" "$ssh_enabled" ||
          printf '\nGuest verification failed with status %s.\n' "$?"
        ;;
      11) run_script cleanup-ios12-vm.sh || printf '\nCleanup preview failed with status %s.\n' "$?" ;;
      12)
        printf 'This removes generated firmware, VM disks, caches, and build output. Type yes to continue: '
        IFS= read -r confirm || return 0
        if [[ "$confirm" == "yes" ]]; then
          run_script cleanup-ios12-vm.sh --apply || printf '\nCleanup stopped with status %s.\n' "$?"
        else
          printf 'Cleanup cancelled.\n'
        fi
        ;;
      13) settings_menu ;;
      0) return 0 ;;
      *) printf 'Choose one of the listed numbers.\n' ;;
    esac
  done
}

print_settings_menu() {
  local state toggle
  if [[ "$(get_setting SERIAL_LOG off)" == "on" ]]; then
    state='ON'
    toggle='  [1] Turn serial logging OFF'
  else
    state='OFF'
    toggle='  [1] Turn serial logging ON'
  fi
  printf '%s\n' "$C_MAGENTA"
  printf '%s\n' '  ╭──────────────────────────── SETTINGS ─────────────────────────────╮'
  printf '  │%-67s│\n' "  Serial console logging: $state"
  printf '  │%-67s│\n' '  Log file: logs/serial.log (in the project root)'
  printf '  │%-67s│\n' ''
  printf '  │%-67s│\n' "$toggle"
  printf '  │%-67s│\n' '  [0] Back'
  printf '%s\n' '  ╰────────────────────────────────────────────────────────────────────╯'
  printf '%s\n' "$C_RESET"
}

settings_menu() {
  local choice
  while true; do
    print_settings_menu
    printf 'Select an action: '
    if ! IFS= read -r choice; then
      return 0
    fi
    case "$choice" in
      1)
        if [[ "$(get_setting SERIAL_LOG off)" == "on" ]]; then
          set_setting SERIAL_LOG off
          printf '\nSerial logging disabled; Run VM will not write logs/serial.log.\n'
        else
          set_setting SERIAL_LOG on
          printf '\nSerial logging enabled; Run VM will also log to logs/serial.log.\n'
        fi
        ;;
      0) return 0 ;;
      *) printf 'Choose one of the listed numbers.\n' ;;
    esac
  done
}

command_name="${1:-menu}"
if [[ "$#" -gt 0 ]]; then
  shift
fi

print_banner
case "$command_name" in
  menu) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; menu ;;
  download) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script download-required-files.sh ;;
  build) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script build-qemu.sh ;;
  firmware) run_script prepare_firmware.py "$@" ;;
  binpack) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script prepare-iosbinpack.sh ;;
  tunnel) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script prepare-tcp-tunnel.sh ;;
  prepare) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script prepare-ios12-vm.sh ;;
  patch) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script patch-ios12-vm.sh ;;
  run)
    if serial_log_wanted "$@"; then
      run_script run-ios12.sh --log "$@"
    else
      run_script run-ios12.sh "$@"
    fi
    ;;
  ssh)
    [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }
    command -v ssh >/dev/null 2>&1 || {
      printf 'ERROR: the ssh client is not installed.\n' >&2
      exit 1
    }
    # Same process check bin/patch-ios12-vm.sh uses: the guest is a QEMU
    # aarch64 run of the iPhone6splus-n66-s8000 board.
    if ! pgrep -f '[q]emu-system-aarch64.*iPhone6splus-n66-s8000' >/dev/null 2>&1; then
      printf 'ERROR: the iOS guest VM is not running.\n' >&2
      printf 'Start it with ./aio.sh run (menu 8), wait for the guest to boot, then retry.\n' >&2
      exit 1
    fi
    # The guest tunnel binds host port 2222 (tcptunnel.plist: 2222:127.0.0.1:22)
    # through a QEMU guest-services socket. Probe it so a still-booting guest
    # gets an actionable message instead of a bare "connection refused".
    if ! (exec 3<>/dev/tcp/127.0.0.1/2222) 2>/dev/null; then
      printf 'ERROR: the VM is running, but nothing is listening on 127.0.0.1:2222 yet.\n' >&2
      printf 'The guest SSH tunnel may still be starting; wait for the guest to boot and retry.\n' >&2
      exit 1
    fi
    # The guest root password is alpine; print it before connecting so the
    # credential is visible without digging through docs (ssh does not echo
    # it at the password prompt).
    printf 'NOTE: the guest root password is "alpine".\n'
    exec ssh -p 2222 root@127.0.0.1
    ;;
  verify) [[ "$#" -eq 3 ]] || { usage >&2; exit 2; }; run_script verify-ios12-guest.py "$@" ;;
  install) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; install_all ;;
  cleanup) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script cleanup-ios12-vm.sh ;;
  cleanup-apply) [[ "$#" -eq 0 ]] || { usage >&2; exit 2; }; run_script cleanup-ios12-vm.sh --apply ;;
  -h|--help|help) usage ;;
  *) usage >&2; exit 2 ;;
esac
