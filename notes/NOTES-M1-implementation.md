# NOTES-M1-implementation.md — M1: Guest Image Integrity

> Working doc for milestone M1 (roadmap §11, goal objective 2026-12-24).
> Findings appended as gathered; experiment artifacts under `logs/m1-analysis/`.
> Status: **IN PROGRESS** — last section at the bottom is the freshest.

## Pre-checks (2026-12-24, this session)

- Worktree: `/home/jigsaw/.codex/worktrees/17b3/ios12-qemu`, branch `springboard`
  @ `b0a7b9a`. Working tree: only ` M docs/SPRINGBOARD_ROADMAP.md` (the
  user-managed release-plan edit — DO NOT commit or revert it).
- VM stopped; port 2222 free; `hfs.main`/`hfs.sec` present (6 GiB each);
  `.aio.conf` has `SERIAL_LOG=on`; 95 GB free on /home.
- Git rules: user runs ALL git manually. No commits/pushes/merges/branch ops
  by the agent. Read-only git for inspection is fine.

## M1 scope (from goal + roadmap §11 M1)

- **Task A**: ASEProcessing.framework missing at runtime (bootstrap failures
  ×4: accountsd, datamigrator, installd, CleanupPreparePathService — both M0
  boots). Find root cause of the pipeline loss, fix via existing
  restore+re-sign mechanisms, audit for OTHER framework losses (risk R4).
- **Task B**: `/private/var` skeleton only has tmp/run/mobile/Library/Caches.
  Add containers/Bundle/Application, root, db, + anything iOS 12.1 needs.
- **Task C**: guest clock stuck at 1970 ("AppleARMPE::getGMTTimeOfDay can not
  provide time of day: RTC did not show up"). No RTC in DTB. Implement sync
  (launchd `date -s` job or SSH one-shot); RTC device explicitly deferred.
- **Task D**: extend `bin/verify-ios12-guest.py` with M1 assertions (plus
  guest-side runtime checks where host-side can't see).
- **Task E**: boot corrected guest; verify ASEProcessing bootstrap failures
  gone; document accountsd/datamigrator/installd status; distinguish from
  the M0 xpcproxy freeze (which M1 must NOT claim to fix).

## Key facts already established (from docs read this session)

- `bin/prepare-ios12-vm.sh` (459 lines): copies `$APFS_ROOT/` → hfs.main and
  `$APFS_ROOT/private/var/` → hfs.sec via `rsync -aHAS --numeric-ids` (no -X;
  Linux hfsplus can't store com.apple.decmpfs xattrs — documented in-script).
  Then wipes `$MAIN_MNT/private/var` contents, creates minimal skeleton on
  both disks, installs iosbinpack+dropbear, adds SEPProcessing/SpringBoard
  **rsync fallback blocks** (evidence the main rsync has lost files before!),
  patches launchd, writes fstab/mount_sec plists, runs verify script.
- Runtime evidence (logs/m0-boot1-serial-final.log:172-178, boot2:173-179):
  `Failed to bootstrap path: .../ASEProcessing.framework/ASEProcessing,
  error = 2: No such file or directory` from accountsd(76), datamigrator(77/78),
  installd(30), CleanupPreparePathService(82) — reproducible ×2 boots.
- Roadmap §4.2: ASEProcessing "present in the APFS source volume, 4 string
  hits" — provenance of that claim needs re-verification (see below).
- Roadmap §9.5c: prep fallbacks handle SEPProcessing/SpringBoard only.
- verify-ios12-guest.py (168 lines): host-side, checks fstab, symlinks,
  required dirs, bash, launchd plists, ssh bits, launchd patch; warns on
  missing SpringBoard/SEPProcessing (warnings, not errors).

## Investigation log

### A1 — ASEProcessing provenance + root cause (IN PROGRESS)

(findings appended as gathered)

### A2 — ROOT CAUSE FOUND: cache-only architecture, NOT pipeline loss (2026-12-24)

**The roadmap's premise ("present in the APFS source, 4 string hits") is WRONG.**
The "4 string hits" came from `grep -a` over the 5 GB raw APFS image
(NOTES-springboard-investigation.md:169) — those hits are *references* inside
other firmware data, not the framework itself. Verified this session:

1. **apfs-fuse works unprivileged here** (`/dev/fuse` is crw-rw-rw-, raw file
   is jigsaw-owned; no sudo needed). Mounted at `/tmp/m1-apfs`
   (proc alive as pid ~70581; remount if dead:
   `apfs-fuse -v 0 firmware/048-31952-103.raw /tmp/m1-apfs`).
   APFS_ROOT = `/tmp/m1-apfs/root` (has System/, usr/, private-dir/...).

2. **ASEProcessing.framework does NOT exist in the APFS source volume.**
   `find / -iname "*ASEProcessing*"` on the mount → zero hits (find sanity-
   checked: 1007 .framework dirs, BaseBoard.framework found). SEPProcessing
   .framework also absent (the prepare script's SEPProcessing fallback block
   is therefore DEAD CODE — its `test -s $APFS_ROOT/.../SEPProcessing` can
   never pass).

3. **iOS 12.1 16B92 is cache-only for system dylibs** — the decisive context:
   - BaseBoard.framework, VideoProcessing.framework etc.: only Info.plist +
     _CodeSignature + resources on disk; NO Mach-O binary.
   - `find PrivateFrameworks -maxdepth 2 -size +100k` → only .sqlite/.png/
     .car/.db/.msgpack resources; zero binaries.
   - usr/lib: dyld + symlinks; libSystem.B.dylib / libsystem_kernel.dylib
     ABSENT from disk (cache-only).
   - Apps/daemons DO have on-disk binaries: SpringBoard.app/SpringBoard
     (12.2 MB, rwxr-xr-x), usr/libexec/installd (1 MB).
   - dyld_shared_cache_arm64 (1,265,336,320 B): 68 "ASEProcessing" hits,
     including `@(#)PROGRAM:ASEProcessing  PROJECT:ASEProcessing-1` and ObjC
     metadata (`-[ASEProcessing processFrameWithInput:Output:]`, "ASE
     Completion Queue", `io_2D_1D`, `_enhancementStrength`). The ASEProcessing
     Mach-O exists ONLY inside the shared cache.

4. **Raw-image string census** (15–19 hits, all accounted for):
   - 6× full path strings `/System/Library/PrivateFrameworks/ASEProcessing.
     framework/ASEProcessing` inside sorted framework-path reference lists
     (offsets 578494978…, 665906746…, 1301702906… — pairs 24 B apart = the
     two occurrences inside one path string).
   - 2× CoreAnimation error strings ("Could not create ASEProcessor",
     "ASEProcessing error: %ld") — graceful-degradation messages in cache.
   - ~7× ASEProcessing Mach-O data @1301716396–1301718095 = SHARED CACHE
     contents (confirmed: same strings present in the mounted cache file).
   - ~4× ObjC symbol tables (CLASS_$_ASEProcessing, ASEProcessingVersion).
   - **Zero bare "ASEProcessing.framework" directory-entry hits** — APFS dir
     entries store names as raw UTF-8, so a real directory entry would show
     as a bare hit. None exists → the directory entry does not exist.

**CONCLUSION (Task A root cause):** The four runtime bootstrap failures
(`Failed to bootstrap path: .../ASEProcessing.framework/ASEProcessing,
error = 2`) are **inherent to iOS 12.1 16B92 firmware**, not a copy-pipeline
loss. The restore IPSW's system volume — byte-identical to a fresh real
device's — has never contained that path; the sealed read-only / can never
gain it. accountsd/datamigrator/installd/CleanupPreparePathService request
the service, launchd's path-bootstrap gets ENOENT, and the daemons continue
(M0: all four ran; accountsd pid 76/77 stable). The roadmap/M0 diagnosis
mistook cache string references for a missing file.

**Implications:**
- Completion criterion 8 is satisfied via "conclusively shown to have
  another cause" (inherent firmware architecture), NOT via restoration.
- Do NOT extract-and-inject a cache-extracted ASEProcessing binary: it is
  not firmware content, its XPC service would target absent SEP hardware
  (risk of joining/worsening the M0 xpcproxy freeze set), and AMFI/signing
  state of extracted binaries is unproven. Documented as a rejected option.
- The prepare script's SEPProcessing fallback block is dead code (source
  absent); left in place (harmless insurance), documented.
- Remaining Task A work: full APFS-vs-hfs.main diff audit (prove rsync lost
  NOTHING — risk R4), locate requesting plists/code for the doc chain.

### A3 — FULL DIFF AUDIT: rsync lost NOTHING (risk R4 disproven) (2026-12-24)

Method: `find -print` listings of APFS source (/tmp/m1-apfs/root, 195,563
paths), hfs.main (180,691), APFS /private/var (15,188), hfs.sec (15,560);
LC_ALL=C sort; comm diff. Listings: /tmp/m1-*-listing.txt (+ .sorted),
copies under logs/m1-analysis/ (see §D). Gotcha hit + fixed: busybox sort
(container) vs GNU sort (host) collation mismatch produced garbage comm
output — always sort both sides with the same tool.

**hfs.main (system disk):**
- Losses: exactly 1 path — `System/Library/LaunchDaemons/com.apple.mobile.
  keybagd.plist` — INTENTIONAL (prepare script `rm -f`s it; verify script
  asserts absence; SEP-dependent keybag daemon).
- Additions: 317 paths, all explained: AppleInternal/Library/LaunchDaemons,
  bash/dropbear/mount_sec/tcptunnel plists, bin/tunnel, iosbinpack64/*
  (bash, date, dd, launchctl, jailbreakd, **amfidebilitate** — binpack
  ships AMFI-disable + jailbreak tools, confirming signing enforcement is
  expected off in this environment).
- HFS+ artifacts (.HFS+ Private Directory Data, .Trashes, .ba, .file, .mb)
  exist on BOTH sides (apfs-fuse exposes them; rsync copied) → cancel out.

**hfs.sec (data disk /private/var):**
- Losses: **0 of 15,188** — the /private/var rsync is 100% complete.
- Additions: 371 = runtime boot state (db/diagnostics/*, db/dhcpclient/
  leases, db/PanicReporter, containers/, MobileSoftwareUpdate/restore.log)
  + prepare-script dropbear keys.

**CONCLUSION (Task A.6 / criterion 3):** the framework-copy pipeline is
INTACT — nothing was lost by rsync/apfs-fuse/HFS+. ASEProcessing was never
a pipeline loss (A2: absent from source). No other framework losses exist.

### B1 — /private/var skeleton: premise WRONG, structure already complete (2026-12-24)

The roadmap's "near-empty /private/var (only tmp/run/mobile/Library/Caches)"
came from reading prepare-ios12-vm.sh:171-174 (the mkdir skeleton) but
MISSING the rsync two lines above: `rsync -aHAS ... "$APFS_ROOT/private/var/"
"$DATA_MNT/"` copies Apple's FULL /var skeleton to hfs.sec. Verified on the
mounted data disk: Keychains, Managed Preferences, MobileAsset, MobileDevice,
MobileSoftwareUpdate, audit, buddy, containers, db (15+ subdirs incl.
com.apple.xpc.launchd, diagnostics, gpsd, lsd, timed), empty, folders,
installd, log, logs, mobile (uid 501, .forward, Applications, Library), msgs,
networkd, preferences, root, run, staged_system_apps, tmp, vm, wireless.

Remaining Task B work: verify the specific required dirs
(containers/Bundle/Application, root, db, mobile) + ownership/permissions;
add anything genuinely missing; document.

### B2 — Ownership/size audit + the one missing dir (2026-12-24)

- Ownership on hfs.sec matches APFS source (rsync --numeric-ids worked):
  mobile 501:501, root 0:0 (drwxr-x---), db 0:0, installd uid 24 (APFS
  source shows same numeric id; host/container /etc/passwd name it http/xfs),
  networkd 24:24, staged_system_apps 501:501, containers(+Bundle) 0:0.
- Size spot-checks APFS vs hfs.main: SpringBoard 12,233,584 = 12,233,584;
  installd 1,021,296 = 1,021,296; xpcproxy 58,960 = 58,960; dyld cache
  1,265,336,320 = 1,265,336,320; sbin/launchd 310,992 → 311,232 (+240 B =
  the intentional instruction patch; backup + patch bytes asserted by
  verify script). No silent truncation.
- **Genuinely missing dir: /var/containers/Bundle/Application.** hfs.sec has
  containers/ + containers/Bundle (created at runtime by installd during M0/
  user boots — 1970 timestamps) but NOT Application/. Real-device layout and
  the goal's minimum list both require it (installd app-install target).
  Fix: add to prepare skeleton (future preps) + create on current hfs.sec.
- All other goal-listed dirs already exist from Apple's rsynced skeleton:
  mobile ✓, root ✓, db ✓ (15+ subdirs), plus installd, networkd, preferences,
  Keychains, folders, vm, log, logs, audit, msgs, buddy, empty, MobileAsset,
  MobileDevice, wireless, staged_system_apps, Managed Preferences.

### C1 — Clock sync design decision (2026-12-24)

Network mechanism (verified in fork source): hw/arm/guest-services.c executes
guest socket syscalls (socket/bind/listen/accept/connect/recv/send) as HOST
RPCs — the guest tunnel's bind of "2222" makes the HOST QEMU listen on
host:2222; guest connect() to 127.0.0.1 reaches host loopback. That's how
M0's SSH works with zero netdev/hostfwd flags. Both directions available.

Options considered:
- launchd job w/ `date -s`: NO viable time source inside the guest (no RTC,
  no NTP binary, no host-time channel; a hardcoded date violates "never
  replace a valid clock with an invalid timestamp"). Rejected.
- qemu_call time hostcall / apple,rtc device: QEMU+XNU changes; goal defers
  RTC explicitly ("do not implement unless suggested approaches cannot
  satisfy M1"). SSH one-shot works → not needed. Rejected (stays deferred).
- **CHOSEN: host-side SSH one-shot** (`bin/sync-guest-clock.sh`), hooked into
  bin/run-ios12.sh as a best-effort background step (IOS12_CLOCK_SYNC=0
  disables; IOS12_CLOCK_SYNC_WAIT sets the port-wait timeout). Flow: wait
  for host:2222 → read guest epoch (date +%s, fallback BSD `date -u` parse)
  → if guest epoch < 1577836800 (2020-01-01 sanity threshold) set it from
  host UTC epoch via BSD date arg syntax (mmddHHMMccyy) with GNU fallback →
  re-read + verify within tolerance. Never touches a valid clock. Idempotent.
  Limitation: sync lands ~1-2 min into boot (when dropbear+tunnel are up),
  so very-early boot-time time-sensitive failures (pre-SSH) remain until an
  RTC exists; documented.

### D1 — Verification implementation + test results (2026-12-24, session 2)

**Files:** `bin/verify-ios12-guest.py` (extended), `bin/verify-ios12-runtime.sh`
(new, guest-side, executable), `bin/prepare-ios12-vm.sh` (passes $APFS_ROOT to
verifier), `bin/run-ios12.sh` (clock-sync hook). All pass `bash -n` /
`py_compile`.

**verify-ios12-guest.py (host-side, mounted disks):**
- Optional 4th arg APFS_ROOT → `verify_source_integrity()`: one-way walk diff,
  every APFS source path must exist on the prepared disks (system paths vs
  hfs.main, private/var/* vs hfs.sec after prefix strip). Additions tolerated;
  losses fail with up to 20 sample paths. Allow-list: keybagd.plist removal
  (INTENTIONAL_SOURCE_REMOVALS).
- New required data dirs: containers/Bundle/Application, root, db, installd,
  networkd, preferences, Keychains, folders, vm, staged_system_apps.
- Ownership checks: mobile 501:501, root 0:0, db 0:0, containers 0:0,
  containers/Bundle/Application 0:0 (hfsplus uid=/gid= mount opts only affect
  the mount point, so on-disk ownership is visible — confirmed).
- Binary-presence checks: usr/libexec/xpcproxy, usr/libexec/installd,
  Accounts.framework/accountsd (the daemons that reference cache-only
  frameworks must exist as on-disk executables).
- CACHE_ONLY_EXPECTED_ABSENT warning if ASEProcessing binary appears on disk
  (not firmware content; §A2).

**verify-ios12-runtime.sh (guest-side, over SSH; fills the gap the host-side
script cannot cover — runtime clock):**
1. Clock validity: `/iosbinpack64/bin/date +%s` ≥ 1577836800 (2020 threshold).
2. Runtime FS state: containers/Bundle/Application exists; /var/mobile 501:501;
   /var/root 0:0; xpcproxy/installd/accountsd present+executable;
   ASEProcessing binary ABSENT (expected, cache-only); dyld cache present.
3. Daemon status: `launchctl list` run BACKGROUNDED (foreground hangs — M0 G3),
   polled 12 s, then grep for accountsd/datamigrator/installd. Being listed ≠
   initialized; status documented, not over-claimed (§E).
Auth: SSH_ASKPASS recipe (password alpine). Exit 0 all-pass / 1 failures.

**Test results (2026-12-24):**
- Syntax: bash -n on prepare/run/sync/runtime scripts OK; py_compile OK.
- Real disks, in-container (alpine + python3.11), hfs.sec remounted ro with
  on-disk ownership preserved:
  `verify-ios12-guest.py /mnt/main /mnt/sec 1` → EXIT 0 (SEPProcessing absent
  warning is expected/documented).
- FULL end-to-end incl. source-integrity audit: apfs-fuse works unprivileged
  inside the privileged container (`apk add apfs-fuse`, /dev/fuse present,
  firmware at /w/firmware/048-31952-103.raw):
  `verify-ios12-guest.py /mnt/main /mnt/sec 1 /mnt/apfs/root` → EXIT 0:
  "all 180375 system + 15187 /private/var APFS source paths present on the
  disks (removals allow-listed: 1)", 4.75 s. Counts reconcile with §A3 comm
  audit (195,563 total; ±1 = find includes top dir, os.walk excludes it;
  keybagd allow-listed).
- Synthetic tests of verify_source_integrity (7/7 OK): clean tree PASS; system
  file lost FAIL; var file lost from data disk FAIL; var file on wrong disk
  FAIL; keybagd allow-list PASS; non-allow-listed LaunchDaemon loss FAIL;
  disk additions tolerated PASS. (Intermediate DIR paths must also exist on
  disk — correct: a lost dir loses its whole subtree.)
- Criterion 6 satisfied; criterion 3 (audit) re-provable by one command:
  prepare script now runs the audit automatically with $APFS_ROOT.

### E1 — Task E: live boot validation (2026-12-24/25, session 2)

**Boot:** disks fsck'd as user (both rc=0, no repairs); QEMU launched
directly with run-ios12.sh's exact args (sudo-fsck headless workaround, M0
deviation #1) + stdio chardev mux=on signal=off → serial
`logs/m1-boot-serial.log` (archived after stop as
`logs/m1-boot1-serial-final.log`). DISPLAY=:0 present → `-display gtk` fine.
Boot markers all hit: default shell, bash-4.4#, Dropbear "Not backgrounding",
host:2222 listening. Serial: `logs/m1-boot-qemu-stdout.log` (QEMU stdout).

**Task C live (clock sync):** `bin/sync-guest-clock.sh` run against the live
VM: guest epoch 384 (1970-01-01 00:06:24) → set via
`/iosbinpack64/bin/date -u 122423432026` (BSD arg syntax; the GNU `-s @epoch`
variant failed as anticipated) → verified epoch 1798155811 vs host 1798155808
(3 s). Second run: "guest clock already valid; leaving it untouched", exit 0.
Logs: `logs/clock-sync.log`. run-ios12.sh hook semantics tested
(default ON, `IOS12_CLOCK_SYNC=0` OFF); the VM here was launched directly so
the hook itself did not fire — sync ran manually (identical command the hook
backgrounds). Limitation stands: sync lands when SSH is up (~1–2 min into
boot); pre-SSH 1970 window remains until an RTC exists (deferred per goal).

**Task D live (runtime verifier):** first run exposed two guest-tooling bugs
in the verifier itself (fixed, re-run ALL PASS):
1. dropbear PATH has no ls/awk/cat → use /iosbinpack64/bin/{ls,cat};
   ownership via `ls -nd` (numeric uid/gid) parsed with bash fields.
2. launchctl enumeration: background+DONE-marker protocol with a PER-RUN
   unique path token (`/tmp/m1lc-$$-RANDOM.*`) — a launchctl left by a killed
   run can no longer satisfy the poll; window 360 s (M0 saw minutes-long
   enumerations early boot; this boot completed <15 s post-boot).
`./bin/verify-ios12-runtime.sh` → **12/12 PASS**: clock valid;
containers/Bundle/Application exists; mobile 501:501; root 0:0; xpcproxy/
installd/accountsd present; ASEProcessing ABSENT (expected); dyld cache
present; accountsd `76 0`, datamigrator `78 0`, installd `30 0` listed.
Output: `logs/m1-runtime-verify.log`; launchctl dump:
`logs/m1-analysis/m1-boot3-launchctl-list.txt` (327 lines).

**Task E daemon status (goal §9):** accountsd (pid 76), datamigrator (78),
installd (30) all RUNNING status 0 — pids match the M0 baseline (30/76
identical; datamigrator 77→78 jitter). SpringBoard 35/0, backboardd 38/0,
identityservicesd 31/0, mediaserverd 68/**-11** (same SIGSEGV as M0), logd
respawned (145). Each of the three target daemons still prints ONE
ASEProcessing bootstrap ENOENT on serial — they start, then fail that single
XPC path; per §A2 that ENOENT is inherent cache-only firmware behaviour, not
an image defect. "Listed ≠ initialized" caveat: status 0 + the serial
bootstrap attempts show real progress; deeper per-daemon init is out of M1
scope.

**Serial failure-class diff (M0 boot1 vs M1 boot):** normalized class+count
profiles **IDENTICAL** (87 classes; /tmp diffs in session; ASEProcessing ×4,
assertions +65484×3/+186880/+186772/+66188, logd SIGTRAP, mediaserverd &
UserEventAgent SIGSEGV, lint noise, apfs mountroot 79, dropbear dss key —
all present in both, nothing new, nothing lost). Criterion 12 (baseline
preserved) + no M1 regressions.

**M0 freeze REMAINS (criterion 10) — direct evidence:** CrashReporter holds
103 entries vs 91 at end of M0 → **10 new IS-timeout stackshots from this
boot** (guest 00:03:33→00:06:17, same flood window as M0; listing:
`logs/m1-analysis/m1-boot3-crashdirs-listing.txt`). Sample dump fetched:
`logs/m1-analysis/m1-boot3-stacks-000415.ips` — reason
"assistantd timed out connecting to identityservicesd" (bug_type 288, same as
M0). Parsed processByPid: **exactly 11 frozen procs, byte-identical signature
to M0 boot2** — pids 19,26,31,38,43,52,60,62,85,86,87; procname xpcproxy;
userTimeTask=0; pageIns=0; residentMemoryBytes=16552; single thread TH_WAIT;
userFrames [[1,0],[1,0]] (never executed a user instruction); continuation
**[0, 0x10070F3E94]** (= decimal 68837916308) on every frozen thread, both
boots; distinct per-child waitEvent ports (per-boot port region, structure
identical: M1 0x354222a65…, M0-boot2 0xb3142dfed…). The freeze is an
emulator/activation-side issue untouched by M1 — preserved and distinguished
from the image-level defects exactly as the goal requires.

**VM teardown:** SIGTERM to QEMU (pid in /tmp/m1-qemu.pid), fifo writer
killed, fsck both disks as user after stop; serial archived. Environment left
as found (disks clean, port 2222 free).

### Repro (M1 verification, from a clean checkout)

1. Mount source: `apfs-fuse -v 0 firmware/048-31952-103.raw /tmp/m1-apfs`
   (unprivileged). Mount disks: privileged alpine container + loop +
   `mount -t hfsplus -o loop,ro` (see logs/m1-analysis/README.md).
2. Host-side verify: `PYTHONPATH=bin python3 bin/verify-ios12-guest.py
   <main> <sec> 1 /tmp/m1-apfs/root` → expect exit 0 +
   "all 180375 system + 15187 /private/var APFS source paths present".
3. Boot: fsck both disks as user, then run-ios12.sh's QEMU args directly
   (headless sudo workaround) or `./aio.sh run` where sudo works.
4. Clock: `./bin/sync-guest-clock.sh` → exit 0, logs/clock-sync.log shows
   1970→set→verified; re-run → "already valid; leaving it untouched".
5. Runtime: `./bin/verify-ios12-runtime.sh` → 12/12 PASS.
6. Freeze check: count CrashReporter entries + diff filenames vs
   m1-boot3 listing; fetch one new .ips; parse processByPid for the 11-proc
   frozen signature (python3 json, pageIns==0 && residentMemoryBytes==16552).

### Known limitations (M1)

- Clock sync lands ~1–2 min into boot (SSH availability); the 1970 window
  before SSH remains (no RTC; deferred by goal). Time-sensitive pre-SSH
  daemon behaviour in that window is unchanged from M0.
- ASEProcessing on-disk ENOENTs ×4 remain BY DESIGN (cache-only firmware);
  the verifier asserts their absence as expected, not their restoration.
- The M0 xpcproxy freeze remains (out of M1 scope; M2+).
- verify-ios12-guest.py ownership checks rely on hfsplus exposing on-disk
  uid/gid (true for the project's loop mounts; uid=/gid= mount opts only
  affect the mount point).

## Final §15 completion audit (2026-12-25, session 2 close)

Verdict: **M1 COMPLETE** — all 12 criteria proven against current state:

1. ASEProcessing root cause understood — §A2: cache-only firmware; framework
   absent from APFS source. Re-verified at close: `find /tmp/m1-apfs/root
   -iname "*ASEProcessing*"` → 0 hits; the 9 case-insensitive "ase" matches in
   PrivateFrameworks are unrelated (BaseBoard, MediaServices, …).
2. Restoration "reliable" — pipeline proven LOSSLESS for 100% of real source
   content (audit: 180,375 system + 15,187 var paths, exit 0); the framework's
   code ships in dyld_shared_cache_arm64 and IS delivered at runtime: the
   three cache-dependent daemons all run (status 0). No on-disk inject: not
   firmware content + SEP-less XPC risk + signing unproven (§A2 decision).
   Re-verified at close: hfs.main contains the cache Mach-O — 73 raw
   "ASEProcessing" refs, 1 exact "@(#)PROGRAM:ASEProcessing" id (session 1's
   "68 hits" was the cache file alone via container; same conclusion).
3. Similar-copy-failure audit — §A3 full diff: zero losses both disks; only
   intentional keybagd.plist removal; now automated via
   verify_source_integrity() in every prepare run.
4. /private/var structure — §B1/B2 + runtime: containers/Bundle/Application
   created (prepare + live disk); mobile 501:501, root 0:0; verifier 12/12.
5. Clock sync — live 1970→verified ±3 s; idempotent; hook wired; limitations
   documented (§C1, §E1).
6. verify-ios12-guest.py M1 checks — source audit + dirs + ownership +
   binaries + cache-only warning; tested real (exit 0) + 7/7 synthetic.
7. Corrected image boots — §E1 markers, SSH, serial archived.
8. ASEProcessing bootstrap failures — remaining ×4 conclusively shown to have
   another cause (inherent cache-only firmware; identical in M0 baseline).
9. accountsd/datamigrator/installd — all running status 0 (pids 76/78/30 ≈
   M0); each emits one ASEProcessing ENOENT then continues; dump saved.
10. M0 freeze distinguished + preserved — 11-proc byte-identical frozen
    signature (continuation [0, 0x10070F3E94], userT=0, pageIns=0, rss=16552,
    TH_WAIT), same IS-timeout reason, 10 new dumps this boot; untouched by
    M1 (no QEMU/XNU changes).
11. Persistent docs + repro — this file (all sections + Repro + Limitations),
    WORKTREE_CHECKLIST M1 section, logs/m1-analysis/ artifacts + README.
12. M0 baseline preserved — serial failure-class profile identical (87
    classes, counts equal); M0 notes/artifacts untouched.

Constraints honoured: worktree-only; no git write ops; SPRINGBOARD_ROADMAP.md
user edit untouched; no M2/display/touch/SEP/activation/iServices work; no
QEMU/XNU changes; no RTC device; no services permanently disabled (keybagd
removal predates M1); no release/version operations.
