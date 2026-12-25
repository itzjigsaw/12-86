#!/usr/bin/env bash
# verify-ios12-runtime.sh — guest-side M1 runtime verification over SSH.
#
# The host-side bin/verify-ios12-guest.py checks the mounted disks at prepare
# time; this script checks things only the RUNNING guest can answer:
#   1. Guest clock validity (the DTB has no RTC; bin/sync-guest-clock.sh must
#      have run — fail here means sync didn't happen or didn't stick).
#   2. M1 filesystem state at runtime: containers/Bundle/Application, /var
#      ownership, key binaries, and the EXPECTED absence of the cache-only
#      ASEProcessing.framework binary (firmware architecture, not a defect —
#      notes/NOTES-M1-implementation.md §A2).
#   3. Daemon startup status for accountsd / datamigrator / installd via
#      `launchctl list` run in the BACKGROUND (foreground launchctl/ps hang
#      in this guest — M0 finding G3 — so we poll a file instead).
#
# Usage: ./bin/verify-ios12-runtime.sh [HOST_PORT]   (default 2222)
# The guest password is the documented dropbear default (alpine); auth is via
# SSH_ASKPASS so this works non-interactively.
# Exit: 0 = all checks passed; 1 = one or more checks failed.
set -uo pipefail

PORT="${1:-${IOS12_SSH_PORT:-2222}}"
GUEST_USER=root
GUEST_PASSWORD=alpine
GUEST_DATE=/iosbinpack64/bin/date
THRESHOLD_EPOCH=1577836800  # 2020-01-01 UTC — below this the clock is unsynced
FAILURES=0

ASKPASS="$(mktemp)"
trap 'rm -f -- "$ASKPASS"' EXIT
printf '#!/bin/sh\necho %s\n' "$GUEST_PASSWORD" >"$ASKPASS"
chmod 0700 "$ASKPASS"

gssh() {
  timeout "${1:-30}" env \
    SSH_ASKPASS="$ASKPASS" SSH_ASKPASS_REQUIRE=force \
    setsid -w ssh \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=ERROR -o ConnectTimeout=15 \
    -p "$PORT" "$GUEST_USER@127.0.0.1" "$2"
}

check() { # check NAME CONDITION_OUTPUT EXPECT
  local name="$1" out="$2" expect="$3"
  if [[ "$out" == *"$expect"* ]]; then
    printf 'PASS  %s\n' "$name"
  else
    printf 'FAIL  %s (got: %s)\n' "$name" "$out"
    FAILURES=$((FAILURES + 1))
  fi
}

if ! (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
  printf 'ERROR: nothing listening on 127.0.0.1:%s — is the VM running and booted?\n' "$PORT" >&2
  exit 1
fi

# 1. Clock validity.
epoch_out="$(gssh 30 "$GUEST_DATE +%s 2>/dev/null || date +%s 2>/dev/null")"
if [[ "$epoch_out" =~ ^[0-9]+$ ]] && (( epoch_out >= THRESHOLD_EPOCH )); then
  printf 'PASS  guest clock valid (epoch %s = %s)\n' "$epoch_out" "$(date -u -d "@$epoch_out" '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
else
  printf 'FAIL  guest clock unsynced (epoch output: %s)\n' "$epoch_out"
  FAILURES=$((FAILURES + 1))
fi

# 2. Filesystem state. The guest userland is iosbinpack (/iosbinpack64/bin);
# dropbear's PATH (/usr/bin:/bin) has no ls/awk/stat, so use full paths and
# parse `ls -nd` (numeric uid/gid) with bash field splitting.
check "containers/Bundle/Application exists" \
  "$(gssh 30 'test -d /private/var/containers/Bundle/Application && echo YES || echo NO')" "YES"
owner_of() { # owner_of GUEST_PATH -> prints "UID:GID" or "?"
  local out
  out="$(gssh 30 "/iosbinpack64/bin/ls -nd '$1' 2>/dev/null")"
  # shellcheck disable=SC2206  # intentional field split: perms links uid gid ...
  local fields=($out)
  if (( ${#fields[@]} >= 4 )) && [[ "${fields[2]}" =~ ^[0-9]+$ ]]; then
    printf '%s:%s' "${fields[2]}" "${fields[3]}"
  else
    printf '? (%s)' "$out"
  fi
}
mobile_owner="$(owner_of /private/var/mobile)"
check "/var/mobile owned by 501:501" "$mobile_owner" "501:501"
root_owner="$(owner_of /private/var/root)"
check "/var/root owned by 0:0" "$root_owner" "0:0"
check "xpcproxy present" \
  "$(gssh 30 'test -x /usr/libexec/xpcproxy && echo YES || echo NO')" "YES"
check "installd present" \
  "$(gssh 30 'test -x /usr/libexec/installd && echo YES || echo NO')" "YES"
check "accountsd present" \
  "$(gssh 30 'test -x /System/Library/Frameworks/Accounts.framework/accountsd && echo YES || echo NO')" "YES"
# Cache-only architecture: the ASEProcessing binary must NOT be on disk.
ase_out="$(gssh 30 'test -e /System/Library/PrivateFrameworks/ASEProcessing.framework/ASEProcessing && echo PRESENT || echo ABSENT')"
check "ASEProcessing absent from disk (cache-only firmware, expected)" "$ase_out" "ABSENT"
check "dyld shared cache present" \
  "$(gssh 30 'test -s /System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64 && echo YES || echo NO')" "YES"

# 3. Daemon status via backgrounded launchctl list (foreground hangs — M0 G3).
# M0 measured the enumeration taking MINUTES while frozen xpcproxy children
# stall proc enumeration, so poll for a DONE marker (up to 360s) instead of a
# short sleep. Guest PATH has no cat/ls: use /iosbinpack64/bin/cat. The
# marker paths carry a per-run token so a launchctl left over from an earlier
# (killed) run can never satisfy this run's poll. Being listed ≠ initialized;
# the status column is reported, not over-claimed (goal §9).
RUN_TOKEN="m1lc-$$-$RANDOM"
RUN_TXT="/tmp/${RUN_TOKEN}.txt"
RUN_DONE="/tmp/${RUN_TOKEN}.done"
gssh 30 "rm -f '$RUN_TXT' '$RUN_DONE'" >/dev/null 2>&1
gssh 60 "(/iosbinpack64/bin/launchctl list > '$RUN_TXT' 2>&1; echo done > '$RUN_DONE') &" >/dev/null 2>&1
lc=""
for _ in $(seq 1 24); do
  sleep 15
  done_flag="$(gssh 15 "test -e '$RUN_DONE' && echo YES || echo NO" 2>/dev/null)"
  if [[ "$done_flag" == "YES" ]]; then
    break
  fi
done
lc="$(gssh 30 "/iosbinpack64/bin/cat '$RUN_TXT' 2>/dev/null")"
if [[ -z "$lc" ]]; then
  printf 'FAIL  launchctl list produced no output within 360s (guest enumeration stall?)\n'
  FAILURES=$((FAILURES + 1))
else
  for daemon in accountsd datamigrator installd; do
    line="$(printf '%s\n' "$lc" | grep -i "$daemon" | head -1)"
    if [[ -n "$line" ]]; then
      printf 'PASS  %s listed by launchd: %s\n' "$daemon" "$line"
    else
      printf 'FAIL  %s not found in launchctl list\n' "$daemon"
      FAILURES=$((FAILURES + 1))
    fi
  done
fi

if (( FAILURES == 0 )); then
  printf '\nAll M1 runtime checks passed.\n'
  exit 0
else
  printf '\n%d M1 runtime check(s) FAILED.\n' "$FAILURES"
  exit 1
fi
