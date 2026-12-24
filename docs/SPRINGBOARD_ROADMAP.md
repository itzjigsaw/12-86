# SpringBoard roadmap — iOS 12.1 in 12*86

> **Status: complete — final** (started 2026-12-23; consolidation finished
> 2026-12-24). All six subagent reports are folded in: SEP (Wegener),
> userspace (Averroes), GPU/graphics (Popper), touch (Feynman), QEMU board
> audit (Kierkegaard), and external prior art (Noether). This document is a
> research and planning deliverable; no implementation work is included.
>
> Goal: establish exactly what must be done to get the real iOS 12.1 (build
> 16B92, n66ap / iPhone 6s Plus / S8000) SpringBoard running in the Aleph QEMU
> fork. SpringBoard does **not** currently run; this document claims nothing
> beyond the evidence cited.

## 1. Executive summary

12*86 boots a real iOS 12.1 kernel and launchd in QEMU and reaches an
interactive root shell over serial/SSH. launchd registers and loads the full
daemon set, including `com.apple.SpringBoard`, but SpringBoard produces no
observable UI and no console output: the machine emulates only a UART, an
arch timer, a text RAM framebuffer, two Aleph block disks, and a
Darwin↔Linux socket bridge. There is no Apple GPU, no display controller, no
touchscreen, no AIC interrupt controller, and no SEP — and the device-tree
pipeline actively scrubs the compatibles most IOKit drivers match on.

Prior art says a usable SpringBoard is reachable without real hardware for
the blocked subsystems. eShard reached a working SpringBoard on iOS 14 by
patching SEP consumers and stubbing graphics and touch in a fork of
TrungNguyen1909/qemu-t8030 — the same repository ChefKiss Inferno descends
from (provenance verified 2026-12-24; Inferno boots iPhone 11/t8030 to
SpringBoard with a simulated SEP and lists its S8000 — this project's SoC
family — machine as WIP, "boots, doesn't restore, no UI"). Note the
lineage: 12*86's Aleph QEMU base and the qemu-t8030 line are
**independent** projects; the reusable value is protocol-level (mailbox
APIs, IOKit chain findings, device-model designs), not code drops. The
recommended path (§4–§11) is the eShard-style consumer-patching approach
for SEP, a software-rendering strategy for graphics, a minimal virtual
SPI-multitouch device for input (§6.5 design of record), and targeted
userspace/activation mitigations — with a fake SEP mailbox responder
(Inferno `sep-sim` design) as a fallback if kernel-side SEP waits prove to
block boot or SpringBoard.

The single most valuable new lever found in this investigation: the iOS 12.1
kernelcache **still honors a `gpu=0` bootarg** that eShard documented as
removed in iOS 14 (§5.1). The recommended graphics sequence (§5.4) is
therefore a cheap diagnostic boot first (un-scrub `adbe0,s8000`/`gpu,s8000`
+ `gpu=0`, capture which kext dies), then port Inferno's open-source
`apple_displaypipe_v2` display device + backlight and apply eShard-style
QuartzCore software-render patches — full AGX/GPU emulation is rejected as
disproportionate (§5.4 option 4).

## 2. Current emulator capabilities

Confirmed by source inspection (file:line cited) and the latest boot log
(`logs/serial.log`, 2026-12-23):

### Works today

- **CPU/kernel boot**: ARM64 TCG, real 16B92 kernelcache
  (`kernelcache.release.n66.out`, Mach-O arm64 PIE, XNU 4903.222.5), real
  n66ap device tree; FIPS POST all-passed, `AppleS8000IO` started, chip
  revision A0.
- **Storage**: Aleph block driver → two HFS+ disks; root mount falls back
  from APFS (error 79) to HFS+ `PeaceB16B92` on disk0; `/private/var` on
  disk1 mounts later in boot.
- **Console**: `serial=3` routes all `/dev/console` output to the emulated
  Samsung UART → host terminal as plaintext; optional logging to
  `logs/serial.log` (v0.3.0).
- **Text framebuffer**: `xnu-ramfb=on` gives XNU's *video console* a RAM
  framebuffer (`xnu_define_ramfb_device()` + `xnu_get_video_bootargs()`,
  `hw/arm/n66_iphone6splus.c:357-360`); GTK shows boot text. It is a
  **QEMU machine property, not a kernel bootarg** (QEMU's comma-splitting
  separates it from `kern-cmd-args`; the guest echo confirms boot-args
  without it, `serial.log:65`), pull-model (`gfx_update` pulls guest RAM
  on refresh), geometry 600×800 linesize 1800, with a known `V_DEPTH 16`
  vs RGB888 inconsistency (`xnu_fb_cfg.h:8-12`). This is a QEMU-side text
  surface — **not** an IOKit display device; guest userspace has no
  rendering surface (see §5).
- **Kernel addressing stability**: the kernel runs at its preferred VA
  `0xFFFFFFF000000000` with **no slide**, and kernel patch #4 zeroes the
  userland slide (`parse_machfile`) — **userland ASLR is off**, giving
  fixed addresses for all 16B92 patches (QEMU-side kernel patches and
  eShard-style userspace patching alike).
- **Networking/SSH**: guest-services socket bridge (Darwin↔Linux socket
  translation, `hw/arm/guest-socket.c` + local patch
  `patches/0001-linux-guest-socket-compat.patch`) → guest tunnel →
  Dropbear; `./aio.sh ssh` verified working (password auth succeeded in
  `logs/serial.log`).
- **launchd**: patched launchd (instruction patch, re-signed with project
  `ldid`) boots the full iOS 12.1 daemon set; console Bash job, tunnel and
  Dropbear jobs installed by `bin/prepare-ios12-vm.sh`.

### Partially works / stubbed

- **SEP**: device-tree SEP nodes survive parsing but lose their
  `compatible` strings — `macho_dtb_node_process` overwrites every
  compatible not in the `KEEP_COMP` allowlist (`hw/arm/xnu.c:33-36`: only
  `uart-1,samsung`, `N66AP/iPhone8,2/AppleARM`, `wdt,s8000/s5l8960x`,
  `arm-io,s8000`); `backlight` nodes are additionally removed
  (`REM_NAMES`). No SEP MMIO device, no SEP interrupts. Guest evidence:
  `AppleSEPKeyStore::start: _sep_enabled = 1` but `AppleMobileApNonce`
  fails nonce save/generate (`e00002ca` I/O error); `keybagd` job removed
  by prep; `SepUpdateTimer` job rejected by launchd ("cannot be loaded on
  this hardware"); `ASEProcessing.framework` is **missing from the image**
  (accounts, datamigrator, installd bootstrap failures in serial.log).
- **Secure world**: `has_el2=false`, `has_el3=false`, `smc` NOP-ed
  (`hw/arm/n66_iphone6splus.c:397,399,244`).
- **SpringBoard itself**: launchd registers `com.apple.SpringBoard`
  ("constantly running" notice, 00:01:10 in serial.log) and the executable
  is present on disk (`bin/verify-ios12-guest.py:147-151` asserts it), but
  the log shows no SpringBoard launch, crash, or output. Failure-mode
  analysis is complete (§7.2): most probable is a hang in early
  graphics/BackBoard init (H1); the M0 runbook (§12.1) proves it in-guest.

### Entirely missing (real DT identities now pinned — DTB inventory 2026-12-24)

- **Display controller**: real node `/arm-io/disp0` = `adbe0,s8000`
  (`device_type=display-subsystem`, `dart-disp0`/`mapper-disp0` children,
  `mipi-dsim`→`lcd,pinot` panel chain) — compatible scrubbed, no model.
  The guest still sees a **name-matched but driver-less** `disp0`
  IORegistry service: AppleARMPE publishes DT node *names*, and names
  survive scrubbing — the Aleph bdev driver already exploits this pattern
  for block devices (§9.3). Reusable for a virtual display.
- **Apple GPU**: real node `/arm-io/sgx` = `gpu,s8000`
  (`device_type=sgx`, `metal-standard=0x100` → Metal-capable stack) —
  scrubbed, no model; no AGX path exists.
- **Backlight**: dual `backlight,lm3539` controllers (i2c0/i2c2) +
  top-level `/backlight` service node (`use-AAP=1`,
  `dual-backlight-controllers=1`) — names/devices actively removed
  (`REM_NAMES`).
- **Touchscreen**: real node `/arm-io/spi2/multi-touch` =
  `multi-touch,n66,2` (Apple-custom N1/C1 generation, 3D Touch, SPI bus)
  + top-level `buttons` node — scrubbed; full IOKit chain and design of
  record in §6.
- **RTC**: **no RTC node exists in the DTB at all** — the 1970 clock is
  structural, not a scrubbing artifact.
- AIC interrupt controller (devices today signal via the `qemu_call`
  coprocessor channel or polled RAM buffers; the only live IRQ wire is
  GTIMER→FIQ).
- SEP hardware emulation of any tier.

## 3. Current SpringBoard blockers

Ordered by confidence, from `logs/serial.log` + board source + docs:

1. **No graphics path for userspace (confirmed structural).** The text
   ramfb serves XNU's kernel video console only; SpringBoard/CoreAnimation
   need an IOKit graphics device + IOSurface + a render path. Whatever
   SpringBoard does today, it cannot draw. Real hardware now identified:
   `disp0`=`adbe0,s8000` (display-subsystem + DART/IOMMU children +
   `mipi-dsim`→`lcd,pinot` panel) and `sgx`=`gpu,s8000`
   (`metal-standard=0x100`); the 12.1 kernelcache still honors a `gpu=0`
   bootarg (removed in iOS 14); §5 ranks the options and gives the
   recommended sequence.
2. **No input path (confirmed structural → now fully mapped).** No touch
   controller or multitouch IOKit service exists; the real chain
   (`AppleSamsungSPI` → `AppleMultitouchSPIN66`/`N1SPI` →
   `MultitouchHID.plugin` → IOHID digitizer → backboardd) and the
   minimal-device design of record are in §6.
3. **SEP consumers broken (confirmed evidence).** Missing
   `ASEProcessing.framework` (a pipeline gap the prep scripts do *not*
   cover — their rsync fallback handles SEPProcessing/SpringBoard only,
   §9.5c), failing `AppleMobileApNonce` (`e00002ca`), absent `keybagd`,
   SEP-dependent kexts unable to attach after compatible scrubbing.
   Which of these *hard-block* SpringBoard vs degrade it: §4.5/§7.3 give
   the evidence-based ranking; M0 confirms in-guest.
4. **Activation / Setup Assistant (resolved as non-blocking for launch).**
   An unactivated iOS 12.1 device runs Setup Assistant as the front app —
   activation gates the *usable* UI, not the launch (§7.4). Real
   activation is impossible today (AP-nonce failure + no verified
   outbound net + 1970 clock); eShard's setup-skip prefs trick is the
   precedent, 12.1 schema to be derived (M5).
5. **Daemon instability (observed).** `mediaserverd` and
   `UserEventAgent-System` SIGSEGV; `logd` SIGTRAP; recurring launchd
   internal assertion failures (`launchd + 65484 … 0x1e`,
   `launchd + 186880/186772/66188 … 0x9`) possibly tied to the launchd
   instruction patch (§13 R3); err-138 hardware-gated rejections
   (`SepUpdateTimer`, `iomfb_bics_daemon`) show the class of failures
   any GPU/SEP-gated service will hit.
6. **Intermittent boot freezes before shell (known issue, cause
   unknown).** `docs/TODO.md` item 2; plausibly related to the Aleph
   driver's `waitForMatchingService`/`IOSleep` ordering hacks and the
   RPC robustness caveats (§9.2); M0 triages across boots.

## 4. SEP requirements and approaches

Evidence labels used throughout this document: **[C]** confirmed
(inspected directly), **[S]** strongly supported (multiple independent
sources agree), **[H]** hypothesis, **[U]** unknown.

### 4.1 What the Secure Enclave is on this device

**[C]** n66ap (iPhone 6s Plus, S8000) pairs the application processor with
a SEP on the same die. The device tree describes it at `/arm-io/sep`
(`compatible=iop,s8000`, `device_type=sep`, reg `0xda00000` →
`0x20DA00000` with the arm-io base, IRQs 98–101 via AIC phandle `0x10`)
with child nub `/arm-io/sep/iop-sep-nub` (`iop-nub,sep`) (DTB inventory,
`notes/NOTES-springboard-investigation.md`). The SEP runs its own OS (SEPOS),
exposes an A7IOP-V2-style mailbox API, and owns: the device keybag /
data-protection class keys, the pairing-identity key used by
lockdownd/usbmuxd trust, the AP nonce used for Apple device registration,
biometrics (Mesa / Touch ID), and attestation services.

### 4.2 Current emulator state [C]

- `hw/arm/xnu.c` `KEEP_COMP` (xnu.c:33-36) scrubs every compatible not in
  the four-entry allowlist, including `iop,s8000`, `iop-nub,sep`,
  `iop-nub,rtbuddy-v2` and `aic,1` (Wegener DTB audit; re-confirmed in the
  2026-12-24 inventory). No SEP MMIO device and no SEP IRQ wiring exists
  in QEMU; `has_el2=false`, `has_el3=false`, `smc` NOP-ed
  (`n66_iphone6splus.c:397,399,244`).
- Boot log (`logs/serial.log`): `AppleSEPKeyStore::start: _sep_enabled = 1`
  but **no** "SEP ROM timeout" / "no SEP endpoint" strings — the kexts
  start and degrade instead of hard-failing on attach.
  `AppleMobileApNonce` fails `_saveNonceInNVRAM` / `_generateNonce` with
  `e00002ca` (I/O error).
- `bin/prepare-ios12-vm.sh` (and `patch-ios12-vm.sh`) remove
  `com.apple.mobile.keybagd.plist`; `verify-ios12-guest.py` asserts its
  absence and the presence of the SpringBoard + SEPProcessing binaries.
- launchd rejects `com.apple.SepUpdateTimer` and
  `com.apple.iomfb_bics_daemon` with err 138 ("cannot be loaded on this
  hardware") — hardware-personality checks failing against the scrubbed DT.
- `ASEProcessing.framework/ASEProcessing` is referenced at runtime by
  accountsd, datamigrator, installd and CleanupPreparePathService but is
  **absent from the prepared image** (present in the APFS source volume,
  4 string hits) — a guest-preparation pipeline loss, not a QEMU issue.

### 4.3 iOS 12.1 SEP-dependent components (firmware census) [C]

Kernel (kernelcache strings, Wegener): `AppleSEPManager-378.220.2`,
`AppleSEPKeyStore-639.220.5`, `AppleSEPCredentialManager-226.220.4`,
`AppleMesaSEPDriver-496.220.8` (Touch ID; `AppleBiometricServices` →
Mesa), `AppleMobileApNonce`. Failure-mode strings present in the
kernelcache: "SEP ROM timeout - no response", "SEP ROM boot panic",
"UNKNOWN SEPOS", "Failed to initialize SEP", "no SEP endpoint",
"Create keybag failed". Mailbox endpoints: EP_CONTROL/BOOTSTRAP/ART_SAVE/
XART/L4INFO (+ debug/HILO/pairing/testing). `IONVMeFamily` carries an
`NVMeSEPNotifier` personality (IOProviderClass `AppleSEPManager`), but our
storage is Aleph HFS+, not AppleNVMe, so that path does not gate boot.

Ramdisk (`048-32651-104.dmg.out`, Wegener): `seputil` (AppleSEPUtil; refs
`/arm-io/sep`, `sep-firmware.img4`, "No SEP present", "Timeout trying to
connect to the SEP"), `MobileKeyBag.framework` (KBLoad*, KBGetSEStuff()
failed, "failed to derive SE passcode", `aks_*`), `libFDR.dylib` +
FDRSealingMap.plist (Find My Device / FDR sealing), PurpleReverseProxy.
No SEP kexts and no keybagd job in the ramdisk.

Userspace consumers: lockdownd (pairing keybag), the securityd/keybag
chain (MobileKeyBag), accountsd/datamigrator/installd (ASEProcessing),
mobileactivationd (AP nonce), and SpringBoard/SpringBoardFoundation auth
paths (eShard patched these on iOS 14).

### 4.4 Three approaches (baseline: docs/SEP-FEASIBILITY.md)

**Goal A — real SEP emulation. Closed as a project goal.**
Requires SEP ROM + SEPOS firmware images, A7IOP mailbox emulation, an AIC,
and EL2/EL3 (or equivalents). Inferno's S8000 machine (`s8000.c`:
`s8000_create_aic()`, `s8000_create_sep()`) wires DT interrupts and maps
reg, but its SEP-firmware load is a literal `// TODO`; full SEP emulation
exists only for t8030 and only when both `sep_rom` and `sep_fw` are
supplied **[C, Wegener via GitHub API, 2026-12-23]**. Even with a public
S8000 SEP firmware dump (e.g. mwpcheung/AppleSEPFirmware, repo verified
live 2026-12-24; contents not inventoried **[U]**), bootloader/
attestation semantics remain unknown. Effort very high; payoff for
SpringBoard: none beyond Goal B/C. **Not recommended.**

**Goal B — protocol-compatible SEP stub (fake mailbox responder).**
Design reference: Inferno `sep-sim.c` (AGPL-3.0; QEMU-derived, so GPL
interaction matters): AppleA7IOP device, V4-modern/V2-legacy modes,
endpoints bootstrap/control/keystore/ART/pairing/xART/HILO/log/
discovery, KeystoreIPCHeader 0x54 **[C, Wegener]**. For S8000 this means
an A7IOP-V2 responder that answers keybag/nonce queries deterministically
**[H: feasible; Inferno refuses data encryption under sim on t8030, so
class-key semantics would need custom work]**. License constraint:
Inferno is AGPL-3.0, this project is MPL-2.0 — copying code needs license
analysis; re-implementing from observed behavior avoids it **[S]**.
Value today: only if kernel-side SEP waits are proven to block boot or
SpringBoard. Current evidence says they do not (§4.2: kexts start and
degrade; no ROM-timeout strings) **[S]**. **Fallback, not first move.**

**Goal C — consumer patching (eShard-style). RECOMMENDED.**
eShard reached a working SpringBoard on iOS 14/t8030 in a same-lineage
QEMU fork without real SEP **[C, blog P1/P2 fetched + verified live
2026-12-24]**:

- The lockdownd pairing private key lives in the SEP keybag; eShard
  injected shellcode in place of a useless function to read a
  pre-generated keypair from the filesystem, plus "trust computer /
  unlocked" patches (P1).
- Setup Assistant was skipped via a written preferences state
  (purplebuddy) and `com.apple.datamigrator` waits were patched out (P2).
- `mobileactivationd` / auth paths were patched where they gated the UI (P2).

12.1 deltas that make this *easier* than iOS 14: S8000/A9 is arm64 with
**no PAC** (t8030/arm64e needed the PAC-aware QEMU 8.2.1 port); the dyld
cache is `arm64`; but all code offsets differ, so patches must be
re-derived per-build (this project already re-signs with `ldid`) **[S]**.
Prerequisite fix regardless of approach: restore `ASEProcessing.framework`
in the image pipeline (restore block of `prepare-ios12-vm.sh`, ~:379-388)
**[C]**.

### 4.5 Minimal SEP change set for "SpringBoard launches" [S→H]

1. Keep DT SEP nodes scrubbed; keep keybagd disabled (status quo).
2. Fix the ASEProcessing.framework copy loss (pipeline).
3. **Observe first** (milestone M0, §11): confirm via in-guest
   `ioreg` / `launchctl list` / crash logs which consumers actually block
   SB, before patching anything.
4. Patch lockdownd keypair sourcing (locate the eShard site in the 16B92
   binaries) — needed for trust/pairing UX, not for SB launch itself.
5. Patch MobileKeyBag SEP dependencies only if boot/SB waits for keybag
   unlock **[U: iOS 12.1 always-on data-protection behavior untested here]**.
6. Patch SpringBoard/SpringBoardFoundation auth paths only if they gate
   the first UI (eShard needed this on 14).
7. Treat activation as out of scope for "SB launches": an unactivated
   device runs Setup Assistant as the front app, not a blank hang **[S]**.

### 4.6 What will still NOT work without real SEP [S]

Touch ID / biometrics, passcode-protected data protection (class keys),
iServices / Apple ID token flows, NFC / Apple Pay, AP-nonce-based device
registration (real activation), FDR sealing correctness. These are
explicitly outside the "minimum launch" and "usable SB" tiers of this
roadmap; they belong to the "complete experience" tier, and even there
some are effectively impossible without a real or near-real SEP.

## 5. GPU and graphics requirements

Source: Popper GPU/graphics investigation (final report 2026-12-24; full
text preserved in `notes/NOTES-springboard-investigation.md`), with the display/GPU
device-tree windows re-parsed directly from
`firmware/DeviceTree.n66ap.im4p.out` this session (authoritative numbers
below supersede the approximate list in the raw report). eShard Parts 1–2
and Inferno `s8000.c`/`boot.c`/`apple_displaypipe_v2.c` were fetched and read.

### 5.1 The real n66ap display/GPU pipeline [C]

Device tree (`/arm-io/*`, parsed from the firmware DTB this session; reg
values are offsets from the arm-io base `0x200000000`):

- **Display controller** `/arm-io/disp0` = `adbe0,s8000`
  (`device_type=display-subsystem`): `reg` is 0x60 bytes = **six (addr,size)
  u64 pairs** — `0x206200000` (size `0x100000`), then four `0x8000`-sized
  windows at `0x206400000`, `0x206440000`, `0x206480000`, `0x2064C0000`, plus
  a small tail region at `0x206500000`. Interrupts `{0x8c, 0x8f, 0x90, 0x91,
  0x92}` via AIC (interrupt-parent phandle `0x10`); `iommu-parent` →
  `dart-disp0`/`mapper-disp0` (`dart,s8000`/`iommu-mapper`, its own two
  `0x4000` windows + IRQs `0x8d`/`0x8e`). Children/neighbors: `scaler0`,
  `mipi-dsim`→`lcd,pinot` panel (1080×1920 path).
- **GPU** `/arm-io/sgx` = `gpu,s8000` (`device_type=sgx`): two reg windows
  `0x100000000` and `0x1e0000000` (each `0x100000`); interrupts
  `{0xaa…0xae}` via AIC; **`metal-standard=0x100`**, `opengl-standard=0x300`,
  plus PowerVR-PVS tuning props (`gpu-pwr-*`, `gpu-perf-*`) → Metal-first
  stack confirmed in DT.
- **Display PMU** `/arm-io/i2c0/display-pmu` = `display-pmu,chestnut`.
- **CLPC** `/arm-io/pmgr/clpc` = `clpc,s8000` (four `0x10000` windows;
  display-carveout power management).
- **Backlight**: `backlight,lm3539` on i2c0 and i2c2 (child compat
  `backlight,lm3534`) + top-level `/backlight` (`use-AAP=1`,
  `dual-backlight-controllers=1`).

The SoC is internally "S8000" throughout; the "PowerVR GT7600" marketing name
appears nowhere in firmware (single-sourced via Wikipedia, §8/§15 — cosmetic).

The iOS 12.1 kernelcache driver stack (strings — verified):

- **AGXG5P.kext** (com.apple.AGXG5P v128.37): IOClass `AGXAcceleratorG5P_C0`,
  IOProviderClass `AppleARMIODevice`, IONameMatch `gpu,s8000`/`gpu,s8003`,
  IOMMatchCategory IOAcceleratorES, IOGLESBundleName AppleMetalGLRenderer,
  **MetalPluginName `AGXMetalA9`**; symbols AGXA9Device, AGXAccelerator,
  AGXFamilyAccelerator, AGX3DChannelGen1, AGXCLChannel, AGXCommandBuffer; plus
  **AGXFirmwareKextG5P** (firmware handshake via `requestFirmwareBinary`) and
  AGXCompilerService.
- **Display controller driver** **AppleH8ADBE0.kext** (v140.0), personality
  AppleADBE0-8970X: IOClass `AppleMobileADBE0`, IONameMatch
  `adbe0,t7000`/`adbe0,t7001`/`adbe0,s8000`, + BacklightMatching on
  `backlight-control=true` — the kext that would claim `/arm-io/disp0`.
- **Framebuffer stack**: **IOMobileFramebuffer v166.1.12** (source paths
  `Kernel/AppleCLCD/AppleMobileADBE0.cpp`,
  `Kernel/AppleDisplayPipe/AppleDisplayPipe.cpp`; the H7 pipe file is A11+, not
  ours), **IOMobileGraphicsFamily v331.1.12**, IOAcceleratorFamily2 v2.0.0
  (deps IOSurface 52.x, AppleM2ScalerCSCDriver), AppleS8000CLPC,
  **AppleLMBacklight** (IONameMatch `backlight,lm3534`/`lm3539`/`lp8559`,
  IOProviderClass `AppleARMIICDevice`), AppleChestnutDisplayPMU.
- darwin-xnu open source contains **zero** AGX/PowerVR/IOMFB code — the whole
  stack is closed and kernelcache-only.

**Key discovery — the `gpu=` bootarg EXISTS on 12.1** [C]: kernelcache strings
include `AGXk: Will%s start driver because you specified gpu=%d` and
`gpu=[0|1]: Start/Not start the GPU driver`. eShard documents this bootarg was
**removed in iOS 14** — it is present in 16B92. `gpu=0` should make the AGX
kext decline to start: the single most valuable new lever found in this
investigation (§5.4 option 3, §5.6 unknown 2, §11 M2 diagnostic gate).

### 5.2 What the guest has today [C]

- `xnu-ramfb` (machine property `xnu-ramfb=on`, validated
  `n66_iphone6splus.c:743`, wired :823-827; `ramfb_pa` stored in AllocatedData
  :357-360) calls `xnu_define_ramfb_device()` + `xnu_get_video_bootargs()`;
  `video_boot_args` is a field **inside** `xnu_arm64_boot_args` (`xnu.h:77-113`)
  — the same boot-args channel iBoot uses. Geometry `xnu_fb_cfg.h:6-12`
  (RAMFB_SIZE 0x2D4C00, 600×800, V_DEPTH 16, V_LINESIZE 1800; known
  `V_DEPTH 16` vs `PIXMAN_LE_r8g8b8` inconsistency).
- `xnu_ramfb.c` (141 lines): `gfx_update` copies guest RAM at `fb_pa` with
  `address_space_rw` → PIXMAN_LE_r8g8b8 → `dpy_gfx_replace_surface`/
  `update_full` → GTK. **Pure host-side mirror of guest RAM**: no DT display
  node involved, no IOKit device, no IOMFB/AGX/backlight/panel — the guest
  sees nothing graphics-related in IOKit.
- Board file: no gpu/agx/disp/dsim/clpc model anywhere (grep: 0 hits).
- The DTB pipeline scrubs everything display-related: `KEEP_COMP` (`xnu.c:33-36`)
  has 4 entries; every other compatible → `~`; `REM_NAMES`/`REM_DEV_TYPES`
  (`xnu.c:37-39`) additionally strip backlight names/device types. Today
  `gpu,s8000`, `adbe0,s8000`, `clpc,s8000`, `lcd,pinot`, `display-pmu,chestnut`,
  `backlight,lm353x` **never reach the kernel** — no kext can match even if
  QEMU modeled them.

**Conclusion**: the guest currently has **zero IOKit-visible display**; the
SpringBoard failure profile (§7.2 H1) is consistent with a hang in early
graphics/BackBoard init, and no graceful-degradation path is evidenced in 12.1.

### 5.3 Prior-art recipes [C — sources fetched and read this session]

**eShard (iOS 14, t8030) — the proven end-to-end recipe:**

- "Emulating the Apple Silicon GPU would be way too complex" → **software
  rendering** (Metal-call forwarding was tried and abandoned: "the road was
  still very long").
- QuartzCore (Ghidra): software rendering "would only be called as a fallback
  if no Metal renderer was available"; confirmed on a real jailbroken iPhone by
  patching QuartzCore: "UI was much slower, and had artifacts on parts which
  probably directly required Metal"; viable "for anything not using Metal or
  OpenGL directly (so basically all UIKit apps)".
- **Null-Metal-context segfault**: "even though QuartzCore uses its software
  renderer, it still has hardcoded reference to a Metal context… our context
  being null, SpringBoard would just segfault" → fixed by "carefully patching
  QuartzCore so that it doesn't use a Metal context anymore". Also patched
  vImage AMX-dependent ops to generic-ARM software versions.
- IOMFB kext has **two modes**: "a raw framebuffer at fixed hardware
  address… (early display)" and "a more complex API using registers to
  configure multiple planes and using dma to write surfaces data". Raw mode
  showed arbitrary ARGB surfaces but "when booting, that framebuffer was never
  written to by the system"; plane mode set up planes via registers "but then
  nothing happened" until remaining bugs were fixed; Apple logo + progress bar
  came from a fork "working on IOMFB support".
- **DTB "spoofing" = chip-id substitution**: GPU-compressed on t8030 but not
  t8015 → patched QEMU DTB "to pass 8015 as chip-id instead of 8030" → logo
  appeared. Property-level fix, not node fabrication.
- Part 2 (SpringBoard unblock): patched com.apple.datamigrator +
  BackBoardServices wait; SEP-dependent code (MobileKeyBag device-lock,
  SpringBoardFoundation user-auth, SpringBoard biometric); disabled CommCenter
  crash loop via launchctl → "a white screen finally showed up! … stable
  display with SpringBoard working"; idle-sleep patched away "in a few places:
  SpringBoardFoundation, backboardd, FrontBoard and the SpringBoard framework";
  **no emulated backlight hardware** → patched SpringBoard to keep the screen
  always on; touch injection requires impersonating the `AppleMultitouchDevice`
  IO service; PreBoard used as minimal backboardd test app; VNC for input.

**Inferno (open source, A9-class S8000 machine) — the porting candidate:**

- `hw/display/apple_displaypipe_v2.c` (13,299 B): TYPE_APPLE_DISPLAY_PIPE_V2
  sysbus device with a vram MemoryRegion (:40), scan-out via
  `framebuffer_update_memory_section` + `framebuffer_update_display`
  (:242-246) — registers+VRAM → GTK, strictly more than `xnu-ramfb`;
  constructor `adp_v2_from_node(AppleDTNode *node, MemoryRegion *dma_mr,
  AppleVideoArgs *video_args, uint64_t vram_size)` (:326-327). Also
  `apple_displaypipe_v4.c` (A12+), `apple_scaler.c`, `apple-gfx-pci.mm`/
  `apple-gfx-mmio.mm` (relevance unverified).
- `hw/arm/apple-silicon/s8000.c`: `s8000_display_create()` (:1297-1355) builds
  an ADP v2 from the **real** DT nodes `arm-io/disp0` + `arm-io/dart-disp0`/
  `mapper-disp0`, maps **6 MMIO windows** (`armio_base + reg[0,2,4,6,8,10]` —
  confirms our disp0 reg = 6 addr/size pairs), wires the interrupts prop to
  AIC, maps VRAM (`adp_v2_update_vram_mapping`); `s8000_create_backlight()`
  uses `lm-backlight.h` + Apple I2C; references `arm-io/i2c0`/`display-pmu`
  (:789).
- `boot.c:83-114` KEEP-list **preserves** `backlight`, `backlight,lm3539`,
  `disp0,t8030`, `display-pmu,chestnut`, `lcd,pinot`, `mipi-dsim-1,synopsys` —
  exactly the nodes our `xnu.c` scrubs.
- **No GPU emulation**: tree grep for agx/gpu/pvr/powervr matches only
  virtio-gpu*. Inferno = display pipeline + backlight emulated, GPU absent —
  consistent with a guest-side software-rendering path (their s8000 UI status
  unverified).

### 5.4 Ranked options and recommended sequence [S — ranked per §5.3 evidence]

| # | Option | Effort | Assessment |
|---|--------|--------|------------|
| 1 | **eShard-style guest software rendering + ported ADP-v2 display device** | **M** (weeks; porting + dyld-cache patching) | **Recommended path.** Risks: 12.1 QuartzCore fallback unverified (§5.6-1), ADBE0 plane/DMA protocol RE, AGX absence may break IOSurface-backed paths beyond QuartzCore. |
| 2 | Minimal fake IOKit display/accelerator stub | M–L | No evidence any 12.1 component accepts a stub provider without RE of match/init; higher risk (kext-land). |
| 3 | **DTB un-scrub only (diagnostic)** | **S** | Expected outcome: IOMFB/AGX kexts probe real-looking MMIO that doesn't exist → hang/panic; cheap high-information (which kext dies first; crash/hang signature to target). **Run before option 1's port.** |
| 4 | Full AGX/GPU emulation | L–XL (years) | Not recommended. Closed-source kext with firmware handshake, PVS command submission, no open AGX emulator found anywhere inspected (Inferno included). Both eShard and Inferno shipped usable UIs without a GPU. |

DTB spoofing (chip-id/compression properties) is a secondary, property-level
fix per eShard precedent — not a standalone path.

**Recommended sequence**: (3) un-scrub + `gpu=0` diagnostic boot → (1) port
Inferno ADP-v2/backlight + QuartzCore software-render patches → logo/progress
bar → SpringBoard first screen (activation/Setup-Assistant gating is a
separate workstream, §11 M5).

### 5.5 Backlight and idle-screen handling [S]

Both eShard and the DT inventory show backlight is a **guest-patch concern**,
not a milestone blocker: with no emulated backlight hardware, eShard patched
SpringBoard (and friends, §5.3) to keep the screen always on. If faithful
brightness control is ever wanted, Inferno's `s8000_create_backlight()`
(lm3539 over Apple I2C) is the reference implementation. Polish item for M6.

### 5.6 Unknowns and how to resolve them

1. **12.1 QuartzCore fallback** [U]: extract `/System/Library/Caches/dyld*` +
   `QuartzCore.framework` from the root disk; Ghidra-search SW-renderer
   selection, `gpu=0` gating, and Metal-context derefs (eShard methodology).
   Blocks option-1 sizing. Same code lineage as iOS 14 suggests the same SW
   fallback + hardcoded Metal-context refs — unverified for 16B92.
2. **`gpu=0` runtime behavior** [U]: boot with `gpu=0` (+ un-scrubbed DT),
   capture serial; look for `AGXk: Will not start driver`. The cheapest next
   experiment; fold into the M2 diagnostic gate (§11 M2).
3. **ADBE0 register protocol** [U]: RE AppleH8ADBE0 (`AppleMobileADBE0.cpp:3195`
   anchors) or diff Inferno `apple_displaypipe_v2.c` register map vs kext
   pokes; eShard P1 QEMU-trace technique.
4. **DT reg cell encoding re-derivation** [low risk]: addresses corroborated by
   the NOTES inventory + Inferno's 6-window mapping; the disp0 tail window
   (`0x206500000`, small size) should be re-checked against `#address-cells`/
   `#size-cells` when the device model is written.
5. **Inferno's rendering path on t8030/s8000** + `apple-gfx-pci.mm` relevance
   [U]: one reading session.
6. **"PowerVR GT7600" marketing-name confirmation** [U, cosmetic]: single-
   sourced (Wikipedia); iFixit teardown never names the GPU; DT is
   vendor-neutral (`gpu,s8000`).

## 6. Touchscreen and input requirements

Source: Feynman touch investigation (final report 2026-12-24; full text
preserved in `notes/NOTES-springboard-investigation.md`).

### 6.1 Hardware identity [C]

- Touch controller: Apple-custom, DT `/arm-io/spi2/multi-touch`,
  `compatible=multi-touch,n66,2`, `device_type=multi-touch`. No commodity
  vendor IC is named anywhere in DT/kexts — an Apple **"N1" generation**
  controller with a **"C1,N66" personality family**, `Z2Compliant`
  protocol, on-chip firmware the driver bootloads.
- Bus: parent `/arm-io/spi2` = `spi-1,samsung`, reg +0x0A088000 size
  0x4000 → phys `0x20A088000` (arm-io base `0x200000000`; reg values are
  u64-LE offsets, calibrated via uart0=+0x0A0C0000 which QEMU maps
  successfully). Sibling buses: spi1 → `audio-control,cs42l71`,
  spi3 → `biosensor,mesa`.
- Interrupts: touch IRQ `0x8e`, `interrupt-parent` phandle `0x18` = the
  **`gpio` node** (`gpio,s8000`, +0x0F100000), which itself interrupts
  the AIC (phandle `0x10`, +0x0E100000). Touch IRQs therefore route
  multi-touch → gpio → AIC → CPU. Today all three are scrubbed/unmodeled.
- 3D Touch: `ForceSupported=true` personality, `orb-force-cal`,
  `prox-calibration` (PxCl) + orb gap/accel calibration keys in DT.
- Rail hooks in DT: `function-power_ana→ELpd`, `function-power_ldo→Lump`,
  `function-reset→OIPGK`, `function-enable_cs→OIPG,` — the analogs of
  the properties Inferno nulls for t8030 (§6.4).
- Also present: top-level `buttons` node (6 GPIO/IRQ pairs via the same
  phandle 0x18), `dock,9pin`, `/product/haptics`, display chain
  (`mipi-dsim`→`lcd,pinot`, `disp0 adbe0,s8000`, `scaler0`, `sgx`).

### 6.2 The iOS 12.1 multitouch IOKit chain [C — from firmware]

Confirmed from kernelcache strings (prelinked kext Info.plists are
embedded):

1. **`AppleSamsungSPI.kext`** — personality `AppleSamsungSPIController`:
   `IONameMatch="spi-1,samsung"`, `IOProviderClass=AppleARMIODevice`;
   enumerates DT children into **`AppleARMSPIDevice`** services (same
   pattern as `AppleCS42L71Audio`, `AppleMesa`←`biosensor,mesa`).
2. **`AppleMultitouchSPI.kext` v2110.10** + plug-in
   **`AppleMultitouchSPIN66.kext`** — personality `AppleMultitouchSPI -
   C1,N66,2`: `IOClass=AppleMultitouchN1SPI`,
   `IOProviderClass=AppleARMSPIDevice`,
   `IONameMatch=["multi-touch,n66,2"]`, `ForceSupported=true`,
   `HIDServiceSupport=true`, `Z2Compliant=true`,
   `mt-merge-personality="C1F5C,2"`, chip regs `fw-execute-addr=
   0x10003400`, `cal-dl-addr=0x10009000`, `prox-cal-addr=0x10009600`,
   `fll-mval-addr=0x10003060` (mval 0x17d3), `clk32-clock-enable-addr=
   0x10003518`, `reset-deassert-delay=0xf`, `inter-packet-delay-us=0x7d`,
   pressure bounds 1/0x190. Driver wait paths visible in strings:
   `bootloadTimerFiredHandler()`, `doomTimerFiredHandler() - Reset Timer
   Expired`, `AppleMultitouchZ2SPI::resetDevice()`, `callPowerFunction
   … _powerFunction_ana/_powerFunction_mamba returned …` — **a stub must
   satisfy bootload/power-function completion or the driver times out and
   resets**. Driver code at prelink address `0xfffffff005de6ec0`, size
   `0x469c` (RE target; tools/ghidra available).
3. **`MultitouchHID.plugin`** (IOCFPlugInTypes UUID
   0516B563-B15B-11DA-96EB-0014519758EF) → **IOHIDFamily digitizer
   service** (`HIDServiceSupport=true`).
4. **backboardd** validates the digitizer and dispatches;
   **SpringBoard**/UIKit consume via the GSEvent/BackBoard event path
   (GSEvent details = public iOS-internals knowledge, not locally
   verified **[S]**).
5. Secondary watcher: **`AppleSPU.kext`** `AppleSPUControl`
   `IONameMatch=["multi-touch","opal"]`; `AppleSPUButtonDriver` consumes
   button HID usages (relevant to the `buttons` node later).
6. **Negative results (0 hits in the n66 kernelcache)**:
   `AppleGenericMultitouchDriver`, `agm-*`,
   `AppleMultitouchInterfaceFamily`, `AppleLSD*` — see §6.3.

### 6.3 `agm-trusted` does NOT apply to iOS 12.1 [C]

eShard's `agm-genuine`/`agm-trusted` bootargs are **decider
authenticity-check bypasses in the iOS 14/t8030
`AppleGenericMultitouchDriver`** (eShard P2, verified quote: they got
"some communication activity" and then implemented "the minimum amount of
communication so that the kernel would finish prob[e]"). The n66ap/iOS
12.1 kernelcache contains **zero** generic-multitouch/agm strings —
12.1 uses the board-specific `AppleMultitouchSPIN66`/`N1SPI` instead.
The 12.1 equivalents of the same idea:
**(a)** satisfy/neutralize the N1SPI bootload + `callPowerFunction` waits
in the QEMU stub (§6.5 Phase A), and/or **(b)** **DT surgery** — exactly
what Inferno does for t8030 (§6.4). The n66 DT node has no auth props to
delete, but its `function-power_*/reset/enable_cs` rail props are the
analog of Inferno's nulled `function-power_ana`.

### 6.4 Prior-art device models [C — Inferno sources fetched this session]

- **ChefKissInc/Inferno** `hw/arm/apple-silicon/mt-spi.c` (37,644 B):
  `TYPE_APPLE_MT_SPI` ("Apple Multitouch HID SPI") on an **AppleSPI
  bus** (`AppleSPIState`/`apple_spi_get_bus` — a real SPI-controller
  model this fork lacks), full touch state machine
  (`PATH_STAGE_NOT_TRACKING/START_IN_RANGE/HOVER_IN_RANGE/MAKE_TOUCH/
  TOUCHING/BREAK_TOUCH/LINGER_IN_RANGE/OUT_OF_RANGE`,
  `AppleMTSPITouchUpdate` + bottom-halves), LL/HBPP packet layer
  (`LL_PACKET_BUSY=0xF8E5179C`, "type Multitouch" packets), active-low
  IRQ, VMState save/restore. Also `lm-backlight.c` (backlight model —
  relevant to M2's backlight gap), `dart-stub.c` (DART/IOMMU stub —
  relevant to disp0's `dart-disp0` child), `sart.c`, `sep-sim.c`.
- **Wiring precedent** (`t8030.c:2353-2390`, called :2988 —
  `t8030_create_mt_spi`): machine `spi1` link →
  `qdev_new(TYPE_APPLE_MT_SPI)` with display_width/height props →
  `ssi_realize_and_unref` on the SPI bus → DT node
  `arm-io/spi1/multi-touch` → **DT surgery**:
  `apple_dt_set_prop_null("function-power_ana")`,
  `apple_dt_del_prop_named("auth-required")`, null `force-supported`,
  null `maintain-power` → connect `APPLE_MT_SPI_IRQ` gpio-out to the
  **`aop-gpio`** controller input at DT `interrupts[0]`.
- **Inferno's `s8000.c` does NOT wire mt-spi** (touch refs only in
  t8030.c) — consistent with "S8000: boots, doesn't restore, no UI."
  **No turnkey S8000 touch exists; the glue is ours to write.**
- **kOtusin/QEMU-t8030** (branch `master-rus-guide`, pushed 2025-07-29):
  same `hw/arm/apple-silicon/` file set including `mt-spi.c`, plus
  `xnu_kpf.c`/`xnu_pf.c` (kernel patcher) and `lm-backlight.c`; whether
  its machine wires mt-spi: likely **[U]**.
- **Protocol-generation mismatch (biggest unknown)**: both projects
  target the **t8030/iOS 14+ `AppleGenericMultitouchDriver`** protocol
  generation; n66ap/iOS 12.1 is `AppleMultitouchN1SPI`/Z2. Whether
  mt-spi.c's LL/HBPP packets transfer to N1SPI, or RE of
  `AppleMultitouchSPI`/`SPIN66` is required, is **the** question that
  determines M3's effort (§13).

### 6.5 Minimal virtual-touchscreen design (M3)

**Phase A — service presence ("touch exists")**:

1. `KEEP_COMP` += `"spi-1,samsung"`, `"multi-touch,n66,2"` (side effect:
   spi1/spi3 controllers also re-enable; their child compatibles stay
   `~` — verify the controller tolerates inert children **[H]**).
2. SPI controller model at `0x20A088000/0x4000` (port Inferno's
   `AppleSPI` + `mt-spi`, or a minimal stub in this fork's style),
   producing an `AppleARMSPIDevice` IOName `multi-touch,n66,2`.
3. Stub satisfies the N1SPI probe: minimal command responses (eShard
   method) covering `fw-execute-addr 0x10003400`, `cal-dl 0x10009000`,
   `prox-cal 0x10009600`, `fll 0x10003060`, `clk32 0x10003518`,
   `reset-deassert-delay 15`, `inter-packet-delay 125 µs`; answers
   `callPowerFunction` (ana/**mamba** rails) successfully; completes
   bootload before `bootloadTimerFiredHandler`/doom timers fire.
4. DT surgery (Inferno pattern): null `function-power_ana`/
   `function-power_ldo`/`function-reset`/`function-enable_cs` rail props
   on the multi-touch node; keep `interrupts`.
5. IRQ: try no-IRQ first (N1SPI may poll — **[H, unproven]**); fallback
   minimal gpio(+0x0F100000)/aic(+0x0E100000) stub raising line 0x8e
   (t8030 wires via aop-gpio — same topology as n66's phandle 0x18;
   §9.6 ranked interrupt options apply).
6. Verify: guest `ioreg` shows `AppleMultitouchN1SPI` + MultitouchHID
   service; backboardd accepts the digitizer.

**Phase B — events**: host input (GTK display events, or a TCP client via
the existing guest-socket/TcpTunnel infra — eShard's dual-VNC+iproxy+
proxy pattern) → device `PATH_STAGE` state machine → SPI report reads →
digitizer reports with force fields (n66 has 3D Touch: `ForceSupported`,
`orb-force-cal`). Once the service exists, the guest-side injection API
is `IOHIDEventCreateDigitizerFingerEvent` impersonating the device id
(eShard P2) — VNC/accessibility tooling then works like on real devices.

**Phase C — interaction with first-run**: touch alone does not get past
Setup Assistant/activation (that is M5, §11); graphics (M2) is the other
hard prerequisite for *seeing* any of this.

**Injection-transport ranking** (what carries host events into the
device model):

1. **Port Inferno's `mt-spi.c` + AppleSPI bus model** — proven, complete,
   migration-safe; needs n66 glue + protocol adaptation (N1/Z2 vs
   LL/HBPP) + a license decision (AGPL-3.0 vs MPL-2.0; reimplementation
   from protocol is the clean alternative — same call already flagged for
   `sep-sim`, docs/SEP-FEASIBILITY.md:81).
2. **Fresh minimal MMIO/SPI stub** in this fork's style
   (`xnu_file_mmio_dev.c` template) — license-clean; controller +
   child-service + protocol emulation built from RE of
   `AppleSamsungSPI` + `AppleMultitouchSPI`/`SPIN66` (addresses known).
   More work, same end state.
3. **`qemu_call`/guest-socket channel or shared-RAM page + guest agent**
   — viable only as the **host→QEMU event transport** (e.g. mouse over
   TCP); it cannot inject into iOS by itself — backboardd refuses
   non-digitizer events without an `AppleMultitouchDevice` service
   (eShard P2, verified quote), so a kernel-level service is unavoidable
   for the clean path. The accessibility-device-id override exists but
   "at the cost of not handling touch events normally" (eShard P2) —
   degraded fallback.
4. **Pure IOHID/userspace injection, no kernel work**: not viable on
   iOS 12.1 per the above.
5. **USB host-HID**: dead end (DT USB is device-mode; the fork
   instantiates no USB on this machine).

### 6.6 Does SpringBoard hang without touch? [C — log evidence]

No. `serial.log` shows backboardd/SpringBoard registration at
00:01:07–10 with no exit by log end and zero multitouch mentions.
SpringBoard launches and stays alive without touch — but it is
un-interactive, backboardd refuses injected events without a digitizer
service, and Setup Assistant needs taps. (Caveat: "no exit by log end"
is weaker than positive aliveness proof — M0's `launchctl`/`sample`
checks remain the authoritative test, §7.2.)

## 7. SpringBoard userspace dependencies

### 7.1 The startup chain on iOS 12.1 (16B92) [C census + S chain]

launchd (system domain) imports
`/System/Library/LaunchDaemons/com.apple.SpringBoard.plist` (label
`com.apple.SpringBoard`, KeepAlive / "constantly running",
HideUntilCheckIn) and execs
`/System/Library/CoreServices/SpringBoard.app/SpringBoard`. The serial
log confirms the job is imported (lint warnings + "constantly running"
notice at 00:01:10) **[C]**.

In-process framework chain (16B92 census): SpringBoard → UIKitCore →
GraphicsServices/GSEvent → CoreGraphics → BackBoardServices (XPC to
backboardd) → FrontBoard (framework hosted *inside* SpringBoard, not a
daemon) → first-run app selection (Setup Assistant via purplebuddy when
unactivated) **[S, Averroes census: FrontBoard.framework 15 hits /
FrontBoardServices 91; no frontboard/wsd/notificationcenterd daemons
exist in 16B92; recentsd + assertiond DO exist — premise corrections vs
earlier docs]**.

### 7.2 Current failure mode [H, high confidence]

SpringBoard produces zero spawn/crash/exit evidence in `serial.log`
despite KeepAlive. Most probable: spawned and **hung in early
graphics/BackBoard init** — backboardd cannot start an IOKit display pair
(no display/GPU/backlight services exist by construction), so
CGS/BackBoardServices initialization never returns **[H1, Averroes]**.
Alternatives not excluded: never spawned due to the launchd assertion
failures (§7.3 #11), or a silent respawn loop. HideUntilCheckIn means
absence from `launchctl list` does NOT prove non-running — in-guest
observation (M0) is required to distinguish. The failure is silent
because the video console receives no output and logd is SIGTRAP-ing.

### 7.3 Daemon-level gaps (census + log) [C unless noted]

| # | Gap | Category | Evidence | Impact on SB |
|---|-----|----------|----------|--------------|
| 1 | backboardd installed but non-functional (no display IOKit pair) | GPU/display | structural | hard — SB hangs waiting on BackBoardServices |
| 2 | No GPU/AGX stack; IOSurfaceRoot loads with nothing behind it | GPU | serial.log + DT | hard for rendering; software-render path needed (§5) |
| 3 | Backlight nodes scrubbed (`backlight,lm3539` ×2 + top-level `/backlight`) | display | xnu.c REM_NAMES + DTB | medium — display service incomplete |
| 4 | No touch controller / IOKit service | input | DTB (`multi-touch,n66,2` scrubbed) | soft for launch; hard for interaction (§6) |
| 5 | ASEProcessing.framework missing from image | SEP/userspace | serial.log bootstrap failures ×4 | hard for accountsd/installd → app install & containers |
| 6 | AppleMobileApNonce `e00002ca`; no AP nonce | SEP/activation | serial.log | gates real activation (out of scope for launch) |
| 7 | keybagd removed; MobileKeyBag SEP-dependent | SEP | prep scripts + ramdisk census | keybag-unlock semantics **[U]** |
| 8 | Activation chain broken (nonce + no verified outbound net + 1970 clock) | activation | serial.log + census | Setup Assistant shows instead of home screen **[S]** |
| 9 | No RTC (clock = 1970) | other | serial.log | breaks TLS/certs/time-based logic; SB launch probably survives **[H]** |
| 10 | mediaserverd SIGSEGV, UserEventAgent-System SIGSEGV, logd SIGTRAP | other | serial.log | audio/media dead; oslog debugging blinded; UEA = power/assertion IOKit? **[U]** |
| 11 | launchd internal asserts (+65484/0x1e; +186880/+186772/+66188/0x9) | other | serial.log | unknown; possibly the instruction patch; test against unpatched **[U]** |
| 12 | `/private/var` skeleton nearly empty (only tmp/run/mobile/Library/Caches) | image | prepare-ios12-vm.sh:171-174 | SB root prefs OK-ish; apps need /var/mobile + /var/containers |

Also rejected-by-hardware jobs: `com.apple.SepUpdateTimer`,
`com.apple.iomfb_bics_daemon` (err 138) **[C]**.

### 7.4 Activation & Setup Assistant behavior [S]

mobileactivationd, Setup.app and purplebuddy are all present in the
image. An unactivated iOS device boots SpringBoard and presents Setup
Assistant as the front app — activation is **not** a hard launch-blocker,
but it gates the usable UI (home screen, App Store, etc.). Real
activation is effectively impossible today: AP-nonce generation fails (no
SEP), outbound internet is untested/unavailable, and the clock reads
1970 **[C/H]**. eShard skipped setup by writing the "setup completed"
preferences state (purplebuddy) on iOS 14 — the exact plist/keys for
12.1 are **unconfirmed [U]** and must be derived from the 16B92
binaries/prefs schema.

### 7.5 Image-integrity findings (affect every milestone) [C]

- ASEProcessing.framework lost between the APFS source and the prepared
  HFS+ image (rsync/copy artifact; the APFS volume has 4 hits) — fix in
  the restore block of `prepare-ios12-vm.sh` (~:379-388).
- `/private/var` is nearly empty; expect SB/apps to fail on missing
  directories until the skeleton is extended (`/var/mobile`,
  `/var/containers/Bundle/Application`, etc.).
- No xattr/permission fidelity guarantee through the copy pipeline
  **[S]** — ldid re-signing covers Mach-O signing, not file xattrs.

### 7.6 What "SpringBoard launched" means here [S]

Minimum viable launch = SB process alive, backboardd/CGS initialized
enough to own a display surface, and a first-run app (Setup Assistant or
a stub) frontmost. "Usable SB" adds touch input, a working
activation-or-skip flow, app installation (installd/ASEProcessing fixed),
and stable daemons. The roadmap tiers (§11) follow this distinction.

## 8. External projects and prior art

Source: Noether prior-art survey (final report 2026-12-24; full text preserved
in `notes/NOTES-springboard-investigation.md`), plus the SEP/userspace/GPU/touch
agents' external findings. Every URL below was fetched and verified this
investigation (2026-12-24); the verification table is §8.4. "Verified" means
the actual page/file was fetched, not a search snippet.

### 8.1 Provenance / lineage map [C]

- **12\*86 sits on the Aleph line**: `alephsecurity/xnu-qemu-arm64` (n66ap /
  iOS 12.1, QEMU 4.2.0 base, MIT board code © Jonathan Afek 2019,
  guest-services © Lev Aronsky 2019, QEMU GPLv2), pinned `2694993f`, tools
  pinned `92fd8db2`. 12\*86 adds Linux socket-compat patches + bin//docs//aio.sh
  automation on top (MPL-2.0 original code).
- **The qemu-t8030 line is INDEPENDENT of Aleph**: `TrungNguyen1909/qemu-t8030`
  (t8030 / iPhone 11) is a standalone project; `ChefKissInc/Inferno` **is a
  fork of it** (verified via GitHub API; Inferno = renamed
  `ChefKissInc/QEMUAppleSilicon`, repo 628071211 redirect). Earlier hypothesis
  of direct Inferno↔Aleph descent is **disproven**. Consequence: the reusable
  value of the t8030/Inferno line for 12\*86 is **protocol-level** (mailbox
  APIs, IOKit chain findings, device-model designs, boot-arg sets), not code
  drops — and any Inferno code copied in is AGPL-3.0 vs this project's
  MPL-2.0 (§13 R9).
- **Canonical successor is unreachable**: `git.chefkiss.dev/AppleHax/Inferno`
  returns a Cloudflare challenge (HTTP 403); the GitHub mirror is archived.
  Wayback not attempted.

### 8.2 Project-by-project survey

**eShard — "iOS in QEMU" Parts 1–2 (iOS 14, t8030)** — the closest end-to-end
precedent and the basis of this roadmap's graphics/SEP/touch strategy. Part 1
covers the QEMU device models + IOMFB emulation + DTB chip-id spoofing;
Part 2 covers the SpringBoard unblock (SEP-consumer patches, service-disable,
idle-sleep/backlight patches, touch spoofing). **Only two parts exist** — the
blog index was checked and there is no Part 3. Technical extraction is folded
into §4 (SEP), §5 (graphics) and §6 (touch); see §15 for URLs.

**ChefKissInc/Inferno (archived; fork of qemu-t8030; license NOASSERTION/
AGPL components)** — iPhone 11/t8030 to SpringBoard with a simulated SEP; its
S8000 machine is WIP ("boots, doesn't restore, no UI"). Reusable components
(all verified in-repo): `hw/display/apple_displaypipe_v2.c` +
`s8000_display_create()` (§5.3), `lm-backlight.c`, `mt-spi.c` (§6.4),
`sep-sim.c` (A7IOP-V2 protocol-level SEP sim, §4.4), `kernel_patches.c`,
`apple_aic`, issues #26/#207/#87/#5/#9 + milestones. **No GPU emulation**
(tree grep: only virtio-gpu*). Its `s8000.c` SEP-fw load is a `// TODO`; its
t8030 SEP sim refuses data encryption.

**TrungNguyen1909/qemu-t8030 (archived Apr 14 2023; wiki is the only doc)** —
the original t8030 project. Wiki pages verified: Boot-modes (`auto-boot` nvram
semantics; restore boot-args `-restore rd=md0 nand-enable-reformat=1
-progress`; DEV-board identification; disk0s1 auto-root), Project-status
(40 done / 15 incomplete at archive: **Framebuffer, Multitouch, SEP, GPU
incomplete**; S8000 SecureROM emulation, AIC, DART, kernel patchfinder done),
USB-and-Restore (companion-VM-first USB-over-socket rule), Bringing-up-the-
emulator (toolchain: qemu-t8030-tools + pyasn1 + jtool2 + lzfse). Important
correction: "qemu-t8030 booted to SpringBoard" is a **secondhand** claim about
a later/Inferno-era state — the archived repo's own wiki shows SpringBoard's
dependencies (FB/MT/SEP/GPU) unfinished.

**TrungNguyen1909/qemu-t8030-tools (alive; 25★)** — the restore toolchain:
`create_apticket.py`, `ticket.shsh2`, `create_trustcache.py`,
`dump_trustcache.py`, ASN.1 decoders (DTRE/kernel/RDSK/trustcache),
`decompress_lzfse.py`/`decompress_lzss.py`, `idevicerestore.patch`,
`usbmuxd.patch`. The only surviving copy of the restore-toolchain (ChefKiss's
`QEMUAppleSiliconTools` is 404/deleted). Needed only if 12\*86 ever requires
ticket/trustcache/restore work. `PatchDYLD.sh` itself is **lost** (no surviving
copy found) — would need reimplementation (12\*86 already patches dyld-cache
differently, per eShard ASLR-off).

**kOtusin/QEMU-t8030 (1★; docs-only fork of Inferno, default branch
`master-rus-guide`)** — not prior art as an implementation; its value is a
complete Russian restore→SpringBoard runbook (README, host_setup,
emulator_file_setup, companion_vm_Setup, running_and_restoring, fs_patches —
all verified). Demonstrates: the **service-disable pattern for missing
hardware** (disable `com.apple.voicemail.vmd`, `com.apple.CommCenter`,
`com.apple.locationd` in the `/System/Library/xpc/launchd.plist` cache), the
`launchd_unsecure_cache=1` requirement after dyld-cache patching, the current
Inferno boot-arg set (`agm-genuine/authentic/trusted=1`, `mtxspin=-1`,
`tlto_us=-1`, `wdt=-1`, `serial=3`), and the real-fw SEP story (`sep-fw`/
`sep-rom` machine opts). The earliest public "initial-setup screen =
SpringBoard reached" pipeline. Its `QEMUAppleSiliconTools` raw links are now
404.

**samhenrigold/qemu-ios (+ LightTouchMac; 94★, active)** — legacy Apple devices
(iPod touch 1G/2G/4G, iPhone 2G/3G/4/5, iPad1) boot to the **home screen with
touch, display, buttons, audio, Wi-Fi, USB (usbmux/AFC), persistent storage,
fake cellular, and OpenGL ES through a host GL bridge** — the deepest public
"SpringBoard-on-emulated-Apple-hardware" precedent. Shared infra verified:
`hw/arm/gles-host*.c` (host GL executor), `guest-services.c`/`guest-gles.c`/
`guest-pasteboard.c`/`guest-package.c` (guest-service hypercalls),
`ipod-agent.c` (typed guest RPC), `hw/misc/ios_baseband*.c` (baseband model),
`docs/tcp-usb-protocol.md` (usbmuxd-fork wire contract). Guest helpers
`contrib/it-*` (it-agent, it-gles, it-boot, it-pasteboard, it-media,
it-keybag, it-seal) and `contrib/gles-public` (one OpenGLES.framework
replacement for every 2.x–5.x firmware). `docs/research/web-sgx.md` documents
the **IOMFB/IOSurface/DisplayPipe family lineage from actual firmware**
(IMGSGX535 kext, IOAcceleratorES, AppleCLCD, AppleDisplayPipe) — corroborates
the adbe0→IOMFB→displaypipe path 12\*86 must satisfy, though it is pre-Metal
SGX-era. Caveat: README self-discloses "Built with use from agentic coding
products". iPhone 5 (n42ap, A6) is the closest machine to the A7/A9 era here.

**devos50/qemu-ios (1296★; default branch `ipod_touch_2g`)** — the original
legacy-iOS QEMU emulator (iPod touch 1G/2G, dumb framebuffer; boots SpringBoard
with software rendering `LK_ENABLE_MBX2D=0`, secondhand via samhenrigold docs).
First public iOS-in-QEMU SpringBoard precedent.

**KpwnZ/d22-qemu (45★, stalled 2024-03)** — iPhone X (D22AP/D221AP, A11/T8015)
QEMU port, kernel-level only: `t8015-idevice.c`, `xnu.c`, `xnudt.c`,
`xnumem.c`, `apple-aic.c`; in-QEMU XNU loader + DT builder + trustcache-load +
nvram-from-file + RAM-framebuffer boot-display init. No SEP/multitouch/
userspace evidence. Reference only (boot-path tricks); same T8015 family whose
chip-ID quirk eShard/samhenrigold document.

**vphone-linux (577★) + vphone-windows (2543★)** — the most advanced public
"iOS in QEMU with working display", but on Apple's **virtual** `vresearch101`
platform (iOS 26/27), not real-device DT emulation. QEMU fork of
QEMUAppleSilicon with `-M vresearch101` + `apple-gxf` CPU; models the SEP
coprocessor, GIC, **USB touchscreen**, vsock, paravirtual GPU MMIO;
`reims-vgpu` implements Apple's ParavirtualizedGraphics host-side;
`metal2vulkan` translates Metal→Vulkan; boots to lock screen ~1 min. **For
12\*86**: proves SEP-model + USB-touch + host-rendered display run inside QEMU,
but the PV-GPU path postdates iOS 12 — the applicable path remains eShard/
Inferno QuartzCore software rendering. SEP-in-QEMU + touch-injection patterns
transfer.

**checkra1n/PongoOS — "KPF" (2806★; `checkra1n/checkra1n` = 404)** — real
directory `checkra1n/kpf/` (main.c, shellcode.S, not_strip.txt, kpf-test),
MIT-style. Real-hardware checkm8 tooling (A7–A11, iOS 12–13 era), **not QEMU**
— no code port. But: (a) conceptual ancestor of Inferno's kernel_patches.c;
(b) the **S8000-specific AES/keygen patch** ("AESs8000 patch, more sigh" →
"KPF: Gatekeeping 0x3e8"; `cmp 0x711f3c3f`-family → `mov w0,#0`+`ret`) and the
**AMFI `cs_flags` bypass shellcode** (set `CS_PLATFORM_BINARY`, clear
`CS_HARD|CS_KILL|CS_CHECK_EXPIRATION|CS_RESTRICT|CS_ENFORCEMENT|CS_REQUIRE_LV`)
are authoritative iOS-12-era A9 RE of exactly the code-signing/keybag walls
12\*86 hits — a checklist of what to neutralize, complementing alephsecurity's
CoreTrust bypass.

**hack-different/apple-knowledge (1453★, MIT, very active)** — machine-readable
Apple hardware DB. `_data/devices/iPhone8,2.yaml` (the 6s Plus) independently
corroborates **every** n66ap identity fact in the local DTB (`multi-touch,
n66,2` on `spi-1,samsung`, `adbe0,s8000`→disp0, `dart,s8000`, `display-pmu,
chestnut`, `backlight,lm3539`+`lm3534` child, `dual-backlight-controllers`,
`use-AAP`), plus `graphics-featureset-class: APPLE3` /
`graphics-featureset-fallbacks: APPLE3v1:APPLE2:APPLE1:GLES2,0` (what
SpringBoard/CoreAnimation consult for render paths), OSE recovery/diagnostics
property semantics (`no-sepfw-load-at-boot`, `amfi-allows-trust-cache-load`),
`_data/cores.yaml` (chip-id 0x8000=s8000=A9; board 0x06=N66AP),
`_data/boot_args.yaml` (confirms `mtxspin`/`tlto_us`/`wdt`/`-disable_aslr` are
real XNU args), `_data/coprocessor.yaml` (activation entitlements), and an
S8000-TssLive attestation cert. High-value MIT reference data for DT/identity
correctness.

**mwpcheung/AppleSEPFirmware (62★, no license)** — SEP RE corpus (A7/iPhone 5S
iOS 10.2 dump, seputil, USENIX Sec '16 Mandt paper, sik.md root-CA derivation
schemes). **Zero S8000 material**; only relevant if real SEP/keybag semantics
ever become necessary — the consumer-patch path (eShard) obviates it today.

**tiann/iDroid (20,126★, GPL-3.0)** — native (not QEMU) iOS userspace on
Android; same-ISA trick, not portable to x86 QEMU. Directly informative:
launchd loads jobs **only** from the `/System/Library/xpc/launchd.plist` cache
(independently confirmed by kOtusin's runbook), and `--device-model` identity
rewriting.

**Real-hardware N66AP ports (not emulation)** — Peterdobby/6sp-iOS-16,
drift0x/plusra1n (tethered iOS 16.1 for 6s Plus with working Wi-Fi/SEP/Touch):
confirm active n66ap RE, but real hardware.

### 8.3 Most reusable findings — ranked for the SpringBoard milestone

1. **kOtusin/Inferno restore→setup-screen runbook** — the service-disable
   pattern for missing hardware (voicemail/CommCenter/locationd),
   `launchd_unsecure_cache=1` after dyld-cache patching, and the confirmed
   boot-arg set. Closest public template for "keep SpringBoard alive on a
   guest with no baseband/location/GPU".
2. **qemu-t8030-tools** — the only surviving restore/ticket/trustcache
   toolchain (PatchDYLD.sh lost). Needed only for future restore work.
3. **samhenrigold/qemu-ios** — most complete public pattern for
   SpringBoard-visible, touch-accepting emulation **without a GPU model**:
   guest-service hypercalls, OpenGLES.framework replacement dylib, keybag/seal
   helpers, fake baseband; plus web-sgx.md's IOMFB/IOSurface/DisplayPipe RE
   methodology. Pre-Metal only, but the patterns map onto 12\*86's
   QuartzCore-software-render path.
4. **checkra1n KPF** — S8000 AES/keygen patch + AMFI cs_flags bypass: an
   iOS-12-era A9 checklist of which code-signing/keybag walls to neutralize.
5. **hack-different/apple-knowledge** — MIT reference data corroborating every
   DT/identity fact + graphics-featureset fallbacks + OSE semantics.
6. **TrungNguyen wiki Boot-modes/USB-and-Restore** — design vocabulary for any
   future restore/activation work (auto-boot nvram, DEV-board ID, companion-VM
   USB).
7. **vphone-linux/windows** — SEP-in-QEMU + USB-touch + host-rendered display
   proof points (PV-GPU half does not transfer).
8. **KpwnZ/d22-qemu** — in-QEMU XNU loader / trustcache / nvram / ramfb
   boot-display reference (kernel-level only).
9. **mwpcheung/AppleSEPFirmware + Mandt paper** — only if real SEP/keybag
   semantics become necessary.

### 8.4 Verification status and dead ends

**Verified this investigation (fetched, 2026-12-24)**: eshard.com P1+P2 (+
blog index — no Part 3); ChefKissInc/Inferno (API tree + raw s8000.c, boot.c,
apple_displaypipe_v2.c, mt-spi.c, sep-sim.c, lm-backlight.c, kernel_patches.c);
TrungNguyen1909/qemu-t8030 wiki (5 pages + archived banner) and -tools tree;
kOtusin/QEMU-t8030 `master-rus-guide` (6 md files); KpwnZ/d22-qemu (hw/arm
list + 40 commits); samhenrigold/qemu-ios (README + web-sgx.md); devos50/
qemu-ios (`ipod_touch_2g` README); YahiaAngelo/vphone-linux + atomsprout/
vphone-windows READMEs; checkra1n/PongoOS kpf sources; hack-different/apple-
knowledge (iPhone8,2.yaml, cores.yaml, boot_args.yaml, coprocessor.yaml);
mwpcheung/AppleSEPFirmware; tiann/iDroid; alephsecurity/xnu-qemu-arm64;
ifixit.com teardown 48171; Wikipedia Apple A9 (GT7600 grep).

**Dead ends / debunked / unverifiable**:

- `checkra1n/checkra1n` = **404** (main CLI repo gone/renamed); use
  `checkra1n/PongoOS`. `ChefKissInc/QEMUAppleSiliconTools` = **404/deleted**
  (its raw create_apticket.py/ticket.shsh2/PatchDYLD.sh links in kOtusin are
  dead). `ChefKissInc/QEMUAppleSilicon` → redirects to `ChefKissInc/Inferno`.
- `git.chefkiss.dev/AppleHax/Inferno` = Cloudflare 403, inaccessible.
- eShard **Part 3+ does not exist** (blog index verified).
- kOtusin/QEMU-t8030 is **docs-only** (no code); earlier "raw 404" was a
  branch-name issue (`master-rus-guide`).
- "qemu-t8030 booted to SpringBoard" is **secondhand** (HN/NixOS), about a
  later/Inferno-era state; the archived repo's wiki shows FB/MT/SEP/GPU
  unfinished.
- **PowerVR GT7600**: single verified source (Wikipedia); iFixit teardown
  never names the GPU; DT is vendor-neutral (`gpu,s8000`). Well-established
  but singly-sourced — cosmetic.
- **Touch IC vendor part number: unverified** (iFixit chip list has no touch
  controller; it is inside the display assembly). Solid facts are only the DT
  compatibles (`multi-touch,n66,2` on `spi-1,samsung`).
- **Baseband identity conflict (unresolved, low impact)**: DT `baseband,n41` /
  `baseband-chipset: mav13` vs iFixit-torn-down unit = Qualcomm MDM9635M
  (likely Intel/Qualcomm variant split).
- **"toos"**: not found in any search — unidentifiable from available evidence.
- **No public AGX/GT7600 RE exists** — the only public Apple-GPU-stack RE is
  the SGX535/IMG-kext era (samhenrigold web-sgx.md); iOS 12's AGX family is
  closed, and no one has publicly stubbed it in QEMU (consistent with Inferno/
  eShard reaching SpringBoard via software rendering + IOMFB emulation, "no
  GPU model").
- **Not accessed within budget**: chefkiss.dev wayback snapshot; Lakr233/
  vphone-cli internals; steelbrain/reims-vgpu + metal2vulkan repos; devos50
  blog posts; iFixit guide 42735/42736 (wrong IDs — correct teardown is 48171).

## 9. Hardware and software architecture requirements

Source: Kierkegaard board audit (final report 2026-12-24; full text
preserved in `notes/NOTES-springboard-investigation.md`). File:line references
are to `xnu-qemu-arm64-master/` unless noted.

### 9.1 Board architecture [C]

- Fork identity: QEMU **4.2.0** base (`VERSION`); machine type
  `iPhone6splus-n66-s8000` (`hw/arm/n66_iphone6splus.c:835`); upstream
  alephsecurity/xnu-qemu-arm64 pinned at `2694993f…`.
- CPU: `max_cpus=1` (`:837`); launcher passes `-cpu max -m 6G`.
  **EL2/EL3 forced off** (`:397,:399`); the kernel's single SMC is NOPed
  (kernel patch #3, §9.5). Apple SoC sysregs (HID11/3/5/4/8/7,
  LSU_ERR_STS, PMC0/1, PMCR1, PMSR, L2ACTLR_EL1) are plain R/W storage
  with no behavior (`:83-130,189-203`).
- **Interrupts: none.** Single CPU, no interrupt controller; device IRQs
  are unwired (`:406-408`). The only live interrupt wire:
  `GTIMER_PHYS → ARM_CPU_FIQ` (`:586`). The UART has a dummy, deliberately
  unconnected IRQ (`:219-225`); serial input is a polling thread.
- Memory map (`n66_ns_memory_setup :281-373`, base `0x40000000`):
  kernelcache at phys base; **kernel runs at preferred VA
  `0xFFFFFFF000000000` with no slide** (`xnu.c:414-442`) — this is what
  makes all hardcoded 16B92 patch VAs valid. Then optional ramdisk, DTB,
  boot-args struct, `AllocatedData` (hook code + `ramfb[0x2D4C00]` +
  `hook_globals[0x400]` at fixed PA `0x49BF4C00`), then general RAM.
  Reset: `x0=kbootargs_pa`, `pc=kpc_pa` (`:416-427`).
- Complete device inventory: CPU, memory/loads, driver-hook trampoline,
  qc-file-0/1/2 slots, hook-funcs (≤30), UART, timer-FIQ, ramfb.
  **Nothing else** — no AIC, watchdog, RTC, GPU, SEP, USB, DART.
  Unmodeled MMIO falls to QEMU's default unassigned handling.

### 9.2 The `qemu_call` RPC channel — the machine's only guest↔host mechanism [C]

- System register `S3_3_C15_C15_0` (`:134-139,:164-169`), `ARM_CP_IO`;
  the guest writes the **guest-PA of a packed
  `qemu_call_t{call_number;args;retval;error}`**; QEMU reads it via
  `cpu_memory_rw_debug`, dispatches (`guest-services.c:106-240`), writes
  the response back.
- Ops: `QC_CLOSE/FCNTL/SOCKET/ACCEPT/BIND/CONNECT/LISTEN/RECV/SEND/
  WRITE_FILE/READ_FILE/SIZE_FILE` (0x2000 chunks; `abort()` on error).
  qc-file-0/1 are host files opened `O_RDWR` (root + data disk):
  **all disk I/O = guest kext → register RPC → host file syscalls**.
- `value==0` is special: kernel-task-port notification — QEMU installs
  the Aleph driver trampoline (MMU up by then) and replays the
  patched-over instruction (`guest-services.c:114-151`).
- 12*86's local patches add Darwin↔Linux compat: sockaddr translation
  (`guest-socket.c:32-89`), errno remap, O_NONBLOCK bits; limits 256 fds
  / 4 KiB per transfer / 8 file fds.
- **Robustness caveats**: blocking host syscalls inside vCPU context
  (`guest-socket.c:128,245` — "TODO: timeout"); `abort()` kills the whole
  emulator on short file I/O (`guest-file.c:56-92`). SpringBoard's heavy
  IPC/disk churn raises the odds of hitting these; the intermittent
  pre-shell freezes are plausibly related (driver
  `waitForMatchingService`/`IOSleep` ordering hacks).

### 9.3 DTB pipeline [C]

- `DeviceTree.n66ap.im4p.out` is Apple's native IM4P `dtre` format, not
  FDT: nodes `{u32 nProperties; u32 nChildren; props…; children…}`,
  props `{char name[32]; u32 length; value}` (`xnu_dtb.h:32-45`, parser
  `xnu_dtb.c:46-111`) — byte-identical to XNU's `DeviceTreeNode`
  (`pexpert/pexpert/device_tree.h:70-86`); `DTInit()` is a bare pointer
  cast (`pexpert/gen/device_tree.c:161-165`).
- `macho_load_dtb` (`xnu.c:127-268`): extracts UART MMIO PA from
  `arm-io ranges[1] + uart0.reg[0]` — the console is an **Exynos 4210
  UART model placed at the Apple UART's DTB address** (`:212-229`);
  **removes root `secure-root-prefix`** — "responsible for the waited for
  event in PE that never happens" (SEP/secure-root wait, `:167-173`);
  sets 24 MHz timebase, random seed, display rotation/scale,
  `security-domain=0`/`chip-epoch=0`/`debug-enabled=0xffffffff` "needed
  by the image4 parser module" (`:232-237`).
- **Scrubber** (`macho_dtb_node_process`, `xnu.c:33-39,67-125`):
  compatibles not prefix-matching `KEEP_COMP` (exactly 4 entries:
  `uart-1,samsung`, `N66AP\0iPhone8,2\0AppleARM`, `wdt,s8000\0wdt,s5l8960x`,
  `arm-io,s8000`) are overwritten with `~` bytes; `name`/`device_type`
  matching `REM_NAMES`/`REM_DEV_TYPES` (only `"backlight"`) are removed.
  Matching is raw `memcmp` including embedded NULs, `$`-terminated
  entries. Node *names* survive.
- **Name-matching insight (resolves the "disp0 mystery")**: XNU's ARM
  platform layer (closed `AppleARMPE` kext) publishes DT nodes as
  IORegistry services **named by node name**; the name survives scrubbing
  even when the compatible is `~`. The Aleph driver's
  `IOService_nameMatching("disp0")` (`aleph_bdev_drv/src/main.c:74`)
  demonstrably succeeds — its framebuffer device attaches to a
  **name-matched but driver-less** `disp0` node (`dart-disp0`/
  `mapper-disp0` children also exist). **Any new virtual device should
  follow this pattern: keep the node name; guest name-based matching can
  find it without a compatible match.**

### 9.4 ramfb reality check [C]

- `xnu-ramfb` is a **QEMU machine property, not a kernel bootarg** —
  QEMU's comma-splitting makes `kern-cmd-args` and `xnu-ramfb` two
  separate machine properties; the guest echo confirms boot-args without
  `xnu-ramfb` (`serial.log:65`).
- Path: `n66_set_xnu_ramfb` (`:735-747`) → `ramfb_pa` in AllocatedData;
  `TYPE_XNU_RAMFB_DEVICE` sysbus device with props `as` (AddressSpace
  ptr!), `fb_pa`, `fb_size=0x2D4C00`, `display_cfg{600×800, linesize
  1800}` (`xnu_fb_cfg.c:181-193`); `GraphicHwOps.gfx_update` **pulls**
  guest RAM on display refresh (`xnu_ramfb.c:27-52,86-127`). No MMIO, no
  IRQ, no DTB node — the kernel reaches it purely via `boot_args.Video`.
- Known inconsistency: `V_DEPTH 16` vs `PIXMAN_LE_r8g8b8`/linesize
  600×3 (`xnu_fb_cfg.h:8-12`).
- **Conclusion for M2**: ramfb is a kernel text-console surface; it
  cannot back a SpringBoard UI. But its pull-based host display refresh
  and the §9.3 name-matching insight are the two reusable patterns.

### 9.5 Guest patch pipeline — three mechanisms, no fourth [C]

**(a) Runtime kernel patches** — `n66_patch_kernel`
(`n66_iphone6splus.c:231-279`), in-memory after load via `vtop_static`.
All addresses `#define …_16B92` (`:51-61,81`); **zero byte-validation** —
a different build would silently corrupt memory:

| # | VA | Replacement | Purpose |
|---|----|-------------|---------|
| 1 | `0xfffffff0070a5098` | 5-inst FP-enable + branch | CPACR_EL1=0x300000 at first insts |
| 2 | `0xfffffff0070996d8` | `b +0xe4` | avoid `dc zva` |
| 3 | `0xfffffff0070a7d3c` | `nop` | SMC (EL3 off, KPP disabled) |
| 4 | `0xfffffff00748ef30` | `mov w7,#0` | parse_machfile: zero slide → **userland ASLR off** |
| 5 | `0xfffffff0070f4d90` | `msr S3_3_C15_C15_0,xzr` | task_create_internal → QEMU hook trigger |
| 6–10 | `0x74a27bc`→nop; `0x70d7cb8`, `0x70d82d8`, `0x70d7b04`, `0x70d810c`→`cmp x9,x9` | | task_for_pid forced to succeed |

**(b) On-disk launchd patch** — `bin/patch_ios12_launchd.py`: at
`LAUNCHD_VA=0x10002FB18` expects `f4 07 9f 1a` (`cset w20, ne`),
replaces with `34 00 80 52` (`mov w20, #1`) — forces Aleph's
identified-hardware/restore check always-true. Build-specificity handled
by **instruction-content verification** (refuses unless bytes match);
VA→file offset via `LC_SEGMENT_64`; backup → `ldid -e` → re-sign →
restore-on-failure. `verify-ios12-guest.py` re-checks the patch by
importing the patcher's constants.

**(c) Userland assembly** — `bin/prepare-ios12-vm.sh`: firmware
extraction, driver build (symbols from the real kernelcache via llvm-nm,
headers from darwin-xnu @ xnu-4903.221.2), APFS mount via apfs-fuse,
copy into **HFS+** hfs.main/hfs.sec (the Aleph driver expects HFS+, not
APFS), fstab/launchd jobs, **keybagd removal** (`:404-405`),
**SEPProcessing + SpringBoard rsync fallback** (`:379-395`), dyld-cache/
launchd asserts, ECDSA host key.
**Audit-confirmed gap**: the rsync fallback covers *SEPProcessing* and
*SpringBoard* — **`ASEProcessing.framework` is a different framework and
is NOT covered** (M1 must add it explicitly).

### 9.6 Extensibility patterns (engineering foundation for M2–M4) [C]

- **New MMIO device**: `qdev_create(NULL, TYPE_…)` + props + realize +
  `memory_region_add_subregion` at a chosen PA in `n66_machine_init`;
  address fixed or **DTB-derived** (UART precedent). Also available:
  `FileMmioDev` (host-fd-backed MMIO, `xnu_file_mmio_dev.c:24-70`),
  cp-register traps (`ARM_CP_IO`; `xnu_cpacr.c:24-60` pattern). Caveat:
  the machine registers no MMIO regions except the UART; PA must be
  consistent between DTB `reg` and the QEMU subregion, and the
  compatible must survive §9.3.
- **DTB modification**: (1) un-scrub — add exact leading compatible bytes
  to `KEEP_COMP` (`"adbe0,s8000$"`, `"gpu,s8000$"`, `"aic,1$"`,
  `"multi-touch,n66,2$"`, NULs included, `$`-terminated); (2) edit
  properties — `add_dtb_prop`/`remove_dtb_prop`/
  `get_dtb_child_node_by_name` (`xnu_dtb.c:164-203,288-316`); (3) add
  whole nodes — **no `add_dtb_node` helper exists**; construct a
  `DTBNode`, append to the parent's `child_nodes`, bump
  `child_node_count` (serialization recurses generically, so it works);
  (4) order matters — scrubbing runs *last* (`xnu.c:253`), so added nodes
  must also enter `KEEP_COMP` in the same pass.
- **New RPC service**: add a `QC_*` number (`general.h:37-53`), a handler
  in the `qemu_call` switch, a guest wrapper (MSR encoding `0xD51BF000`);
  share headers via `include/hw/arm/guest-services/`. No IRQ/MMIO/DTB
  change needed. Costs: synchronous vCPU stall, 4 KiB caps. New file
  slots: extend `file_fds[8]` + machine property + `QC_*` op.
- **Kernel-side hooks**: trampoline engine (`xnu_trampoline_hook.c:311-500`,
  `xnu_pagetable.c:93-230`): 3-inst `adrp/add/br` patch at absolute VA →
  RAM trampoline saves x0–x30 + d0–d31 → `blr` callback → restore →
  replay. hook-funcs ≤30 sites (`filepath@va@scratch_reg`); templates in
  `function-hooks/`. Page-table walking is **40-bit IPS only**
  (`xnu_pagetable.c:108-111`).
- **Interrupt delivery without an AIC — ranked**:
  1. **Polling / RPC (proven, zero infra)** — UART keyboard polls; ramfb
     is pull-based; a `QC_TOUCH_POLL`-style call or a hook feeding the
     IORegistry/HIDEventQueue directly needs no interrupts. **Best fit
     for a SEP mailbox (request-response by nature) and for touch-input
     latency tolerances.**
  2. **Trampoline hook injection** — bypass hardware entirely (the Aleph
     driver is the template); per-build VA required.
  3. **FIQ sharing** — wire a device GPIO to the timer's FIQ; works but
     collides with timer semantics; needs kernel-side demux in the
     closed-source PE timer code → fragile.
  4. **Build a real AIC model** — new `hw/intc` device + keep `"aic,1"`
     in `KEEP_COMP` + DT `interrupts`/`interrupt-parent` props +
     `qemu_irq` wiring. Prerequisite for *faithful* touch/GPU/SEP-IRQ
     behavior; there is no platform-bus/AIC plumbing to hang it from
     today, and no DT node carries an `interrupt-parent` after parsing.
- **Bootargs**: QEMU side is pass-through (`kern-cmd-args` →
  `boot_args.CommandLine`, `xnu.c:364-367`); a kernel-consumable arg
  needs a kernel-side parse site (open ones: `OSKext.cpp:703`,
  `machine_routines.c:798`, `arm_init.c:409`; most are closed).
  Machine-level toggles are separate comma-split properties — mind
  quoting when adding ones containing spaces.

### 9.7 Architectural requirements per milestone

- **M2 (display)**: §5.4 is the decision of record — first the cheap
  diagnostic (un-scrub `adbe0,s8000`/`gpu,s8000` + `gpu=0` boot, capture
  which kext dies), then port Inferno's `apple_displaypipe_v2` +
  `s8000_display_create()`/backlight as the host-visible device (reusing the
  ramfb pull-refresh plumbing for the GTK surface) combined with the eShard-
  style guest software-render patches. A name-matched virtual display service
  (§9.3 `disp0`/AppleARMPE insight) remains a lighter-weight fallback; full
  AGX emulation is rejected (§5.4 option 4).
- **M3 (touch)**: §6.5 is the design of record — an SPI-controller +
  multitouch device model at spi2's DT address (port Inferno's
  `mt-spi.c`/`AppleSPI`, or a fresh stub), un-scrubbed
  `spi-1,samsung`/`multi-touch,n66,2` compatibles, rail-prop surgery, and
  IRQ via a minimal gpio/aic stub or none at all (§9.6 options 1–3); a
  faithful full AIC + SPI-bus emulation would be disproportionate for
  Tier 2.
- **M4 (SEP consumers)** is userspace patching via mechanisms (b)/(c) of
  §9.5 — no QEMU changes needed unless a Goal-B simulator is implemented
  (then: an RPC device or MMIO mailbox + interrupt option 1).
- **M1 (image integrity)** is pure mechanism (c) + verification scripts.

### 9.8 Latent traps for new work [C]

- Trampoline save/restore slot collision: regs (22,23) share slot `0x30`
  with (6,7) (`xnu_trampoline_hook.c:355,415` vs `:347,407`) — x6/x7 are
  not preserved across hooks (caller-saved, benign today; a correctness
  trap for new hooks).
- Kernel-patch VAs are unvalidated (`n66_iphone6splus.c:51-61`) — any
  kernel rebuild must re-derive them.
- `abort()` on short file I/O (`guest-file.c:56-92`) and blocking host
  syscalls in vCPU context (`guest-socket.c:128,245`) — SB's I/O churn
  raises emulator-death/stall odds.
- 40-bit-IPS-only page-table walker (`xnu_pagetable.c:108-111`).
- `mc->no_sdcard` commented out "must keep at least one device"
  (`n66_iphone6splus.c:838-840`, QEMU 4.2-era constraint).

## 10. Dependencies between implementation milestones

Milestones M0–M7 are defined in §11. Dependency graph (A → B means A must
be complete — or its findings known — before B can finish):

```
                ┌─────────────────────────────────────────────┐
                │        M0 Observe & Diagnose (gate)         │
                └───────┬──────────────┬──────────────┬───────┘
                        │              │              │
              ┌─────────▼──────┐ ┌─────▼──────┐ ┌─────▼─────────┐
              │ M1 Image       │ │ M2 Display │ │ M4 SEP-       │
              │ Integrity      │ │ Path       │ │ Consumer      │
              │ (independent)  │ │ (soft: M0) │ │ Patches       │
              └───┬────────┬───┘ └─────┬──────┘ └─────┬─────────┘
                  │        │           │              │
                  │        │    ┌──────▼──────┐       │
                  │        │    │ M3 Touch /  │       │
                  │        │    │ Input       │       │
                  │        │    └──────┬──────┘       │
                  │        │           │              │
                  └────────┼───────────┼──────────────┘
                           │           │
                  ┌────────▼───────────▼─────┐
                  │ M5 Activation / Setup    │
                  │ Skip (M2+M4+M1)          │
                  └────────────┬─────────────┘
                               │
                  ┌────────────▼─────────────┐
                  │ M6 Usability Hardening   │
                  └────────────┬─────────────┘
                               │
                  ┌────────────▼─────────────┐
                  │ M7 Full Experience       │
                  │ (optional, out of scope) │
                  └──────────────────────────┘
```

**Critical path: M0 → M2 → M3 → M5 → M6.** M1 and M4 run in parallel with
M2 (M4's site identification needs M0's diagnosis; M1 is independent of
everything). Soft dependencies: M3's *development* can proceed beside M2
but its *verification* (taps moving UI) needs a visible M2 target; M5
needs M2 (a visible UI to skip setup on), M4 (identity/pairing clean) and
M1 (clock for cert checks).

Coupling rationale:

- **M0 gates everything** [S]: §7.2's failure mode is H1 (high confidence)
  but unproven. Building M2–M4 before knowing where SpringBoard actually
  hangs risks fixing the wrong subsystem first. M0 is cheap (one boot +
  SSH + `sample`/`launchctl`/crash-log inspection) and de-risks the entire
  plan; it also produces the consumer-blocker list M4 needs.
- **M1 is a verification prerequisite, not a feature** [C]: ASEProcessing
  loss breaks accountsd/installd (app install), the empty `/private/var`
  breaks SB prefs and app containers, and the 1970 clock breaks
  TLS/cert logic. None of these change QEMU code, so M1 can happen at any
  time and makes every later milestone's testing meaningful.
- **M2 is the longest pole and the largest technical risk** (§13 R1):
  everything user-visible flows through it, and its design depends on the
  §5 option analysis — now resolved (§5.4): diagnostic un-scrub + `gpu=0`
  boot first, then port Inferno's ADP-v2 display device + eShard-style
  QuartzCore software render; full AGX emulation rejected.
- **M3 is independently implementable but only verifiable after M2.**
  §6.5's design of record suggests a small SPI-multitouch device model
  with stub-side probe completion, not full controller emulation (note:
  eShard's `agm-trusted` bootarg does **not** apply to 12.1 — §6.3).
- **M4 is orthogonal to graphics** [S]: it unblocks trust/keybag/
  activation correctness. Its exact patch set depends on M0's observed
  blockers plus §4.5's minimal set.
- **M5 is the last gate between "SB alive" and "SB usable without a
  computer."** It depends on M2+M4+M1 and on deriving the 12.1
  purplebuddy/setup-completed schema (§7.4, [U] today).
- **M6/M7 are open-ended** [H]: they inherit all prior risk and add app-
  installation, daemon-stability and hardware-completeness work.

## 11. Recommended implementation sequence

Eight milestones in three tiers. **Tier 1 (minimum launch)** = M0–M2:
SpringBoard process alive and owning a visible surface. **Tier 2 (usable
SpringBoard)** = + M3–M5: interactive UI with first-run resolved.
**Tier 3 (complete experience)** = + M6–M7: real apps and hardware
completeness (explicitly future work). The sequence deliberately starts
with observation, not construction.

### M0 — Observe & diagnose SpringBoard's failure mode

- **Objective**: establish exactly where/why SpringBoard stalls (H1 hung
  in BackBoard/CGS init vs never spawned vs respawn loop) and enumerate
  the first hard blockers; update §3 with proven facts and finalize M2–M5
  scope.
- **Current state**: serial.log shows the job imported ("constantly
  running", HideUntilCheckIn) but zero spawn/crash/exit evidence; no
  in-guest diagnosis has been run yet (§7.2).
- **Required changes**: none to the repo — a diagnostic runbook (§12)
  executed against a live boot.
- **Files/components**: `bin/run-ios12.sh --log`, `./aio.sh ssh`; guest:
  `launchctl list`, `sample`/`spindump`, `/Library/Logs/CrashReporter`,
  `/var/mobile/Library/Logs/CrashReporter`, `ioreg -l`, serial kextlog
  (logd is SIGTRAP so oslog is blinded).
- **Dependencies**: none.
- **Approach**: boot with serial logging; SSH in; dump SpringBoard state
  (pid? stacks? crash reports?); dump `ioreg` for display/backboard/AGX/
  multitouch services; cross-check TODO.md item 2 (boot freezes) across
  several boots.
- **Difficulty**: Low. **Risks**: intermittent boot freezes may need
  several attempts; limited on-guest tooling (no spindump on a stripped
  image? — verify in M0 itself).
- **Verification**: a documented stack/state for SpringBoard (or proof it
  never spawns) plus a written list of blocking services.
- **Done when**: §3 reflects a proven failure mode and M2–M5 scope is
  fixed against observed evidence.

### M1 — Guest image integrity

- **Objective**: remove known image-level defects that break daemons and
  poison later verification: ASEProcessing.framework copy loss, the
  near-empty `/private/var` skeleton, and the 1970 clock.
- **Current state**: ASEProcessing present in the APFS source (4 string
  hits) but absent at runtime (§4.2); `/private/var` has only
  tmp/run/mobile/Library/Caches (prepare-ios12-vm.sh:171-174); **no RTC
  node exists in the DTB** (2026-12-24 inventory) so time cannot come
  from hardware.
- **Required changes**: extend the prepare/restore pipeline to copy
  ASEProcessing.framework and audit for other framework losses; extend the
  `/var` skeleton (`/var/mobile`, `/var/containers/Bundle/Application`,
  `/var/root`, `/var/db` as needed); add time sync (a `date -s` launchd
  job or SSH one-shot; an emulated `apple,rtc` QEMU device is optional and
  can wait for M6+).
- **Files/components**: `bin/prepare-ios12-vm.sh` (restore block ~:379-388,
  var skeleton ~:171-174), `bin/verify-ios12-guest.py` (new assertions),
  optionally a small launchd job plist.
- **Dependencies**: none (parallel with M0).
- **Approach**: reuse the existing restore/copy + ldid re-sign logic; add
  verification assertions; re-check serial.log for the four ASEProcessing
  bootstrap failures disappearing.
- **Difficulty**: Low–Medium. **Risks**: more copy losses may be hidden
  behind the first (rsync xattr/compressed-file artifacts already noted in
  STATUS.md; HFS+ cannot store `com.apple.decmpfs`).
- **Verification**: `verify-ios12-guest.py` passes new assertions; no
  ASEProcessing errors in serial.log; accountsd/datamigrator/installd
  bootstrap cleanly; guest clock roughly correct after sync.
- **Done when**: image-level daemon failures are gone and later
  milestones can be tested against a clean image.

### M2 — Minimum display path (Tier 1 core)

- **Objective**: backboardd obtains an IOKit display service, CGS
  initializes, and framebuffer content becomes visible on the host —
  SpringBoard draws its first UI (Setup Assistant or a stub).
- **Current state**: `xnu-ramfb` serves only XNU's kernel text console
  (§2); `adbe0,s8000` (disp0), `gpu,s8000` (sgx) and both backlight paths
  are scrubbed/removed; no display IOKit service exists; SB is believed to
  hang here (§7.2 H1).
- **Required changes**: per §5.4's recommended sequence — (a) diagnostic:
  un-scrub `adbe0,s8000`/`gpu,s8000` in KEEP_COMP and boot with `gpu=0`
  (confirmed present in the 16B92 kernelcache) to learn which kext dies first;
  (b) port Inferno's `apple_displaypipe_v2` + `s8000_display_create()` +
  `lm-backlight` as the host-visible display device; (c) apply eShard-style
  QuartzCore software-render patches (drop the hardcoded Metal context;
  vImage AMX→generic) via the dyld-cache pipeline.
- **Files/components**: `hw/arm/xnu.c` (KEEP_COMP/macho_dtb_node_process),
  `hw/arm/n66_iphone6splus.c` (machine wiring, ramfb), a possible new
  `hw/display/*` or `hw/arm/*` device; guest: QuartzCore/BackBoardServices
  patches via `bin/patch-ios12-vm.sh` + `ldid`.
- **Dependencies**: M0 (what backboardd/CGS actually demand), M1 (clean
  image for verification).
- **Approach**: §5.4's sequence (diagnostic un-scrub + `gpu=0` first, then
  ADP-v2 port + software render); prefer the smallest surface that satisfies
  the CGS display-pair contract observed in M0; eShard precedent = software
  rendering + IOMFB plane writes (P1/P2, verified).
- **Difficulty**: **High** — the largest unknown in the project (§13 R1),
  though §5's `gpu=0` lever and the Inferno ADP-v2 port shrink it.
  **Risks**: 12.1 QuartzCore software-fallback behavior unverified (§5.6-1);
  ADBE0 plane/DMA register protocol requires RE (§5.6-3); AGX absence may
  break IOSurface-backed paths beyond QuartzCore; per-build code offsets
  (16B92-only patches).
- **Verification**: GTK display shows guest-drawn content; `ioreg` shows
  the display service; backboardd stable; M0 re-run shows SpringBoard
  advancing past graphics init.
- **Done when**: Tier 1 achieved — "SpringBoard launched" per §7.6
  (process alive, visible surface, first-run app frontmost).

### M3 — Minimum touch / input (Tier 2)

- **Objective**: injected taps/drags reach iOS and move the UI.
- **Current state**: `multi-touch,n66,2` (spi2) scrubbed; its IRQs route
  through phandle 0x18, not the AIC (§6/NOTES); no multitouch IOKit
  service; `/buttons` node also scrubbed.
- **Required changes**: a virtual SPI-multitouch device per §6.5
  (design of record): SPI controller model at spi2's DT address,
  un-scrubbed compatibles, stub that completes the N1SPI bootload +
  power-function waits, DT rail-prop surgery, and a host-event transport.
  Note: eShard's `agm-trusted` bootarg does **not** apply to 12.1 (§6.3 —
  zero hits in the n66 kernelcache); the 12.1 equivalents are stub-side
  probe completion + Inferno-style DT surgery.
- **Files/components**: `hw/arm/` (new device or `guest-socket.c`
  extension), kernel/userspace trust patches via
  `bin/patch-ios12-vm.sh`, possibly a new bootarg.
- **Dependencies**: M0 (exact driver chain); M2 soft (verification needs
  a visible target).
- **Approach**: §6.5's design of record — model an SPI controller at
  spi2's DT address (0x20A088000), attach a virtual `multi-touch,n66,2`
  device behind it (port Inferno's `mt-spi.c` PATH_STAGE state machine or a
  fresh stub), complete the bootload/power-function waits so the N1SPI
  driver doesn't reset, and transport host events via the guest-services
  channel (§9.6 option 1 — polling/RPC, no AIC needed).
- **Difficulty**: Medium–High. **Risks**: SPI-domain IRQ router without
  an AIC model; the multitouch "decider" firmware-auth handshake;
  IOHID→GSEvent event mapping details.
- **Verification**: host input (mouse via the aio/QEMU channel) produces
  taps that move the Setup Assistant / SB UI.
- **Done when**: interaction works at Setup-Assistant level.

### M4 — SEP-consumer patching (Tier 2)

- **Objective**: eliminate SEP-dependent stalls and false failures that
  block SpringBoard or the first-run flow: lockdownd pairing, MobileKeyBag,
  SpringBoard/SpringBoardFoundation auth, SEPProcessing residuals.
- **Current state**: keybagd job removed by prep; ASEProcessing missing
  (fixed by M1); AP nonce fails (`e00002ca`); kexts start-and-degrade
  (§4.2 — no hard SEP boot block observed); eShard patch list is the map
  (§4.4 Goal C).
- **Required changes**: per-site patches re-derived for 16B92 (lockdownd
  keypair sourcing per eShard P1; MobileKeyBag bypass if boot waits; SB
  auth skip if it gates UI), all re-signed with `ldid`. Exact set from M0
  + §4.5.
- **Files/components**: `bin/patch-ios12-vm.sh` (16B92 patch sites), guest
  binaries (lockdownd, securityd chain, SpringBoard frameworks), possibly
  `bin/prepare-ios12-vm.sh` job tweaks.
- **Dependencies**: M0 (consumer-blocker list), M1 (ASEProcessing);
  independent of M2/M3 — parallelizable.
- **Approach**: mechanism (c) userspace patching of §9.5 (dyld-cache/
  binary patch + ldid re-sign, fixed addresses via ASLR-off); work the
  eShard patch list site-by-site against 16B92 offsets; keep the Inferno
  `sep-sim` mailbox responder (§4.4 Goal B) as fallback only if a kernel-
  side SEP wait blocks boot.
- **Difficulty**: Medium (unknown site count; per-build RE). **Risks**:
  iOS 12.1 data-protection/class-key semantics [U]; securityd restart
  loops; Inferno-sim fallback carries the AGPL/license question (§4.4).
- **Verification**: securityd/lockdownd/MobileKeyBag messages clean in
  logs; trust flow works or is cleanly bypassed; no keybag hangs in M0
  re-run.
- **Done when**: SB launch and first-run flow no longer depend on real
  SEP behavior.

### M5 — Activation / Setup-Assistant skip (Tier 2 close-out)

- **Objective**: the first-run experience does not hard-block: Setup
  Assistant is skippable/completable (or SB settles into a stable usable
  UI) without real activation.
- **Current state**: mobileactivationd + Setup.app + purplebuddy present;
  AP nonce fails; clock fixed by M1; outbound internet untested
  (§7.4). eShard skipped setup via a written preferences state on iOS 14;
  the 12.1 schema is [U].
- **Required changes**: derive the 12.1 purplebuddy "setup completed"
  prefs schema; patch mobileactivationd/auth gates if they still block;
  optionally add reverse-tethered networking (eShard P2 USB CDC-NCM
  precedent) for a more realistic flow.
- **Files/components**: guest prefs/plists, `bin/patch-ios12-vm.sh`,
  possibly a network helper in `bin/`.
- **Dependencies**: M2 (visible UI), M4 (identity clean), M1 (clock).
- **Approach**: derive the 12.1 purplebuddy prefs schema empirically
  (complete setup on a reference device or diff plists), write the
  "setup completed" state into the guest image, patch any residual
  mobileactivationd/auth gates via §9.5 mechanism (c); networking stays
  optional/deferred to keep the TLS surface small.
- **Difficulty**: Medium. **Risks**: 12.1 schema unknown; activation
  server checks if networking is added later.
- **Verification**: SB stays up with no activation prompt loop; first-run
  UI reachable and (with M3) operable.
- **Done when**: Tier 2 achieved — usable SpringBoard per §7.6.

### M6 — Usability hardening (Tier 3)

- **Objective**: install and launch real apps; stabilize daemons; finish
  the `/var` skeleton; acceptable interaction performance.
- **Current state**: mediaserverd/UserEventAgent-System SIGSEGV, logd
  SIGTRAP; installd broken until M1+M4; `/var/containers` absent;
  recentsd/assertiond present but untested under SB; no audio hardware
  models (cs42l71/cs35l19 scrubbed).
- **Required changes**: AppSync-style installd patch for unsigned ipas
  (eShard P2 precedent); daemon crash triage; container skeleton; audio
  left dead or minimally stubbed.
- **Files/components**: `bin/prepare-ios12-vm.sh` (container skeleton,
  installd/AppSync patch), `bin/patch-ios12-vm.sh` (daemon crash fixes),
  guest frameworks (SpringBoard idle-sleep/backlight patches per §5.5),
  optional audio stub in `hw/arm/`.
- **Dependencies**: M2–M5.
- **Approach**: triage each crashing daemon from M0 evidence; add the
  container/app skeleton; apply eShard's idle-sleep + screen-always-on
  SpringBoard patches (§5.5); leave audio dead or minimally stubbed.
- **Difficulty**: Medium–High, open-ended. **Risks**: app minimum-iOS-
  version checks; container provisioning depth; mediaserverd may need
  audio stubs to stop crash-looping.
- **Verification**: install + launch a bundled app; interact; no crash
  loops in `launchctl list`.
- **Done when**: demoable flow boot → SpringBoard → app → interaction.

### M7 — Full experience (Tier 3, optional — outside this roadmap's success criteria)

- **Objective**: near-real hardware completeness — a SpringBoard that
  behaves like a real device.
- **Current state**: none of the Tier 3 subsystems are modeled.
- **Required changes**: near-real SEP (Goal B simulator per §4.4, or real
  fw images), GPU acceleration (full AGX — §5.4 option 4, rejected for
  now), baseband/wireless/audio/camera modeling, iServices.
- **Files/components**: substantial new QEMU device models + guest fw.
- **Dependencies**: M0–M6.
- **Approach**: out of scope for this roadmap; revisit after Tier 2 is
  stable. Inferno's sep-sim + vphone's SEP-in-QEMU patterns are the
  starting references (§8.2).
- **Difficulty**: Very high. **Risks**: real SEP semantics;
  whole-hardware completeness; closed AGX firmware.
- **Verification**: not defined here (out of scope).
- **Done when**: not defined here (out of scope).

Explicitly future work; listed so the tiers stay honest about what
"complete" would require.

## 12. Testing and verification procedures

Existing infrastructure to reuse:

- **Serial capture**: `./aio.sh run --log` (or Settings menu 13) →
  `logs/serial.log`; kernel/kext logs enabled via `kextlog=0xfff`.
- **Guest shell**: `./aio.sh ssh` (root shell on the running VM) for
  in-guest inspection (`ioreg`, launchctl, crash logs under
  `/Library/Logs/CrashReporter`, `spindump`-style diagnostics where
  available).
- **Disk verification**: `bin/verify-ios12-guest.py` (layout, launchd
  jobs, keybagd absence, SpringBoard/SEPProcessing presence).
- **Boot-freeze triage** (docs/TODO.md item 2): compare last serial output
  of frozen vs successful boots with QEMU still running (`info cpus`).

### 12.1 M0 diagnostic runbook (execute against a live boot)

1. `./aio.sh run --log` (or Settings menu 13); wait for the root shell;
   confirm `logs/serial.log` is being written.
2. From a second terminal: `./aio.sh ssh`.
3. SpringBoard state:
   - `launchctl list | grep -iE 'springboard|backboard'` (note:
     HideUntilCheckIn means absence ≠ proof of non-running).
   - `ps aux | grep -i springboard` / `pidof SpringBoard`.
   - If alive: `sample <pid> 10` (or `spindump <pid> 10`) → save stacks.
   - `ls -la /Library/Logs/CrashReporter
     /var/mobile/Library/Logs/CrashReporter`; pull any SpringBoard /
     backboardd reports.
4. IOKit surface: `ioreg -l -w0 | grep -iE 'display|backboard|AGX|IOSurface|multitouch|backlight'`
   → save the **full** ioreg dump for the §5/§6 analyses.
5. Daemon health: full `launchctl list`; note err-138 jobs and anything
   respawn-looping; check logd status (SIGTRAP ⇒ oslog blinded; rely on
   serial `kextlog=0xfff`).
6. Repeat across 2–3 boots to also triage TODO#2 (save the last serial
   line of a frozen boot while QEMU is still running; `info cpus` via the
   QEMU monitor).
7. Output: failure-mode verdict (H1 hung / H2 never spawned / respawn
   loop), a written blocker list, and the ioreg + stacks archived under
   `logs/` or NOTES.

### 12.2 Per-tier acceptance criteria

- **Tier 1 — minimum launch (M0–M2)**: serial.log + ioreg show
  SpringBoard alive and a display service registered; the host display
  shows guest-drawn pixels; backboardd stable ≥5 minutes.
- **Tier 2 — usable SpringBoard (M3–M5)**: host input moves the UI; no
  activation prompt loop; first-run UI operable end-to-end;
  securityd/lockdownd logs clean.
- **Tier 3 — complete experience (M6+)**: a bundled app installs and
  launches; interaction survives reboots; no crash loops in
  `launchctl list`.

The per-milestone **Verification** fields in §11 are the detailed gates;
the tiers above are the summary acceptance tests.

## 13. Technical risks and unknowns

### 13.1 Established unknowns (from docs + serial.log + DTB inventory)

- SpringBoard's actual failure mode today (silent — no crash visible in
  serial log; M0 in-guest inspection resolves this).
- Whether iOS 12.1 data-protection/keybag behavior hard-blocks
  SpringBoard without SEP (Inferno's own sim refuses data encryption on
  t8030 — iOS 12.1 always-on data protection may interact badly) **[U]**.
- Whether the launchd assertion failures relate to the instruction patch
  and can destabilize SpringBoard's daemon dependencies **[U]**.
- Boot-freeze root cause (unknown; TODO item 2) **[U]**.
- The exact iOS 12.1 purplebuddy "setup completed" prefs schema (eShard
  documented the iOS 14 mechanism; 12.1 keys unconfirmed) **[U]**.

### 13.2 Risk register (consolidated)

| # | Risk | Likelihood | Impact | Mitigation |
|---|------|-----------|--------|------------|
| R1 | IOKit display contract unknown — CGS/backboardd may require a specific service class that neither ramfb nor a simple frame buffer satisfies | High (shrunk by §5) | Blocks Tier 1 | M0 ioreg/stack evidence first; §5.4 diagnostic un-scrub + `gpu=0` boot; port Inferno ADP-v2; eShard precedent (raw ARGB writes to IOMFB plane addresses modify the display on real hardware) |
| R2 | Metal-first stack (DT `metal-standard=0x100`) — an unpatched software/OpenGL fallback may not exist on 12.1; QuartzCore still hardcodes a Metal context (null → segfault, eShard) | Med | Forces a QuartzCore-level patch (eShard did exactly this on real hardware: works, slow, artifacts) | `gpu=0` bootarg **confirmed present in the 16B92 kernelcache** (§5.1); verify runtime behavior (§5.6-2); eShard's dyld-cache-ASLR-off kernel patch makes fixed-address patching tractable |
| R3 | launchd instruction-patch instability (asserts +65484/0x1e; +186880/+186772/+66188/0x9) | Med | Daemon-dependency chaos under SpringBoard | M0: compare against unpatched launchd; isolate whether asserts precede or cause SB failure |
| R4 | More image copy losses hidden behind ASEProcessing (rsync xattr/compressed-file artifacts) | High | Recurring daemon failures, wasted milestones | M1 audit pass + `verify-ios12-guest.py` assertions |
| R5 | Pre-shell boot freezes (TODO#2) | Med | Slows every test cycle | M0 multi-boot triage; save last serial line of frozen boots with QEMU alive |
| R6 | 1970 clock breaks TLS/cert/time-based logic | High until fixed | M5 complexity, app failures | M1 date sync; defer networking to keep TLS surface small |
| R7 | iOS 12.1 data-protection/class-key semantics without SEP | Med **[U]** | M4 scope creep (keybag unlock waits) | M0/M4 observation; Goal B sim as fallback (§4.4) |
| R8 | Per-build patch offsets — everything pinned to 16B92 | Certain | Maintenance burden; no cross-version reuse | ldid pipeline exists; document every offset in patch scripts |
| R9 | Inferno code is AGPL-3.0 — copying into this MPL-2.0 project is a license decision | Certain *if* Goal B | Legal/scope | Re-implement from observed behavior; keep Goal C (patching) primary |
| R10 | Upstream drift: alephsecurity fork pinned at `2694993f`, tools at `92fd8db2` | Low | Reproducibility | Already pinned in docs/BUILD.md; record hashes per TODO#4 |

### 13.3 Resolved unknowns (were open during earlier docs)

- Touch controller identity: **`multi-touch,n66,2`** on `/arm-io/spi2`
  (DTB inventory 2026-12-24); Touch ID sensor `biosensor,mesa` on spi3.
- Display controller identity: **`adbe0,s8000`** (`/arm-io/disp0`,
  `display-subsystem`); GPU **`gpu,s8000`** (`/arm-io/sgx`, Metal-capable).
- No RTC exists in the DTB at all — the clock problem is structural, not
  a scrubbing artifact.
- FrontBoard is a framework inside SpringBoard on 16B92 (no standalone
  frontboard/wsd/notificationcenterd daemons); recentsd + assertiond
  exist (§7.1).
- A `gpu=0`-style bootarg **does** exist on 12.1 (kernelcache strings
  `AGXk: Will%s start driver because you specified gpu=%d`,
  `gpu=[0|1]: Start/Not start the GPU driver`; eShard: removed in iOS 14) —
  §5.1. Its *runtime* behavior is still untested (§5.6-2).

## 14. Estimated difficulty and complexity

| Milestone | Difficulty | Primary risk driver | Expected effort shape |
|-----------|-----------|---------------------|----------------------|
| M0 Observe & diagnose | **Low** | Boot freezes (TODO#2) may need retries; thin on-guest tooling | Hours, not days |
| M1 Image integrity | **Low–Med** | Hidden copy losses behind ASEProcessing (xattr/compressed-file artifacts) | Days |
| M2 Display path | **High** | Unknown IOKit display contract (shrunk by §5 `gpu=0` lever + ADP-v2 port); 12.1 QuartzCore fallback unverified; per-build offsets | Weeks — longest pole |
| M3 Touch / input | **Med–High** | SPI-domain IRQ router (phandle 0x18) without AIC; decider auth handshake | Days–weeks after §6 design lands |
| M4 SEP-consumer patches | **Med** | Unknown number of patch sites; keybag/data-protection semantics [U] | Days–weeks, parallelizable |
| M5 Activation / setup skip | **Med** | 12.1 purplebuddy schema unknown [U] | Days |
| M6 Usability hardening | **Med–High** | Open-ended (apps, containers, daemons) | Weeks, iterative |
| M7 Full experience | **Very high** | Real SEP semantics; whole-hardware completeness | Out of scope — future work |

Complexity notes: M2's difficulty is dominated by *unknowns*, not code
volume — M0 plus the §5 option analysis are what collapse it. M4 is the
best parallelization candidate (independent of graphics work). M5–M6 are
mostly reverse-engineering + pipeline work with precedent from eShard, so
their risk is schedule risk rather than feasibility risk.

## 15. External references and source links

Verified local sources (inspected directly):

- `docs/SEP-FEASIBILITY.md` — SEP study incl. Inferno source analysis
  (2026-12-21); its URLs are re-verified in §8.4.
- `docs/ARCHITECTURE.md`, `docs/BUILD.md`, `docs/STATUS.md`,
  `docs/TODO.md`, `docs/TROUBLESHOOTING.md`, `CHANGELOG.md`.
- `xnu-qemu-arm64-master/hw/arm/{n66_iphone6splus.c,xnu.c,xnu_dtb.c,guest-socket.c}`
- `bin/{run-ios12.sh,prepare-ios12-vm.sh,patch-ios12-vm.sh,verify-ios12-guest.py}`
- `firmware/{kernelcache.release.n66.out,DeviceTree.n66ap.im4p.out}`
- `logs/serial.log` (2026-12-23 boot)

External (verification status consolidated in §8.4; all fetched 2026-12-24):

- eShard, "iOS in QEMU: Emulating an iPhone, Part 1":
  https://www.eshard.com/blog/emulating-ios-14-with-qemu
- eShard, "Emulating an iPhone in QEMU — Part II":
  https://www.eshard.com/blog/emulating-ios-14-with-qemu-part2
- ChefKissInc/Inferno (archived): https://github.com/ChefKissInc/Inferno
- alephsecurity/xnu-qemu-arm64 (this project's QEMU base, pinned
  `2694993f9281a8678d519704c3cd29d4c9d39415`):
  https://github.com/alephsecurity/xnu-qemu-arm64
- kOtusin/QEMU-t8030: https://github.com/kOtusin/QEMU-t8030
- hack-different/apple-knowledge:
  https://github.com/hack-different/apple-knowledge
- TrungNguyen1909/qemu-t8030 (archived; wiki = only doc):
  https://github.com/TrungNguyen1909/qemu-t8030
- TrungNguyen1909/qemu-t8030-tools (restore toolchain):
  https://github.com/TrungNguyen1909/qemu-t8030-tools
- kOtusin/QEMU-t8030 (`master-rus-guide` restore→SpringBoard runbook):
  https://github.com/kOtusin/QEMU-t8030
- samhenrigold/qemu-ios (legacy iOS home screen w/ touch+GL; web-sgx.md):
  https://github.com/samhenrigold/qemu-ios
- devos50/qemu-ios (original legacy-iOS QEMU emulator):
  https://github.com/devos50/qemu-ios
- KpwnZ/d22-qemu (A11/T8015 in-QEMU XNU loader, stalled):
  https://github.com/KpwnZ/d22-qemu
- YahiaAngelo/vphone-linux + atomsprout/vphone-windows (vresearch101 PV-GPU):
  https://github.com/YahiaAngelo/vphone-linux ,
  https://github.com/atomsprout/vphone-windows
- checkra1n/PongoOS (KPF: S8000 AES/keygen patch + AMFI cs_flags bypass):
  https://github.com/checkra1n/PongoOS
- mwpcheung/AppleSEPFirmware (SEP RE corpus, no S8000 fw):
  https://github.com/mwpcheung/AppleSEPFirmware
- tiann/iDroid (native iOS userspace; launchd-cache pattern):
  https://github.com/tiann/iDroid
- iFixit iPhone 6s Plus teardown 48171 (board chips):
  https://www.ifixit.com/Teardown/iPhone+6s+Plus+Teardown/48171
