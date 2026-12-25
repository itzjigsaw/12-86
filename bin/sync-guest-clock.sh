#!/usr/bin/env bash
# sync-guest-clock.sh — one-shot guest clock synchronization over SSH.
#
# Why: the iOS 12.1 device tree has no RTC node ("AppleARMPE::getGMTTimeOfDay
# can not provide time of day: RTC did not show up"), so every fresh boot
# starts at Jan 1 1970 and time-sensitive daemons (cert validation, logging,
# activation) misbehave until the clock is set. An emulated apple,rtc device
# is deferred (roadmap §11 M1); this script is the roadmap's suggested
# "SSH one-shot synchronization mechanism".
#
# How it works:
#   1. Waits for the guest SSH tunnel to appear on host port 2222 (the guest
#      tunnel's bind is executed by QEMU's guest-services socket RPC on the
#      host, so host:2222 == guest:2222; see xnu-qemu-arm64-master/hw/arm/
#      guest-services.c).
#   2. Reads the guest epoch (date +%s, falling back to parsing BSD `date -u`
#      output host-side).
#   3. If the guest clock is before the sanity threshold (2020-01-01 UTC),
#      sets it from the host's UTC clock via the guest's date binary
#      (GNU `-s @epoch` first, BSD `mmddHHMMyyyy` argument syntax second),
#      then re-reads and verifies within tolerance.
#   4. A valid guest clock is NEVER modified. A garbage HOST clock also
#      aborts rather than poisoning the guest.
#
# Usage:
#   ./bin/sync-guest-clock.sh            # standalone (VM must be running)
#   bin/run-ios12.sh launches this in the background after QEMU starts.
#
# Environment:
#   IOS12_CLOCK_SYNC_WAIT  seconds to wait for port 2222 (default 180)
#   IOS12_SSH_PORT         host SSH port (default 2222)
#   IOS12_CLOCK_SYNC_LOG   log file (default <root>/logs/clock-sync.log)
#
# Exit codes: 0 = guest clock valid (already was, or set+verified);
#             1 = failed to set/verify; 2 = guest unreachable in wait window
#             or host clock unusable.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${IOS12_SSH_PORT:-2222}"
WAIT_SECONDS="${IOS12_CLOCK_SYNC_WAIT:-180}"
LOG_FILE="${IOS12_CLOCK_SYNC_LOG:-$ROOT/logs/clock-sync.log}"
# Anything before 2020-01-01 UTC is treated as the unsynced 1970 boot clock.
THRESHOLD_EPOCH=1577836800
# Verified-setting tolerance, seconds.
TOLERANCE=300
GUEST_USER=root
GUEST_PASSWORD=alpine
GUEST_DATE=/iosbinpack64/bin/date

log() {
  local line="sync-guest-clock: $*"
  printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$line" >&2
  mkdir -p "$(dirname -- "$LOG_FILE")" 2>/dev/null
  printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$line" >>"$LOG_FILE" 2>/dev/null
}

# Non-interactive SSH via SSH_ASKPASS (OpenSSH >= 8.4 honors REQUIRE=force;
# no sshpass needed). The guest password is the documented dropbear default.
ASKPASS="$(mktemp)"
trap 'rm -f -- "$ASKPASS"' EXIT
printf '#!/bin/sh\necho %s\n' "$GUEST_PASSWORD" >"$ASKPASS"
chmod 0700 "$ASKPASS"

guest_ssh() {
  timeout "${1:-30}" env \
    SSH_ASKPASS="$ASKPASS" SSH_ASKPASS_REQUIRE=force \
    setsid -w ssh \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=ERROR -o ConnectTimeout=15 \
    -p "$PORT" "$GUEST_USER@127.0.0.1" "$2"
}

host_epoch="$(date -u +%s)"
if (( host_epoch < THRESHOLD_EPOCH )); then
  log "host clock itself is before the sanity threshold ($host_epoch); refusing to sync"
  exit 2
fi

log "waiting up to ${WAIT_SECONDS}s for guest SSH on 127.0.0.1:$PORT ..."
deadline=$(( $(date +%s) + WAIT_SECONDS ))
port_open=0
while (( $(date +%s) < deadline )); do
  if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
    port_open=1
    break
  fi
  sleep 2
done
if (( ! port_open )); then
  log "guest SSH never came up on port $PORT; giving up"
  exit 2
fi

# Read the guest epoch: prefer `date +%s` (GNU/busybox); fall back to parsing
# BSD `date -u` output host-side (the guest lacks a full toolchain).
guest_epoch=""
epoch_out="$(guest_ssh 30 "$GUEST_DATE +%s 2>/dev/null || date +%s 2>/dev/null")"
if [[ "$epoch_out" =~ ^[0-9]+$ ]]; then
  guest_epoch="$epoch_out"
else
  raw_out="$(guest_ssh 30 "$GUEST_DATE -u 2>/dev/null || date -u")"
  squeezed="$(printf '%s' "$raw_out" | tr -s ' ')"
  parsed="$(date -u -d "$squeezed" +%s 2>/dev/null)"
  if [[ "$parsed" =~ ^-?[0-9]+$ ]]; then
    guest_epoch="$parsed"
  fi
fi
if [[ -z "$guest_epoch" ]]; then
  log "could not read the guest clock (output: '$raw_out${epoch_out:-}')"
  exit 1
fi
log "guest epoch: $guest_epoch ($(date -u -d "@$guest_epoch" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo 'unparseable'))"

if (( guest_epoch >= THRESHOLD_EPOCH )); then
  log "guest clock already valid; leaving it untouched"
  exit 0
fi

# Set the clock. Try GNU-style first, then BSD argument syntax; verify after
# each attempt and stop at the first that lands within tolerance.
set_cmd_variants=(
  "$GUEST_DATE -u -s @$host_epoch"
)
bsd_args="$(date -u -d "@$host_epoch" +%m%d%H%M%Y)"
set_cmd_variants+=(
  "$GUEST_DATE -u $bsd_args"
  "$GUEST_DATE -s @$host_epoch"
  "date -u $bsd_args"
)

set_ok=0
for cmd in "${set_cmd_variants[@]}"; do
  guest_ssh 30 "$cmd" >/dev/null 2>&1
  check_out="$(guest_ssh 30 "$GUEST_DATE +%s 2>/dev/null || date +%s 2>/dev/null")"
  if [[ "$check_out" =~ ^[0-9]+$ ]] && (( check_out >= host_epoch - TOLERANCE && check_out <= host_epoch + TOLERANCE )); then
    log "guest clock set via: $cmd"
    set_ok=1
    break
  fi
done

if (( ! set_ok )); then
  log "failed to set the guest clock with any known date syntax"
  exit 1
fi

final_out="$(guest_ssh 30 "$GUEST_DATE +%s 2>/dev/null || date +%s 2>/dev/null")"
log "verified guest epoch $final_out (host $host_epoch, tolerance ${TOLERANCE}s)"
exit 0
