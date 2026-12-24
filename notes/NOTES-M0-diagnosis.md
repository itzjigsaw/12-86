# NOTES-M0-diagnosis.md — M0: Observe & diagnose SpringBoard's failure mode

> Working doc for milestone M0 (roadmap §11, runbook §12.1). Created 2026-12-24.
> Findings appended as gathered; raw evidence archived under `logs/` (gitignored).
> Status: **COMPLETE** — verdict in "Diagnosis & next steps" below; detail in the
> "Boot #1 …" / "Boot #2 …" sections at the end of this file.

## Objective (roadmap §11 M0)

Establish exactly where/why SpringBoard stalls — H1 (spawned, hung in early
graphics/BackBoard init) vs H2 (never spawned) vs H3 (silent respawn loop) — and
enumerate the first hard blockers. Done when: roadmap §3 reflects a proven failure
mode and M2–M5 scope is fixed against observed evidence. Required repo changes:
NONE (diagnostic run only).

## Runbook (§12.1) — execution checklist

1. Boot with serial logging → logs/serial.log                          [x] both boots;
   archived as logs/m0-boot1-serial-final.log, logs/m0-boot2-serial-final.log
2. SSH/console access to guest                                         [x] SSH_ASKPASS
   recipe; console PTY available but `ps`/foreground launchctl hang (see G3)
3. SpringBoard state: launchctl list, ps/pidof, sample/spindump,
   CrashReporter logs (/Library/Logs, /var/mobile/Library/Logs)        [x] launchctl
   lists + 91 stackshots analyzed (ps/sample/pidof absent or hanging in guest;
   stackshots used instead); no SB crash reports — dirs empty of SB artifacts
4. IOKit surface: FULL ioreg dump; grep display|backboard|AGX|
   IOSurface|multitouch|backlight                                      [x] logs/m0-boot1-ioreg.txt
   (2644 lines, 165 services): disp0 DT node present but compatible scrubbed;
   IOMobileFramebuffer service EXISTS; dart-disp0 present; AGXFirmwareKextG5P
   nub only (no AGX device); IOSurfaceRoot present; NO multitouch/digitizer;
   backlight = AOP function node, zero AppleARMBacklight instances
5. Daemon health: full launchctl list, err-138 jobs, respawn loops,
   logd status (SIGTRAP ⇒ oslog blinded)                               [x] both boots;
   logd SIGTRAP+respawn (65→104), mediaserverd SIGSEGV (status -11),
   UserEventAgent SIGSEGV; no err-138 jobs; no respawn loops (SB stable)
6. Repeat across 2–3 boots → TODO#2 freeze triage                      [x] 2 boots,
   byte-identical failure mode (serial, PIDs, frozen set + kernel continuation,
   SB stack, stackshot reasons, flood timing) — see Boot #2 section
7. Output: failure-mode verdict + blocker list + archived ioreg/stacks [x] verdict +
   blocker list G below; evidence in logs/ (m0-boot1-*, m0-boot2-*)

## Environment pre-checks (2026-12-24, this worktree)

- Branch `springboard` @ f98e988, clean. Artifacts copied + verified
  (WORKTREE_CHECKLIST.md). No QEMU running; port 2222 free.
- Graphical session present: DISPLAY=:0, XAUTHORITY=/run/user/1000/xauth_DLPLZY,
  KWin/Wayland + XWayland → QEMU `-display gtk` should work.
- Host RAM: 7G total, ~3G available — guest is -m 6G (lazy commit; user booted
  fine 2026-12-23 with same desktop). Watch for OOM/swap.
- sudo NOT passwordless → `bin/run-ios12.sh`'s `sudo fsck.hfsplus` step would
  fail here. Disks are user-owned (jigsaw) → run `fsck.hfsplus -p` directly as
  jigsaw, then launch QEMU with run-ios12.sh's exact QEMU_ARGS (deviation
  documented; the boot itself is identical).
- No sshpass; no host SSH keys in ~/.ssh → guest auth = password `alpine`.
  Scripted SSH via SSH_ASKPASS trick (OpenSSH 10.6 supports
  SSH_ASKPASS_REQUIRE=force) or key injection over the serial console.
- Boot-completion markers (from main worktree logs/serial.log, 2026-12-23):
  `default shell: /iosbinpack64/bin/bash`, `bash-4.4#` prompt, Dropbear/TcpTunnel
  "constantly running" notices, dropbear `Not backgrounding`. Guest clock = 1970.
- Known-good baseline evidence: main worktree `logs/serial.log` (189 lines,
  2026-12-23) — read-only reference; SpringBoard job imported at 00:01:10
  ("constantly running" + HideUntilCheckIn lint ×3), zero spawn/crash/exit lines.

## Deviations from runbook (with reasons)

1. **fsck run manually, then QEMU launched directly** (not via `./aio.sh run`):
   `bin/run-ios12.sh` starts with `sudo fsck.hfsplus -p` and sudo is not
   passwordless in this session → script would abort. Disks are jigsaw-owned,
   so fsck ran as the user (no sudo). Results 2026-12-24:
   - `hfs.main` (PeaceB16B92, root): clean, no repairs (rc=0).
   - `hfs.sec` (PeaceB16B92Var, data): minor orphaned-block + volume-header
     damage from the previous unclean stop → **repaired successfully** (rc=0).
     Matches baseline log's "hfs: Removed 1 orphaned / unlinked files and 5
     directories".
   Then QEMU was launched with run-ios12.sh's EXACT machine args + stdio
   chardev (mux=on, signal=off, logfile=logs/serial.log) + `-display gtk` +
   `-cpu max -m 6G`. The boot itself is identical to `./aio.sh run --log`.
2. **SSH will use SSH_ASKPASS** (password `alpine`) instead of the interactive
   `./aio.sh ssh`: no sshpass installed, no host keys, and scripted one-shot
   commands need non-interactive auth. OpenSSH 10.6 honors
   `SSH_ASKPASS_REQUIRE=force`. Fallback: run commands over the serial console
   PTY (session 56933).
3. **Safety**: no guest-state backup needed — M0 is observation-only and the
   disks are worktree-local copies; the main worktree retains untouched
   originals as the reference state.

## Boot log

### Boot #1 — 2026-12-24, session 56933 (PTY), log: logs/serial.log

Launch (worktree root, identical to run-ios12.sh --log minus the sudo fsck):

```
./xnu-qemu-arm64-master/aarch64-softmmu/qemu-system-aarch64 \
  -machine "iPhone6splus-n66-s8000,kernel-filename=$PWD/firmware/kernelcache.release.n66.out,dtb-filename=$PWD/firmware/DeviceTree.n66ap.im4p.out,driver-filename=$PWD/xnu-qemu-arm64-tools-master/aleph_bdev_drv/bin/aleph_bdev_drv.bin,qc-file-0-filename=$PWD/hfs.main,qc-file-1-filename=$PWD/hfs.sec,kern-cmd-args=debug=0x8 kextlog=0xfff cpus=1 rd=disk0 serial=3,xnu-ramfb=on" \
  -cpu max -m 6G -display gtk \
  -chardev "stdio,id=ios12_serial,mux=on,signal=off,logfile=$PWD/logs/serial.log" \
  -serial "chardev:ios12_serial" -monitor "chardev:ios12_serial"
```

Early output (matches 2026-12-23 baseline):
- FIPSPOST_KEXT: all 14 tests PASSED (170 ms)
- AppleCredentialManager init/start: true; ACMRM restricted mode force=0
- `AppleS8000IO::start: chip-revision: A0`, TCC phys addr 0x202240000
- `AppleKeyStore starting (BUILT: Oct 17 2018 20:34:07)`
- `AppleSEPKeyStore::start: _sep_enabled = 1` (no SEP ROM timeout strings —
  same degrade-don't-fail behaviour as baseline)

## Observations

Full detail in the Boot #1 / Boot #2 sections at the end of this file; headline
observations (all reproduced on 2 independent boots):

1. **SpringBoard (pid 35) spawns, runs substantially (userT ≈ 5.6–5.8 s,
   pageIns ≈ 5800, rss ≈ 6.3 MB), registers frontmost, then its main thread
   blocks forever in a synchronous `mach_msg` receive.** Symbolized SB-side
   frames show deep-init work (icon-info loading, settings migration,
   dispatch_once singletons) before the block; the block is a 3-deep sync
   request/reply pattern into the dyld shared cache ending at mach_msg.
   Serial shows NO SB spawn/crash/exit lines; no SB crash reports exist.
2. **Eleven launchd-spawned xpcproxy children freeze at boot with zero
   progress** (pids 19,26,31,38,43,52,60,62,85,86,87 = atc, seld,
   identityservicesd, backboardd, sharingd, mobile.lockdown, bluetoothd,
   CommCenter, apsd, cloudd, geod): userT=0, pageIns=0, rss=16552, TH_WAIT,
   identical kernel continuation 0x10070F3E94, per-child wait ports in the
   boot-time port region. They never executed a single instruction and never
   exec'd their target daemon — for the entire 25+ min observation (boot #1)
   and 14+ min (boot #2).
3. **Every regular launchd-spawned daemon ran fine** — including lsd (pid 70,
   inside the frozen pid range), notifyd, cfprefsd, ReportCrash ×2,
   UserEventAgent, mediaserverd, assistantd, locationd, securityd, … ⇒ the
   freeze is specific to the xpcproxy-activation path, not boot load or
   launchd spawning generally.
4. **A late xpcproxy activation completes**: pid 105 was xpcproxy at 00:23
   (boot #1) and had exec'd symptomsd by 00:25 (userT 0.38 s, rss 1.46 MB).
5. **74+17 bug_type-288 stackshot dumps** (boot #1 + boot #2): assistantd,
   mediaserverd, wcd, accountsd all "timed out connecting to
   identityservicesd" — boot-time consumers stalling on sync connects to the
   frozen daemon. Flood timing near-identical across boots (first dump
   00:03:27 vs 00:03:33).
6. **Serial baseline** (both boots): launchd asserts +65484/0x1e ×4,
   +186880/0x9, +186772/0x9, +66188/0x9; logd SIGTRAP+respawn; mediaserverd
   SIGSEGV; UserEventAgent SIGSEGV; ASEProcessing.framework missing ×4; SB
   plist lint (HideUntilCheckIn ×3). No panics.
7. **ioreg** (boot #1): disp0 DT node present but compatible scrubbed
   (KEEP_COMP); IOMobileFramebuffer service exists; dart-disp0 present; AGX
   = firmware nub only (no AGX device); IOSurfaceRoot present; NO
   multitouch/digitizer; backlight = AOP function node only.
8. **Debugging-side anomalies**: `ps` and foreground `launchctl list` hang
   (process-enumeration stall; stuck `ps` procs sit in TH_UNINT); guest `tunnel`
   (pid 20) spun ~46% of the single vCPU on boot #1; no RTC (clock 1970);
   `/` read-only; no /proc; dropbear sessions lack /iosbinpack64 in PATH.
9. **Disks clean**: fsck.hfsplus -p reports no corruption before either boot
   and after the final stop ⇒ storage corruption is not the freeze cause.

## Hypotheses vs verified facts

### Verified facts (evidence-backed)

- **H1 confirmed**: SpringBoard is spawned-and-hung (alive, frontmost, pid
  stable, main thread blocked in mach_msg receive, stack stable across 20+ min
  and across 2 boots). NOT H2 (never spawned — it ran 5.6 s of user code),
  NOT H3 (respawn loop — pid/frontmost stable, no crash reports).
- Root blocker: boot-time xpcproxy-activation freeze (11 services incl.
  backboardd + identityservicesd); zero user progress; identical kernel wait
  point; reproducible.
- Mechanism chain: frozen daemons ⇒ endpoints registered but no server ⇒
  sync IPC consumers block (SB, no effective timeout ⇒ permanent hang) or time
  out (assistantd/mediaserverd/wcd/accountsd ⇒ 288 flood).
- Freeze is NOT: disk corruption (fsck clean), general launchd spawn failure
  (dozens of daemons ran), global xpcproxy breakage (late activation worked),
  CPU starvation alone (frozen children never ran at all; TH_WAIT not runnable).

### Hypotheses (unverified — M1 targets)

- **SB's blocked sync call targets backboardd via BackBoardServices** (prime
  suspect; eShard iOS-14 precedent needed a "BackBoardServices wait" patch for
  the same white-screen hang) — alternative: identityservicesd. Exact framework
  unresolved (needs the 1.26 GB shared cache to symbolize cache frames
  [2,9495684] etc.).
- Frozen children are stuck (a) at execve start (vnode/pager wait on
  /usr/libexec/xpcproxy) or (b) in an activation-handoff mach wait before
  exec; the shared kernel continuation 0x10070F3E94 + per-child ports fit
  both. Needs kernel stack trace (gdbstub) + kernel symbols to resolve.
- The freeze may involve a host-mediated operation (guest-socket/qemu_call
  channel, roadmap RPC caveat) stalling under the boot-time activation burst;
  the late single activation (pid 105) succeeding fits a concurrency/burst
  trigger. Unproven.
- `ps`/foreground-launchctl hang (TH_UNINT process-enumeration stall) may
  share a root cause with the freeze (same in-kernel resource) — unproven.
- `tunnel` CPU spin (boot #1, ~46% vCPU) is an anomaly worth confirming on
  next boot (expected aio.sh helper? should it be throttled?).

## Diagnosis & next steps

### Diagnosis (final)

**SpringBoard fails as H1 — spawned-and-hung — and the root blocker is a
reproducible boot-time freeze of xpcproxy-activated daemon spawns.**

On every boot, launchd forks 11 xpcproxy children for on-demand services
(atc, seld, identityservicesd, backboardd, sharingd, mobile.lockdown,
bluetoothd, CommCenter, apsd, cloudd, geod). Each child wedges in the kernel
before executing a single instruction (TH_WAIT, identical continuation
0x10070F3E94, zero page-ins, per-child boot-region mach ports) and never
exec's its daemon. Every regular launchd-spawned daemon starts fine, and a
late single xpcproxy activation (symptomsd) completes — so the defect is
specific to the boot-time xpcproxy-activation path.

SpringBoard itself launches, initializes deeply (icon info, settings
migration, singletons — symbolized frames), then blocks forever in a
synchronous mach request/reply whose peer is one of the never-started
daemons — most likely backboardd via BackBoardServices (eShard precedent:
identical white-screen hang patched for "BackBoardServices wait");
identityservicesd is the alternative. Four other daemons hit the same frozen
identityservicesd and time out (74+17 stackshot dumps). The hang is silent on
serial (no SB crash/exit), matching H1 exactly.

### Blocker list (M1+ inputs — full detail in section G)

1. xpcproxy activation freeze at boot (root; wait point unnamed — needs kernel
   symbols/gdbstub).
2. SB sync call lacks an effective timeout (robustness; eShard-style patch).
3. Process-enumeration stall (ps/foreground launchctl hang, TH_UNINT).
4. Serial baseline failures (logd SIGTRAP, mediaserverd/UserEventAgent
   SIGSEGV, ASEProcessing missing, launchd asserts).
5. `tunnel` vCPU spin (boot #1).
6. Environment limits (no RTC, read-only /, no /proc, restricted dropbear PATH).

### Next steps (post-M0 — NOT to be auto-continued)

1. **M1 kernel-side diagnosis of the freeze**: reboot QEMU with gdbstub
   (`-s`), kernel-backtrace a frozen xpcproxy thread; identify the function at
   0x10070F3E94 (check kernelcache symbols / xnu source). Discriminating
   experiments: manual late activation of a frozen service (expect completion,
   like pid 105); activation-burst reduction; inspect hw/arm/xnu.c host-call
   channel for blocking-under-concurrency (roadmap RPC caveat).
2. **Confirm SB's blocked target**: optional — pull the 1.26 GB dyld shared
   cache, symbolize cache frames ([2,9495684], [2,9298500], [2,392965152/248],
   [2,60073564], [2,87674720/980], [2,87980544], [2,10875816/672]) to name the
   framework (BackBoardServices vs IS vs other). Not required to start M1.
3. **Fix sequencing** (for the implementation goal): making xpcproxy
   activation work at boot is the critical path for SpringBoard; SB's missing
   timeout is a worthwhile robustness patch regardless; display/GPU/touch work
   (M2+) remains separate per roadmap (ioreg facts in section A of Boot #1
   notes + observation 7 above bound that scope).

### Repo state

- M0 made **no repository code changes** (observation-only milestone, as
  required). Deliverables: this document + `logs/` evidence (gitignored).
- **2026-12-24 reorg:** all research notes now live in `notes/` (moved out of
  the repo root). The 3 pre-existing tracked notes are staged as renames;
  this file + `WORKTREE_CHECKLIST.md` are untracked.
- Commit (user runs git manually; one commit covers the reorg + M0 docs):
  `git add notes/NOTES-M0-diagnosis.md notes/WORKTREE_CHECKLIST.md && git commit -m "docs: move research notes into notes/ and add M0 SpringBoard diagnosis"`

### Boot #1 continued — guest inventory via SSH (host 2026-12-24 ~16:45)

**SSH PATH gotcha (resolved):** dropbear sessions get PATH=/usr/bin:/bin only.
/bin on this system is minimal (df, ps, tunnel only). The real userland is
/iosbinpack64/bin (bash, cat, ls, date, sleep, launchctl, ...) and
/iosbinpack64/sbin (dmesg, ifconfig, ping, shutdown, ...). ALWAYS
`export PATH=/iosbinpack64/bin:/iosbinpack64/sbin:/usr/bin:/bin:/usr/sbin:/sbin`
first (first inventory attempt failed purely because of this; archived as
logs/m0-boot1-path-diag.txt).

**Guest mounts (from `mount`):**
- `root_device on / (hfs, local, read-only)` — system volume is READ-ONLY
- `/dev/disk1 on /private/var (hfs, local, nodev, nosuid, noatime)` — data rw
- `devfs on /dev`
- No /proc mount (ls: No such file or directory), no /etc/mtab.

**Console evidence (from logs/serial.log):** last console input was
`echo CONSOLE-ALIVE; ps -ax` (guest 00:23). echo returned; ps NEVER returned
and no prompt reappeared → **`/bin/ps` hangs**, second process-enumeration
command to hang after `launchctl list`. (My Ctrl-C attempts via the PTY did
not register — write_stdin could not deliver a raw 0x03; console shell is
still blocked on ps. Harmless; SSH is the working channel.)

**CRASH REPORTER FINDING — the big one:**
`/var/mobile/Library/Logs/CrashReporter/` contains ~75 files named
`stacks-1970-01-01-HHMMSS.mmm.ips`, each ~170–186 KB, owned
mobile:_analyticsusers, plus one 0-byte dotfile `.stacks-1970-01-01-000349.270.ips`.
Timeline (guest clock): burst of 13 files 00:03:27–00:03:31, then pairs/triples
every few seconds through 00:14, then exactly one at **00:23:44.602** (186 KB —
the largest; same guest second as the dropbear "Exit (root): Disconnect
received" line) and one at 00:25:45.246. Nothing after.
- No SpringBoard *crash* .ips anywhere (system dir has only empty Baseband/
  Panics subdirs) → argues AGAINST a plain crash/respawn loop (H3).
- "stacks" samples repeating on a schedule smell like a hang-diagnostics
  mechanism sampling stuck processes — contents NOT yet analyzed.
- Fetching two samples (00:03:27.452 burst + 00:23:44.602) to logs/ next.

**SpringBoard plist** (/System/Library/LaunchDaemons/com.apple.SpringBoard.plist,
binary; partially decoded from cat output): Label com.apple.SpringBoard,
UserName mobile, ProgramArguments=[/System/Library/CoreServices/SpringBoard.app/
SpringBoard], RunAtLoad set, EnableTransactions/EnablePressuredExit/
HighPriorityIO/EmbeddedHomeScreen keys present, ~30 MachServices entries most
flagged HideUntilCheckIn + ResetAtClose (matches the 3 HideUntilCheckIn lint
notices in serial). POSIXSpawnType appears to be "SApp"/interactive-ish.
Note: no KeepAlive visible in the decode — if truly absent, a spawned-then-
exited SpringBoard would NOT be respawned by launchd (relevant to H1 vs H3).

**/tmp:** only MediaCache, com.apple.wifivelocity, fseventsd-uuid. No
SpringBoard runtime artifacts there.

**/Library/Logs:** AppleSupport, Baseband, CrashReporter (Baseband+Panics),
OTACrashCopier, mediaserverd (all dirs, contents pending).

### Boot #1 — STACKSHOT ANALYSIS (the diagnosis core) — host 2026-12-24 ~17:00

The ~75 `stacks-*.ips` files are **bug_type 288 "stacks" reports** (full-system
stackshots) generated by the OS when a daemon **times out connecting to
identityservicesd** (reason strings: "mediaserverd timed out connecting to
identityservicesd" @00:03:27, "assistantd timed out connecting to
identityservicesd" @00:23:44, etc.). identityservicesd is **ABSENT from every
snapshot** → it never came up → every IS client timeout spawns a new stackshot.
This is the source of the file flood, NOT crashes.

Fetched two samples: `logs/m0-boot1-stacks-000327.ips` (00:03:27, 77 procs)
and `logs/m0-boot1-stacks-002344.ips` (00:23:44, 81 procs).

**VERDICT DATA — SpringBoard state:**
- **pid 35, procname SpringBoard, present and IDENTICAL pid in both snapshots
  20 guest-minutes apart** → spawned by launchd (H2 DEAD), no respawn loop
  (H3 DEAD). Same pid + same stack ⇒ **H1 CONFIRMED: spawned-and-hung**.
- flags: ["foreground"], frontmost: 1, frontmostPids: [35] — launchd/stackshot
  consider it the foreground UI process.
- Resident ~6 MB, pageIns ~5900, userTimeTask 4.26s (00:03) → 5.61s (00:23):
  it DID run ~5.5s of CPU during early boot, then stopped making progress.
- **Main thread: TH_WAIT, waitInfo "mach_msg receive on port 0x… name 0x603"**,
  QOS_CLASS_USER_INTERACTIVE.
- **The 27-frame main-thread stack is BYTE-IDENTICAL between the two
  snapshots** (same continuation [0, 68837667924]) ⇒ permanently stuck, same
  call site, 20 minutes.
- Frame decoding (validated against binary sizes; guest ASLR is disabled):
  - image 11 = **SpringBoard itself** (uuid fb21a555-…, vmaddr 0x100000000,
    all frame offsets < 12,233,584 = file size; letter "P").
  - image 2 = **dyld shared cache** (uuid 0920c647-…, vmaddr 0x180000000,
    letter "S"; frame offsets up to 0x2bb68a10 ≈ 733 MB — cache-sized).
  - image 1 = kernel/trap bucket (uuid 0, "A"); bottom frame [1, 0].
  - Main-thread chain (outermost→innermost): kernel trap ← cache
    [2,9563060] (thread start) ← SB [11,2028016] ← SB [11,2030088] ← SB
    [11,2034876] ← SB [11,6453004] ← SB [11,55168] ← cache [2,9495684] ←
    cache [2,9298500] ← SB [11,6449200] ← SB [11,6449448] ← SB [11,77448] ←
    **cache [2,9495684] ← cache [2,9298500] (SAME PAIR, 2nd)** ← cache
    [2,392965152] ← SB [11,3126308] ← SB [11,3126788] ← SB [11,3127668] ←
    cache [2,392965248] ← cache [2,60073564] ← cache [2,87674720] ← cache
    [2,87674980] ← cache [2,87980544] ← cache [2,10875816] ← cache
    [2,10878672] (mach_msg trap; PC).
  - Pattern: the SAME cache function pair (9495684→9298500) appears **3×**
    interleaved with SpringBoard frames — a synchronous request/reply style
    call (xpc_connection_send_message_with_reply_sync / dispatch_sync flavor)
    issued repeatedly, with the innermost blocked in mach_msg **waiting for a
    reply that never comes**.
- Anomaly: main-thread id differs between snapshots (363 → 366) although the
  stack/continuation are identical and user time accumulated (4.2→5.5 s);
  GCD worker threads churn (418+462 → 472). Possibly thread re-creation or a
  stackshot enumeration quirk — flagged, not yet explained.
- Other processes in snapshot 2: **two hung `ps` (pid 101, 106)** + blocked
  console bash (91) — the ps hang is captured live; logd respawned (65→104
  after the SIGTRAP); securityd (89), xpcproxy (105) appeared; **backboardd
  and identityservicesd absent from BOTH snapshots**.

**Blocker list so far (boot #1):**
1. SpringBoard main thread blocked forever in mach_msg (stack above); most
   plausible target: a reply from backboardd/BackBoard service or an IS/XPC
   service that never starts in this environment (backboardd + identityservicesd
   both absent). Symbolization of the cached frames still pending.
2. identityservicesd never runs → infinite bug_type 288 stackshot flood
   (also pollutes /var/mobile/Library/Logs/CrashReporter).
3. backboardd never runs (no process at all).
4. launchd asserts: +65484/0x1e, +186880, +186772, +66188/0x9 (serial).
5. logd SIGTRAP crash + respawn; mediaserverd + UserEventAgent SIGSEGV.
6. ASEProcessing.framework missing (×4 bootstrap failures: accountsd,
   datamigrator, installd, CleanupPreparePathService).
7. `ps` and `launchctl list` HANG the calling shell (process-enumeration
   stall) — diagnosis tooling impaired; stacks prove it live.
8. No IOKit display/GPU/touch/backlight services (KEEP_COMP scrub, by
   construction) — expected, but bounds what "SpringBoard works" can mean
   until M2–M5 land.

**Still to do for M0:** fetch ALL stacks files + tabulate reasons; ioreg dump;
launchctl dump attempt; check whether a dyld shared cache exists in-guest
(needed to symbolize image-2 frames); 2–3 boot reproducibility (TODO#2).

### Boot #1 — ROOT BLOCKER FOUND: frozen xpcproxy children (host ~17:20)

**launchctl list** (background-redirect trick worked; guest pid 230, took
~minutes; dump = `logs/m0-boot1-launchctl-list.txt`, 9670 B):
- `35  0  com.apple.SpringBoard` — running, status 0.
- `38  0  com.apple.backboardd` — launchd believes it is RUNNING.
- `31  0  com.apple.identityservicesd` — same.
- `68 -11 com.apple.mediaserverd` — last exit -11 (SIGSEGV) ✓ serial.
- `104 0 com.apple.logd` — respawned ✓.

**BUT the kernel stackshots name pids 31/38 "xpcproxy", not the daemons.**
On iOS, launchd spawns XPC services via xpcproxy, which execs the real daemon.
Snapshot process lists: pid 31 = xpcproxy, pid 38 = xpcproxy, and 9 more
boot-time xpcproxies (19, 26, 43, 52, 60, 62, 85, 86, 87) — ALL frozen in an
IDENTICAL state: userT=0.000 s, pageIns=0, rss=16552 (minimum), single TH_WAIT
thread, 2 degenerate [1,0] frames, same continuation 0x10070f3e94, waitEvent
ports clustered at 0x115a0e7e66xxxxxx. **They were forked/spawned and never
executed a single instruction — the daemons were never exec'd.**
Stuck pid → service map (from launchctl pid column):
19=atc, 26=seld, 31=identityservicesd, 38=backboardd, 43=sharingd,
52=mobile.lockdown, 60=bluetoothd, 62=CommCenter, 85=apsd, 86=cloudd,
87=geod.
A LATER xpcproxy (pid 105 = com.apple.symptomsd, ~00:25) IS TH_RUN with a real
6-frame stack (frames at 0x100033bf4/0x10001c648/0x10001b53c/0x100015044) →
the xpcproxy mechanism itself is not globally broken; the boot-time spawn batch
specifically stalls. (symptomsd itself also not yet exec'd — launchctl says
105=symptomsd, stackshot still says xpcproxy.)

**Consequence chain (evidence-backed):**
launchd registers the mach service endpoints for these jobs, but no server
process ever takes the receive rights → messages queue unanswered →
- SpringBoard (pid 35, exec'd fine, 5.5 s CPU, frontmost) main thread blocks
  forever in mach_msg receive (27-frame stack identical across snapshots;
  port changed 0x354222a653b0ecb7→0x115a0e7e6684acbf and thread id 363→366
  between snaps while stack+continuation stayed identical → wait/retry loop in
  the same code path, ~1.3 s CPU consumed in between).
- assistantd/mediaserverd/wcd/accountsd time out connecting to
  identityservicesd → 73 bug_type-288 stackshot flood.

**Frame-addressing decode (validated):** image 1 = "A" bucket carrying
ABSOLUTE vmaddrs (e.g. xpc105 frames 0x100033bf4 = xpcproxy code near its
0x100000000 base); image 2 = dyld shared cache @0x180000000 (offset frames);
image 11 = SpringBoard @0x100000000 (PIE, preferred base confirmed by
llvm-readobj: __text 0x10000518C size 0x6A7434; binary 12,233,584 B, STRIPPED
— only __mh_execute_header defined; 2744 undefined imports remain).

**ioreg dump (works fast, rc=0; `logs/m0-boot1-ioreg.txt`, 2644 lines, 165
services):** disp0 DT node present with full props (device_type
"display-subsystem", reg, 5 IRQs, function-lcd_enable/frame_swap) but
compatible SCRUBBED to "~~~~~~~~~~~~"; an **IOMobileFramebuffer service
instance EXISTS** (id 0x1000001d7, IOUserClientClass
IOMobileFramebufferDeviceUserClient); dart-disp0 present; backlight = AOP
function node with calibration props (compatible scrubbed) but ZERO
AppleARMBacklight instances; AGXFirmwareKextG5P present (firmware loader nub
only — no AGXGroup/AGXAccelerator); IOSurfaceRoot (IOCoreSurfaceRoot) present;
NO multitouch/digitizer services; no displaypipe. (Refines earlier "ZERO
IOKit display" claim: an IOMFB service nub exists, but nothing drives it and
no GPU/touch/backlight services exist.)

**Still pending:** SB stack symbolization via disassembly+imports; xpcproxy
binary fetch + xpc105 stack interpretation; 2nd/3rd boot reproducibility
(TODO#2 freeze triage); final verdict writeup.

### Boot #1 — SB stack SYMBOLICATION + full process-table analysis (host ~17:20–17:45)

#### A. Method + base-address verification

- Fetched guest SpringBoard binary over SSH → `logs/m0-boot1-SpringBoard.bin`
  (12,233,584 B, stripped). Its LC_UUID = `fb21a555-30ce-39b9-b33f-26c6776e1f47`
  = **exactly image 11** in the stackshots' `binaryImages` → image 11 is
  SpringBoard, load base 0x100000000 (PIE preferred base; guest ASLR off).
- `binaryImages` format = [uuid, address, type]. Notables: image 0 = kernel
  (addr 0xffffffe000000000, type "U"); image 1 = UUID 0, addr 0, type "A" =
  **unattributable bucket** (frames that match no known image; offset 0 =
  "no frame"); image 2 = dyld shared cache @ 0x180000000 (type "S"); ~70 type
  "P" PIEs, nearly all reported at preferred base 0x100000000 (stackshot
  reports preferred bases; actual slides not recoverable from the dump).
- Guest xpcproxy fetched → `/tmp/m0-scratch/xpcproxy.bin` (58,960 B,
  UUID 489fb9b8-784f-3bc1-90d1-892f3e52b0f6). **Its UUID is absent from
  binaryImages** — the frozen children never mapped xpcproxy code (see B).
- Symbolization tooling (host): llvm-objdump disasm windows at each frame;
  `__stubs` (12-byte stubs) → `__la_symbol_ptr` slots → lazy-bind names
  (1003 entries); objc selectors resolved by chasing adrp+ldr pointer loads
  into `__objc_methname`/`__cstring`. Scripts/outputs: `/tmp/m0-scratch/`
  (`sym.py`, `sb-frames-symbolized.txt`, `stubs.txt`, `lazybind.txt`).

#### B. SpringBoard main thread — symbolized (pid 35, frontmost=1)

waitInfo (both later snapshots): `mach_msg receive on port 0x115a0e7e6684acbf`.
27 frames, innermost = mach_msg trap in the shared cache. SB-side frames
(return addresses, resolved via disassembly at the call site):

| frame | SB offset | call site / context |
|---|---|---|
| #24 | 0x1EF1F0 | ret after local call; window shows `CFNotificationCenterAddObserver`, `[… preferredLanguages]`, retain/store/release |
| #23 | 0x1EFA08 | ret after local call 0x1001F002C; window shows `[… defaultManager]` + os_log |
| #22 | 0x1F0CBC | `b` right after `[… migrateSettings]` objc_msgSend |
| #21 | 0x62770C | ret after `[… sharedInstance]`; function is a dealloc sibling (`[super dealloc]` epilogue above) |
| #20 | 0xD780 | ret after `dispatch_once` (block @ 0x1008B03A0) |
| #19 | 0x626830 | ret after `[Class alloc]`→`init` (classref 0x100AEF0A0); kdebug 0x2B843018 |
| #18 | 0x626928 | ret after `[… sharedInstance]` (classref 0x100AEF460); `prototypingDefaults` in window |
| #17 | 0x12E88 | ret after `dispatch_once` (block @ 0x10088A528) |
| #16 | 0x2FB974 | ret after `[… sharedInstance]` (classref 0x100AEF1A8); `mainBundle` in window |
| #15 | 0x2FB604 | ret after `[x19 _loadDefaultIconInfo]` objc_msgSend |
| #14 | 0x2FB424 | ret after `[Class alloc]`→`init` (classref 0x100AEF460); kdebug 0x2B843010 |

Cache-side frames (unresolved without the 1.26 GB shared cache): the pair
`[2,9495684]→[2,9298500]` occurs **3× interleaved with SB frames**, plus
`[2,392965152]`, `[2,392965248]`, `[2,60073564]`, `[2,87674720]`,
`[2,87674980]`, `[2,87980544]`, `[2,10875816]`, `[2,10878672]` (PC = mach_msg
trap). Pattern = a synchronous request/reply path (framework → libxpc → mach
IPC) entered three times from SB init code.

**Interpretation (fact-based):** SpringBoard is NOT stuck at exec or early
dyld — it ran substantially (userT 5.6 s, pageIns 5821, rss 6.3 MB at 00:25)
through icon-info loading, settings migration and singleton setup, then
blocked forever in a synchronous mach_msg receive whose reply never comes.
The repeated sync-call pattern + frozen-daemon set ⇒ the reply peer is one of
the never-started xpcproxy-activated daemons. **Prime suspect: backboardd
(pid 38, frozen) via BackBoardServices** — the eShard precedent (iOS 14)
needed a "BackBoardServices wait" patch for exactly this white-screen
SpringBoard hang (NOTES-springboard-investigation.md ~508-512);
identityservicesd (pid 31, frozen) is the alternative. Exact framework needs
the shared cache (optional deep-dive, see H3).

SB thread identity churn: 00:03 snapshot = thread 363 on port
0x354222a653b0ecb7; 00:23 AND 00:25 = thread 366 on port 0x115a0e7e6684acbf,
byte-identical 27-frame stack. One-time transition between 00:03–00:23
(NOT a repeating retry loop), stable since. Thread IDs 363→366 with workers
418/462→472 churning implies XNU thread-id reuse or an SB-side watchdog that
re-created the blocked thread; pid/frontmost stable throughout. Not
diagnostic for M0; recorded for completeness.

#### C. Frozen xpcproxy children — deep dive (THE root blocker)

Eleven launchd-spawned children (pids 19, 26, 31, 38, 43, 52, 60, 62, 85, 86,
87 = atc, seld, identityservicesd, backboardd, sharingd, mobile.lockdown,
bluetoothd, CommCenter, apsd, cloudd, geod per launchctl PID column) are
**byte-identical in every snapshot (00:03, 00:23, 00:25)**:

- `userTimeTask = 0`, `pageIns = 0`, `rss = 16552` (minimum),
  `pageFaults = 91–93` (≈all COW: `copyOnWriteFaults = 15`), single thread
  `TH_WAIT`, **identical continuation `[0, 0x10070F3E94]`** (kernel image).
- `waitEvent` = a **distinct mach port per child**, all in the boot-time port
  region `0x115a0e7e66xxxxxx` — the same region as SB's blocked reply port
  `0x115a0e7e6684acbf`.
- `userFrames = [[1,0],[1,0]]` = no user frames (image 1 = unattributable).
- procname still `xpcproxy`; xpcproxy's UUID absent from binaryImages.

**pageIns = 0 is decisive: not one code or data page was ever demand-paged in
the child ⇒ it never executed a single user instruction** (xpcproxy's own
__text is only 8.9 KB; even libc text from launchd's resident cache pages
would have shown some progress). The children are stuck in the kernel either
(a) at the very start of `execve("/usr/libexec/xpcproxy")` — procname set
from the path before any page-in — or (b) in an activation-handoff mach wait
before exec. All 11 share one kernel continuation ⇒ systematic, not random.

Contrast — the working late activation: pid 105 was `xpcproxy` at 00:23
(TH_RUN, userT 7.6 ms, rss 114 KB; its 00:23 stack addresses 0x100015044→
0x10001B53C→0x10001C648→0x100033CF4×2 span 126 KB — too large for xpcproxy,
in the unattributable "A" bucket ⇒ transient mid-exec capture, not
diagnostic) and **by 00:25 it had exec'd `symptomsd`** (userT 0.38 s,
rss 1.46 MB, 2 threads TH_WAIT). So the xpcproxy path *can* complete — it did
for a late, single activation.

#### D. Full process table (00:25 snapshot, 81 procs) — what ran vs froze

**Every regular launchd-spawned daemon ran fine** — including ones spawned in
the same boot window as the frozen batch: fseventsd(6), coreauthd(7),
assistantd(8), routined(10), mstreamd(11), mediaremoted(12), misd(13),
wifivelocityd(14), healthd(15), configd(16), WirelessRadioManagerd(17),
powerd(18), wifid(22), familynotificationd(24), mobiletimerd(27),
softwareupdated(29), installd(30), syslogd(33), wcd(34), wirelessproxd(37),
askpermissiond(39), magicswitchd(40), dropbear(41), timed(42), locationd(44),
imagent(45), containermanagerd(46), assertiond(47), cloudpaird(48),
mobilewatchdog(49), ptpd(50), OTACrashCopier(51), AppleCredentialManagerDaemon
(53), aggregated(54), budd(56), navd(57), rapportd(58), fairplayd.H2(61),
notifyd(64), **ReportCrash(66, userT 8.8 s)**, cfprefsd(67), mediaserverd(68),
distnoted(69), **lsd(70 — pid sits inside the frozen range and ran fine)**,
dmd(71), coresymbolicationd(72), MobileGestaltHelper(73), awdd(74),
UserEventAgent(75), accountsd(76), datamigrator(77), pfd(78), nanoregistryd
(79), nehelper(80), aslmanager(81), MobileSoftwareUpdate(82), followupd(83),
MobileInstallationHelper(84), **ReportCrash(88, userT 9.8 s)**, securityd(89),
logd(104, respawned), symptomsd(105).

⇒ **The freeze is specific to the xpcproxy-activation path at boot time, not
to launchd spawning generally, and not to boot-time load per se.**

Anomalies noted (not blockers, recorded): `tunnel` (pid 20) has accumulated
userT 698 s ≈ 46% of one vCPU since boot (spinning — possible vCPU contention
on this 1-cpu guest); the two `ps` invocations (pids 101, 106 — from the
console's hung `ps -ax`) sit in **TH_UNINT** (uninterruptible wait — process
enumeration stalls in-kernel, consistent with the earlier `ps`/foreground
`launchctl list` hangs); logd respawned (65→104).

#### E. Stackshot flood — corroboration

74 `bug_type:288` dumps in `/var/mobile/Library/Logs/CrashReporter`
(00:03:27 → 00:25:45 guest): reasons = assistantd ×34, mediaserverd ×26,
wcd ×8, accountsd ×5 — **all "timed out connecting to identityservicesd"**
(verified by grep over `logs/m0-boot1-stacks-all.txt`). These four daemons
themselves ran fine (userT > 0); they stalled on *synchronous connects to the
frozen identityservicesd*, and the watchdog stackshot-dumped them. The flood
**stopped at 00:25:45 — the same minute symptomsd exec'd** (retry budget
exhausted / symptom handling unblocked). This proves the mechanism end-to-end:
frozen xpcproxy-activated daemon ⇒ boot-time consumers block or time out on
sync connects. SpringBoard's call differs only in having no (or a much longer)
timeout ⇒ permanent hang instead of a 288 dump.

#### F. Refined verdict (still pending boot #2 reproducibility)

- **H1 CONFIRMED** — SpringBoard spawned, ran substantially, frontmost, pid
  stable (35) across 20+ min, main thread blocked in a synchronous mach_msg
  receive that never completes. NOT H2 (never spawned), NOT H3 (respawn loop).
- **Root blocker: boot-time xpcproxy activation freeze.** 11 services'
  xpcproxy children stuck in-kernel before executing any instruction
  (continuation 0x10070F3E94, per-child boot-region mach ports, zero page-ins)
  for the entire 25+ min observation; includes backboardd (38) and
  identityservicesd (31). Late single activations complete (pid 105 →
  symptomsd). Regular launchd spawns all completed.
- **Consequence chain:** endpoints registered by launchd but no server ever
  execs → SB's synchronous IPC (most likely BackBoardServices→backboardd,
  eShard precedent; IS alternative) never gets a reply → permanent hang;
  assistantd/mediaserverd/wcd/accountsd time out to IS → 74-dump flood.
- Serial baseline shows NO SpringBoard spawn/crash/exit lines and no panics —
  the hang is silent, exactly as H1 predicts.

#### G. Blocker list (inputs to M1+ scoping)

1. **xpcproxy activation freeze at boot** (root). Wait point unknown: kernel
   continuation 0x10070F3E94 shared by all 11; needs kernel symbols / kernel
   stack trace (QEMU gdbstub) to name the wait function. Suspects: execve-path
   vnode/pager wait, activation-handoff mach message never delivered, or a
   host-mediated (guest-socket/qemu_call) operation stalling under the boot
   burst (roadmap RPC caveat).
2. **SB's synchronous call has no effective timeout** ⇒ permanent hang even
   when the peer is dead (secondary; cf. eShard white-screen = timed-out but
   progressing SB).
3. **Process-enumeration stall** (`ps`/foreground `launchctl list` hang,
   TH_UNINT) — separate emulator-side issue (sysctl/proc_info path); hampers
   debugging, must be worked around (background+poll, SSH).
4. Serial baseline failures (already documented): logd SIGTRAP+respawn,
   mediaserverd SIGSEGV (launchctl status -11), UserEventAgent SIGSEGV,
   ASEProcessing.framework missing ×4, launchd asserts +65484/0x1e, +186880,
   +186772, +66188/0x9.
5. `tunnel` (pid 20) spinning (~46% of the single vCPU) — background anomaly;
   verify whether it is expected (aio.sh SSH helper) and whether it should be
   throttled/fixed for cleaner experiments.
6. Environment limits: no RTC (clock 1970), `/` read-only HFS, no /proc,
   dropbear sessions get PATH=/usr/bin:/bin only (real userland in
   /iosbinpack64/bin+sbin).

#### H. Next steps

1. **Boot #2 reproducibility run** (runbook TODO#2): stop VM, `fsck.hfsplus
   -p`, reboot identical command, re-verify: same 11 pids frozen (launchctl +
   fresh stackshot if the IS-timeout flood recurs), SB frontmost+hung, serial
   baseline identical. Record last serial line; 2–3 boots if cheap.
2. **M1 kernel-side diagnosis of the freeze**: boot QEMU with gdbstub
   (`-s`), attach gdb, kernel-backtrace a frozen xpcproxy thread; identify the
   function at 0x10070F3E94 (check kernelcache symbol availability / xnu
   source in repo). Discriminating experiments: manual late activation of a
   frozen service (expect: completes, like pid 105); spawn-burst reduction;
   inspect hw/arm/xnu.c host-call channel for blocking-under-concurrency.
3. **Optional deep-dive**: pull the 1.26 GB dyld shared cache from the guest,
   symbolize the SB cache frames ([2,9495684] etc.) to name the exact
   framework SB waits in (BackBoardServices vs IS vs other). Not required for
   the M0 verdict.
4. Fix sequencing (for the post-M0 goal): making xpcproxy activation work at
   boot is the critical path; SB's missing timeout is a robustness patch
   (eShard-style) worth having regardless; display/GPU work (M2+) remains
   separate per roadmap.

### Boot #2 — reproducibility run (host ~17:45–18:00, session 63763)

Runbook TODO#2 ("repeat across 2–3 boots → freeze triage"). Procedure:
stopped boot #1 VM (SIGTERM, clean), preserved its serial as
`logs/m0-boot1-serial-final.log` (27,723 B), ran `fsck.hfsplus -p` on both
disks as user jigsaw — **hfs.main: no repairs; hfs.sec: "appears to be OK"**
⇒ *disk corruption is NOT the freeze cause* (boot #1's earlier unclean stop
had left minor orphan damage; boot #2's stop left none). Rebooted with the
identical QEMU command; serial → `logs/serial.log`, preserved as
`logs/m0-boot2-serial-final.log`.

#### Results — failure mode is byte-identical across boots

1. **Serial baseline identical**: same launchd asserts (+65484/0x1e ×4,
   +186880/0x9, +186772/0x9, +66188/0x9, UUID 3BF1C569), same SpringBoard
   plist lint lines at 00:01:10 (HighPriorityIO, HideUntilCheckIn ×3,
   "constantly running"), same logd SIGTRAP / mediaserverd SIGSEGV /
   UserEventAgent SIGSEGV, same ASEProcessing-missing set (accountsd,
   datamigrator, installd, CleanupPreparePathService). **Zero SpringBoard
   spawn/crash/exit lines in either boot** — H1-consistent silence. (Boot #2
   added one benign "hfs: Removed 1 orphaned / unlinked files" line.)
2. **Deterministic PID allocation**: launchctl (completed *instantly* this
   time — boot #1's minutes-long stall correlates with its two stuck `ps`
   processes in TH_UNINT, see D) shows the same PIDs: atc=19, seld=26,
   identityservicesd=31, SpringBoard=35, backboardd=38, sharingd=43,
   mobile.lockdown=52, bluetoothd=60, CommCenter=62, lsd=70, apsd=85,
   cloudd=86, geod=87; symptomsd=`-` (on-demand, not yet activated at 00:10).
   Saved: `logs/m0-boot2-launchctl-list.txt`.
3. **IS-timeout stackshot flood recurred with near-identical timing**: 17 new
   dumps, guest 00:03:33 → 00:14:23+ (boot #1: first dump 00:03:27). Var
   partition persists across boots, so the directory held 74 boot #1 files +
   17 boot #2 files = 91. Reasons identical ("assistantd timed out connecting
   to identityservicesd", etc.).
4. **Frozen xpcproxy pattern identical** (dump `logs/m0-boot2-stacks-001022.ips`
   at guest 00:10:22): same 11 pids, userT=0, pageIns=0, rss=16552,
   TH_WAIT, **same kernel continuation 0x10070F3E94**, per-child wait ports in
   boot #2's boot-region port space (0xb3142dfe…, vs boot #1's 0x115a0e7e…).
5. **SpringBoard hang identical + persistent**: pid 35, frontmost=1, thread
   366 (already 366 by 00:10 — boot #1's 363→366 transition happens early),
   mach_msg receive on port 0xb3142dfed31a9303, **27-frame stack byte-identical
   to boot #1's** (incl. thread-id pattern and GCD-worker continuations).
   Second dump (`logs/m0-boot2-stacks-001423.ips`, guest 00:14:23): same
   thread, **same port**, same stack, userT frozen at 5.79 s (zero CPU progress
   00:10→00:14); all 11 xpcproxies still frozen; backboardd(38)/
   identityservicesd(31) still userT=0.

⇒ **M0 reproducibility bar met with 2 boots** (byte-identical failure mode:
serial, PIDs, frozen set, kernel continuation, SB stack, stackshot reasons,
flood timing). A 3rd boot would add nothing. VM stopped afterward; disks fsck
clean. **M0 COMPLETE.**
