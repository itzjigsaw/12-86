# Worktree Setup Checklist — before the SpringBoard goal

Date: 2026-12-24. Temporary working doc (untracked); safe to delete once the goal starts.

## Status (latest)
- [x] Step 3 — artifact copy DONE + verified 2026-12-24: every size matches source, hfs.main and
  hfs.sec exactly 6442450944 bytes, prebuilt qemu-system-aarch64 (4.2.0) runs, `git status` clean
  (only this checklist file untracked), /home free 119G → 95G. Log: /tmp/worktree-copy.log (no FAILs).
- [x] Step 1 — user committed+pushed roadmap/notes: `f98e988` "Add SpringBoard roadmap and
  investigation notes" (6 files, +3,415 lines) is tip of main and origin/main.
- [x] Step 2 — branch `springboard` created here, tracking origin/main at f98e988 (roadmap + notes
  now tracked in this worktree).
- [ ] Step 4 — smoke boot: optional; can fold into goal M0.

## Current state (verified)

- This worktree: `/home/jigsaw/.codex/worktrees/17b3/ios12-qemu`, clean, detached HEAD at
  `c3a6726` (= v0.4.2 = `main` tip).
- Main worktree: `/home/jigsaw/ios12-qemu` on `main`, up to date with `origin/main`, but with
  **uncommitted research artifacts** (see step 1).
- Previous SpringBoard research goal is COMPLETE. Deliverables exist only in the main worktree:
  - `docs/SPRINGBOARD_ROADMAP.md` (1,777 lines, 15 sections, milestones M0–M7) — **never committed**
  - `NOTES-springboard-investigation.md` (994+ lines, all 6 subagent reports)
  - older notes: `NOTES-framebuffer-to-serial.md`, `NOTES-ssh-kex-investigation.md`
  - uncommitted edits: `docs/STATUS.md`, `docs/TODO.md`
- **Storage (corrected):** `/` is at 84% (33G free), but that's the *system* partition — the
  project lives under `/home`, a separate 271G partition with **119G free**. A full ~24G artifact
  copy is fine (leaves ~95G on /home). Use `rsync -a --partial` (resumable) since this machine has
  crashed mid-task before.
- Locked `sep-feasibility` worktree at `ccc90f9` — unrelated, leave alone.

## Step 1 — USER: commit + push the research artifacts (from main worktree, fish-safe)

The roadmap exists as an untracked file only. Commit it before anything else. Explicit paths only
(never `git add .` — `.claude/` must stay out).

```
cd /home/jigsaw/ios12-qemu
git add docs/SPRINGBOARD_ROADMAP.md NOTES-springboard-investigation.md NOTES-framebuffer-to-serial.md NOTES-ssh-kex-investigation.md docs/STATUS.md docs/TODO.md
git commit -m "Add SpringBoard roadmap and investigation notes"
git push origin main
```

Optional: `git fetch --tags` to sync the v0.5.x tags.

## Step 2 — CODEX: point this worktree at the new main tip

After the push lands:

```
git -C /home/jigsaw/.codex/worktrees/17b3/ios12-qemu fetch origin
git -C /home/jigsaw/.codex/worktrees/17b3/ios12-qemu switch -c springboard origin/main
```

## Step 3 — CODEX: copy runtime artifacts into this worktree (full copy, ~24G)

All of these paths are gitignored; `git status` must stay clean after copying (verify). Copy from
`/home/jigsaw/ios12-qemu/` with `rsync -a --partial` (resumable if interrupted).

**Copy everything:**

| Path | Size | Why |
|---|---|---|
| `firmware/` | 7.9G | VM firmware; needed to boot |
| `downloads/` | 3.1G | the 16B92 IPSW — keeps re-prepare possible without network |
| `hfs.main` | 6.1G | prepared guest disk — worktree gets its OWN copy, so SpringBoard experiments can't touch main's |
| `hfs.sec` | 6.1G | second guest disk, same reasoning |
| `xnu-qemu-arm64-master/` | 583M | QEMU source + **prebuilt** `aarch64-softmmu/qemu-system-aarch64`; the goal modifies this tree |
| `darwin-xnu/` | 79M | XNU source reference/patches |
| `xnu-qemu-arm64-tools-master/` | 12M | tooling |
| `.cache/` | 217M | iosbinpack, tunnel, dropbear keys, iOS SDKs |
| `.tools/` | 284K | ldid |
| `symbols.nm` | 228K | symbol index |
| `.aio.conf` | 4K | settings (incl. serial-logging toggle) |

**Skip:** `.claude/` (never copy or commit); `logs/` optional (32K, regenerates).

Result: ~24G added → /home free goes 119G → **~95G**. No symlinks, no shared-state coupling: the
two worktrees are fully independent. (Supersedes the earlier symlink plan — /home has room.)

## Step 4 — VERIFY the worktree is goal-ready

1. `git status` clean (every copied path must be covered by `.gitignore` — confirm none show up
   as untracked).
2. Prebuilt QEMU binary present and runnable: `xnu-qemu-arm64-master/aarch64-softmmu/qemu-system-aarch64 --version`
3. Smoke test (optional but recommended): one boot via `./aio.sh run` (or `run --log` →
   `logs/serial.log`), confirm framebuffer + serial + `./aio.sh ssh` (password `alpine`) work from
   this worktree.

## Step 5 — USER: create the goal

Suggested framing (roadmap §5.4/§11 sequence): first goal = **M0 (observe/diagnose)** — boot the
current guest with serial logging, capture what SpringBoard actually does/fails at — then the M2
diagnostic boot (DT un-scrub + `gpu=0`). Not "all of SpringBoard" in one shot; M0→M7 is the map.

Key technical anchors (details in `docs/SPRINGBOARD_ROADMAP.md` + `NOTES-springboard-investigation.md`):
- `gpu=0` bootarg exists in the 12.1 kernelcache (AGXk); removed in iOS 14.
- disp0 `adbe0,s8000`: 6 windows, first reg `0x206200000`/0x100000; sgx `gpu,s8000` @
  0x100000000+0x1e0000000; touch `multi-touch,n66,2` spi2 @ 0x20A088000/0x4000, IRQ 0x8e via
  phandle 0x18 (gpio). eShard `agx-trusted` does NOT apply to 12.1.
- QEMU KEEP_COMP scrub allowlist: `hw/arm/xnu.c:33-36`; ramfb is host-side mirror only
  (`xnu_ramfb.c`); guest ASLR off → fixed-address patches viable.
- Inferno `apple_displaypipe_v2` port is protocol-level reuse (TrungNguyen1909/qemu-t8030),
  independent of the Aleph line; AGPL-vs-MPL-2.0 licensing flag (roadmap §13 R9).

## Safety rules for this session

- Non-destructive only; nothing in the main worktree gets modified or deleted (main worktree is
  read-from only, for symlinks).
- User runs git manually (fish shell — single-line `git commit -m`, never heredocs).
- Save findings incrementally to md files (this file + roadmap/NOTES).

## M1 status (2026-12-24/25, goal session)

- M1 (Guest Image Integrity) implemented + validated on branch `springboard`
  (base `b0a7b9a`). Full details, evidence, and repro:
  `notes/NOTES-M1-implementation.md`; artifacts under `logs/m1-analysis/`
  (logs/ is gitignored — referenced by path, same policy as M0).
- Changed/added: `bin/prepare-ios12-vm.sh` (containers/Bundle/Application +
  APFS_ROOT passed to verifier), `bin/run-ios12.sh` (clock-sync hook,
  IOS12_CLOCK_SYNC), `bin/verify-ios12-guest.py` (source-integrity audit +
  M1 checks), NEW `bin/sync-guest-clock.sh`, NEW
  `bin/verify-ios12-runtime.sh`, NEW `notes/NOTES-M1-implementation.md`.
- Environment facts learned (reproduction aids):
  - apfs-fuse works unprivileged AND inside a privileged alpine container
    (`apk add apfs-fuse`; /dev/fuse; firmware raw reachable at /w/firmware).
  - Full host-side verify in one command:
    `PYTHONPATH=bin python3 bin/verify-ios12-guest.py <main> <sec> 1 <apfs-root>`.
  - Guest tooling: dropbear PATH is /usr/bin:/bin with NO ls/cat/awk; use
    /iosbinpack64/bin/{ls,cat,date,launchctl}; ownership via `ls -nd`.
  - `launchctl list` in the guest must be backgrounded with a DONE marker on
    a per-run unique path (stale runs otherwise poison the poll); enumeration
    took minutes during early M0 boots, <15 s on a settled M1 boot.
  - Headless boot: fsck both disks as user, then run-ios12.sh's QEMU args
    directly (sudo fsck aborts the script); keep the stdio chardev alive with
    a fifo writer (avoid `pkill -f` patterns that match your own shell).
- VM state after M1: stopped, port 2222 free, both disks fsck rc=0.
