# Temporary notes: SpringBoard investigation (12*86)

> Working notes for the SpringBoard roadmap research task. Created 2026-12-23.
> Scratch file — findings get folded into docs/SPRINGBOARD_ROADMAP.md. Delete when done.

## Task

Produce docs/SPRINGBOARD_ROADMAP.md: evidence-backed roadmap for getting iOS 12.1
(16B92, n66ap/iPhone 6s Plus/S8000) SpringBoard running in the Aleph QEMU fork.
RESEARCH ONLY — no QEMU/firmware/kernel/guest-image changes, no VM boots.

## Subagent roster (spawned 2026-12-23 ~16:20)

| Agent | ID | Area |
| --- | --- | --- |
| Wegener | 01a2a4c1-3e94-7683-a7fe-36e68bd78636 | SEP: firmware evidence, eShard patch list, Inferno reuse |
| Popper | 01a2a4c1-3ebe-73f2-b11d-4fad70b729e6 | GPU/graphics/display stack + software rendering options |
| Feynman | 01a2a4c1-3ed9-74c0-bb31-a990eb6aa8e0 | Touchscreen/input hardware + QEMU injection paths |
| Averroes | 01a2a4c1-3ef5-7fb2-ac6f-cc4f8bfb8119 | SpringBoard/launchd/userspace startup chain + activation |
| Kierkegaard | 01a2a4c1-3f0d-7c21-9b5a-fdd04ff62f6c | QEMU board audit + boot flow + extensibility patterns |
| Carver | 01a2a4c1-3f2c-7322-9f07-8e63ea381ba1 | External prior art survey (eShard, Inferno, others) |

## Confirmed local facts (main-session audit, 2026-12-23)

### Project state
- HEAD c3a6726 (v0.4.2 committed+pushed by user). Worktree clean except untracked
  scratch: .claude/, NOTES-framebuffer-to-serial.md, NOTES-ssh-kex-investigation.md,
  this file.
- Guest boots to root Bash over serial (serial=3). SSH works end-to-end (verified
  in logs/serial.log: "Password auth succeeded for 'root'").
- QEMU fork: alephsecurity/xnu-qemu-arm64 @ 2694993f9281a8678d519704c3cd29d4c9d39415
  (docs/BUILD.md:70), + local guest-socket patches (patches/0001-linux-guest-socket-compat.patch).
  Tools: alephsecurity/xnu-qemu-arm64-tools @ 92fd8db2. XNU source ref: apple/darwin-xnu
  xnu-4903.221.2; running kernel is XNU 4903.222.5 (per NOTES-framebuffer-to-serial.md
  build-path evidence).

### Board/QEMU (spot-verified in xnu-qemu-arm64-master/hw/arm/)
- xnu.c KEEP_COMP allowlist (verified xnu.c:33-36): only `uart-1,samsung`,
  `N66AP\0iPhone8,2\0AppleARM`, `wdt,s8000\0wdt,s5l8960x`, `arm-io,s8000` survive DTB
  processing; everything else gets compatible=`~`. REM_NAMES/REM_DEV_TYPES also
  actively REMOVE `backlight` nodes.
- n66_iphone6splus.c: has_el3=false (:397), has_el2=false (:399), smc instruction
  NOP-ed (:244). No SEP, no GPU, no touch, no AIC model.
- ramfb: machine property `xnu-ramfb` (n66_iphone6splus.c:735-752, 823-827); when on,
  `xnu_define_ramfb_device()` + `xnu_get_video_bootargs()` (:357-360) give XNU a RAM
  framebuffer its video console (vcputc) draws text into. This is a QEMU-side text
  console, NOT an IOKit display device — guest userspace has no rendering surface.
- Boot args (bin/run-ios12.sh:90): `debug=0x8 kextlog=0xfff cpus=1 rd=disk0
  serial=3,xnu-ramfb=on`; -cpu max, -m 6G, -display gtk; two Aleph block disks
  (hfs.main root, hfs.sec data).
- Console architecture (NOTES-framebuffer-to-serial.md, verified vs kernel binary):
  cons_ops_index 0=serial 1=video; serial=3 forces serial console; video console
  still initialized (gc_graphics_boot) but receives no console output.

### Firmware artifacts (firmware/)
- kernelcache.release.n66.out: Mach-O arm64 PIE, 29 MB (the boot kernel).
- DeviceTree.n66ap.im4p.out: 125 KB, GLS binary (Apple iBoot DT format; QEMU parses
  via hw/arm/xnu_dtb.c; dtc cannot read it).
- 048-32651-104.dmg.out: 103 MB HFS+ ramdisk.
- 048-31952-103.raw: 5 GB APFS system disk raw (048-31952-103.dmg = 2.9 GB compressed).
- NOTE: guest FS contents not directly inspectable without root (no APFS/HFS+ FUSE
  tools in this sandbox; mounting needs sudo). Rely on scripts + serial.log + web.

### Guest pipeline (bin/)
- prepare-ios12-vm.sh: copies iOS system into HFS+, creates data disk, installs
  launchd jobs (Bash console job), REMOVES com.apple.mobile.keybagd.plist (SEP-
  dependent), tolerates SEPProcessing job failure (:318-323), patches launchd
  (instruction patch re-signed with project ldid).
- Kernelcache patches: CoreTrust checks, ASLR, task-port checks — build-16B92-
  specific addresses (docs/SSH_INVESTIGATION/CHANGELOG context; exact code in
  prepare/patch scripts — Kierkegaard auditing).
- verify-ios12-guest.py: asserts disk layout, launchd jobs, keybagd absence, and
  REPORTS PRESENCE of SpringBoard + SEPProcessing binaries (docs/BUILD.md:181).

### logs/serial.log (latest boot, 2026-12-23) — key evidence
- Kernel boots clean: iBoot stub, FIPS POST all PASSED, AppleS8000IO A0, TCC phys
  0x202240000. apfs mountroot fails (err 79) → falls back to HFS+ "PeaceB16B92" on
  disk0 (Aleph block device).
- SEP-related: `AppleSEPKeyStore::start: _sep_enabled = 1`; AppleMobileApNonce
  `_saveNonceInNVRAM: Unable to save nonce` + `_generateNonce: e00002ca (I/O error)`;
  AppleCredentialManager inits OK. NO "SEP ROM timeout" strings in this log.
- launchd loads the full iOS 12.1 daemon set incl. **com.apple.SpringBoard** (lint
  warnings + "constantly running" notice at 00:01:10) — but the log shows NO
  SpringBoard launch, crash, or output. Also backboardd, assertiond, mediaserverd,
  UserEventAgent-System, passd, mobileactivation-related jobs registered.
- Failures visible: com.apple.logd SIGTRAP; mediaserverd SIGSEGV; UserEventAgent-
  System SIGSEGV; `ASEProcessing.framework/ASEProcessing: No such file or directory`
  (accounts p76, datamigrator p78, installd p30, CleanupPreparePathService p85) —
  ASEProcessing = Apple Secure Enclave processing framework, MISSING from the image.
- launchd rejects 2 jobs with error 138 "Service cannot be loaded on this hardware":
  com.apple.iomfb_bics_daemon.plist, com.apple.SepUpdateTimer.plist.
- Recurring launchd internal assertion failures: `launchd + 65484 ... 0x1e`
  (Listeners, MyUnixSocket) and `launchd + 186880/186772/66188 ... 0x9` — possibly
  related to the launchd instruction patch; investigate.
- SSH working: Dropbear child connections, "Password auth succeeded for 'root'".

### docs/SEP-FEASIBILITY.md (read fully; 164 lines; dated 2026-12-21)
- Three goals: A real-SEP emulation (closed as project goal; Inferno does it for
  t8030 only, n66ap SEP fw load is a // TODO), B fake SEP mailbox responder
  (demonstrated feasible — Inferno sep-sim.c ~1200 LOC AGPL, S8000 V2 mailbox),
  C consumer patching eShard-style (RECOMMENDED for SpringBoard).
- iOS 12.1 SEP kexts: AppleSEPManager-378.220.2, AppleSEPKeyStore-639.220.5,
  AppleSEPCredentialManager-226.220.4, AppleMesaSEPDriver-496.220.8 (Touch ID).
- eShard patch list (iOS 14/t8030): lockdownd keybag shellcode, MobileKeyBag,
  SpringBoardFoundation + SpringBoard auth paths, mobileactivationd; plus
  framebuffer DTB spoofing, software rendering (QuartzCore/Metal), stubbed SPI
  multitouch device, kernel signature patches, setup-assistant skip via prefs plist.
- Inferno: iPhone 11 = "boots to SpringBoard" (tier-1 full SEP); S8000 = "WIP;
  boots, doesn't restore, no UI" (tier-2 sim only); iOS 13–27 only; biometrics/
  passcode/iServices/NFC do not work even on iPhone 11.
- Open questions flagged there: does AppleSEPManager attach today (compat scrub
  says no); do boot freezes correlate with SEP retries; does iOS 12.1 SpringBoard
  hard-require activation; is AppleMobileApNonce gating anything.

## Roadmap skeleton (goal-mandated 15 sections)

1. Executive summary
2. Current emulator capabilities
3. Current SpringBoard blockers
4. SEP requirements and approaches
5. GPU and graphics requirements
6. Touchscreen and input requirements
7. SpringBoard userspace dependencies
8. External projects and prior art
9. Hardware and software architecture requirements
10. Dependencies between implementation milestones
11. Recommended implementation sequence
12. Testing and verification procedures
13. Technical risks and unknowns
14. Estimated difficulty/complexity per milestone
15. External references and source links

Distinguish: minimum-to-launch vs usable-SpringBoard vs complete-experience.

## Findings log (append as agents report)

### Wegener (SEP) — COMPLETED

**DTB SEP topology (parsed firmware/DeviceTree.n66ap.im4p.out, 128,612 B):**
- `/arm-io/aic` @0x5897: `compatible=aic,1`, reg 0xe100000/0x100000, `interrupt-controller=master`, `aic-version=2`, phandle 0x10.
- `/arm-io/sep` @0xb799: `compatible=iop,s8000`, `device_type=sep`, `role=SEP`, reg 0xda00000/0x10000 (→ 0x20DA00000 w/ arm-io base 0x200000000), interrupt-parent 0x10, interrupts {99,98,101,100}, clock-ids 0x12b, clock-gates/power-gates 0x7d, iop-version 1.
- `/arm-io/sep/iop-sep-nub` @0xb9c8: `compatible=iop-nub,sep`, function-wait_for_power_gate, function-sep_sleep_prep.
- `effective-production-status-sep` @1636, `effective-security-mode-sep` @11600 (values not independently decoded).

**QEMU hides SEP+AIC:** KEEP_COMP (xnu.c:33-35) keeps only uart-1,samsung / N66AP… / wdt,s8000… / arm-io,s8000. Neutralized: `aic,1`, `iop,s8000`, `iop-nub,sep`, `iop-nub,rtbuddy-v2`. Board: has_el2/3=false (:396-399), no interrupt controller (IRQs direct to CPU, :406-408), UART dummy IRQ (:219-225). No Apple AIC in hw/.

**iOS 12.1 SEP kexts (kernelcache strings):** AppleSEPManager-378.220.2, AppleSEPKeyStore-639.220.5, AppleSEPCredentialManager-226.220.4, Mesa-496.220.8 (AppleMesaSEPDriver/TouchID), com.apple.driver.AppleMobileApNonce. Error strings: "SEP ROM timeout - no response", "SEP ROM boot panic", "UNKNOWN SEPOS", "Failed to initialize SEP", "no SEP endpoint", "Create keybag failed". Endpoints EP_CONTROL/BOOTSTRAP/ART_SAVE/XART/L4INFO + debug/HILO/pairing/testing. Deps: IONVMeFamily has NVMeSEPNotifier personality (IOProviderClass AppleSEPManager); AppleBiometricServices → AppleMesaSEPDriver.

**Update ramdisk (048-32651-104.dmg.out, HFS+ "PeaceB16B92.arm64UpdateRamDisk"):** seputil (AppleSEPUtil; refs /arm-io/sep, sep-firmware.img4, "No SEP present", "Timeout trying to connect to the SEP"), MobileKeyBag.framework (KBLoad*/KBGetSEStuff() failed/failed to derive SE passcode/aks_*), libFDR.dylib + FDRSealingMap.plist + fdrtrustobject, PurpleReverseProxy. NO SEP kexts, NO keybagd.plist in ramdisk.

**Project already disables keybagd:** prepare-ios12-vm.sh:404-405, patch-ios12-vm.sh:346-347 remove com.apple.mobile.keybagd.plist; verify asserts absence (:68-69); both check SEPProcessing+SpringBoard presence (prepare:379-395, patch:305-343).

**Inferno (verified via GitHub API, archived=true, public):** sep-sim.c AGPL-3.0, AppleA7IOP device, V4 modern / V2 legacy, endpoints bootstrap/control/keystore/ART/pairing/xART/HILO/log/discovery, KeystoreIPCHeader 0x54. s8000.c: includes apple_aic.h, SEPROM_BASE 0x20D000000/16MiB, s8000_create_aic(), s8000_create_sep() → apple_sep_sim_from_node(child,false)=A7IOP V2, maps DT reg, wires DT interrupts to AIC, dma-mr to sysmem; **sep_fw load is `// TODO`** (sep_fw_addr=phys_ptr; if sep_fw_filename { // TODO }). t8030.c: full SEP only if sep_rom+sep_fw present, else sim; sim+ENABLE_DATA_ENCRYPTION → "Simulated SEP cannot be used with data encryption at the moment." boot.c: KEEP_COMP includes aic,1/iop,s8000/iop-nub,sep/iop-nub,rtbuddy-v2; REM_PROPS strips content-protect/encryptable when encryption off.

**License constraint:** Inferno = QEMU-derived (GPL v3) + own code AGPL v3; sep-sim.c/s8000.c AGPL-3.0 headers. Project = MPL-2.0. Copying = license-compatibility analysis needed; reimplementing from behavior avoids it (design/legal choice).

**eShard patch list: NOT independently verified** (curl failed in sandbox + escalated approval timed out during that run). Only project's own SEP-FEASIBILITY.md:85-99 summary available (secondary). → MAIN SESSION MUST VERIFY eShard now that network is up.

**Approach ranking (SEP agent):** 1) Goal C consumer patching (low-med effort, med risk, best payoff, fits existing keybagd work); 2) Goal B fake SEP mailbox responder (high effort/risk, uncertain payoff, fallback only if kernel blocks on SEP); 3) Goal A real SEP emulation (very high, closed, S8000 fw path incomplete even in Inferno).

**Minimal SEP change set under Goal C:** keep DT SEP nodes neutralized; keep keybagd disabled; make SEPProcessing non-blocking (observe first); patch lockdownd keypair (eShard, site TBD in 12.1 binary); patch MobileKeyBag SEP/keybag deps if boot waits for unlock; patch SpringBoard/SpringBoardFoundation auth if needed; patch mobileactivationd if activation blocks UI; re-sign all with ldid; discover more consumers via guest logs. Exact minimal set uncertifiable until a boot trace names the first real blocker.

### Averroes (userspace) — COMPLETED

**Boot config/log (serial.log 189 lines):** working = FIPS POST, AppleS8000IO A0, HFS+ root mount (APFS err 79 fallback), launchd 6.0.0, "Early boot complete", full daemon import, console Bash, data disk, SSH works. SEP-related: AppleMobileApNonce _saveNonceInNVRAM/_generateNonce e00002ca fail; AppleSEPKeyStore::start _sep_enabled=1 but NO "SEP ROM timeout"/"no SEP endpoint"; AppleCredentialManager OK.

**Failing/suspicious:** launchd rejected 2 jobs err 138 "cannot be loaded on this hardware": com.apple.iomfb_bics_daemon (display color/BICS), com.apple.SepUpdateTimer. launchd internal asserts (non-fatal): +65484/0x1e (Listeners, MyUnixSocket), +186880/0x9, +186772/0x9, +66188/0x9. Crashes: logd.23 SIGTRAP, mediaserverd.5 SIGSEGV, UserEventAgent-System.3 SIGSEGV. **ASEProcessing.framework/ASEProcessing: No such file or directory** bootstrapped by accountsd/datamigrator/installd/CleanupPreparePathService — referenced at runtime, ABSENT from prepared guest (but present in APFS source, 4 string hits → copy-pipeline loss). No RTC → clock Jan 1 1970. **SpringBoard: job imported (lint HighPriorityIO/HideUntilCheckIn ×3/"constantly running"=KeepAlive) but ZERO spawn/crash/exit evidence** — either spawned-and-hung in early graphics/BackBoard init, never spawned (launchd asserts), or silent respawn loop. IOSurfaceRoot loads but no GPU behind it. Boot freeze window = pre-launchd, after IOSurface msgs (.claude/worktrees/sep-feasibility/docs/freeze-analysis-run1.md).

**APFS-volume string census (5 GB raw, grep -a; 0-hits strong-not-absolute due to APFS compression):** SpringBoard.plist 4 (exists), backboardd.plist 3, assertiond.plist 5, mobileactivationd.plist 3, recentsd.plist 2 (**recentsd EXISTS in 12.1**), frontboard.plist **0** (no standalone frontboard daemon), notificationcenterd **0**, wsd.plist **0**, assertionserviced **0**; SpringBoardFoundation.framework 20, FrontBoard.framework 15/FrontBoardServices 91/FBApplicationProcess 10 (**FrontBoard = framework hosted by SpringBoard, not a daemon**), BackBoardServices 74/SpringBoardServices 169, GraphicsServices 115/GSEvent 37/UIKitCore 74, ASEProcessing 4/4 (referenced but missing at runtime), Setup.app 6/purplebuddy 41, com.apple.springboard.plist (lowercase) 1 (ambiguous), com.apple.SpringBoard.xpc 0.

**SpringBoard chain:** system launchd daemon /System/Library/LaunchDaemons/com.apple.SpringBoard.plist, label com.apple.SpringBoard, KeepAlive; exec /System/Library/CoreServices/SpringBoard.app/SpringBoard. Frameworks present: UIKitCore, GraphicsServices/GSEvent, SpringBoardServices, BackBoardServices, FrontBoardServices/FrontBoard.framework, SpringBoardFoundation. Chain (RE knowledge, WEB-UNVERIFIED): launchd → SpringBoard main → UIKit/CF init → GraphicsServices (GSEvent)→CoreGraphics → BackBoardServices XPC → backboardd → IOKit display pair + AGX queues + multitouch(SPI) + backlight (ALL ABSENT) → FrontBoard (in-process) launches first-run app → Setup Assistant (purplebuddy) if unactivated. Failure modes: backboardd/display absent → SpringBoard HANGS in early graphics/CGS (no graceful degrade); HideUntilCheckIn means absence from launchctl list ≠ not running.

**Activation:** mobileactivationd present; Setup.app+purplebuddy present; AP-nonce FAILS (serial.log); clock 1970; no normal NIC (host↔guest TCP only via Aleph qemu_call bridge + tcp-tunnel; outbound internet untested). eShard purplebuddy-skips-setup = write "setup completed" prefs plist (exact path/keys UNCONFIRMED — network blocked; from model knowledge, low confidence). Does 12.1 SB block on activation? SB launches on unactivated device → boots to Setup Assistant as front app (not hard launch-blocker, gates USABLE ui). Activation effectively impossible today (nonce fail + no tested outbound + 1970 clock); no SIM needed (Wi-Fi activation) but none of 3 prerequisites hold.

**Dependency gap list (12):** backboardd (installed, can't function — no display/GPU/touch IOKit); GPU/AGX stack (absent, IOSurfaceRoot only, backlight removed xnu.c:38-40); touch (absent); SEP/keybags (keybagd removed, SEPProcessing failing, AP nonce failing, no device); activation (mobileactivationd present, nonce+net+time broken); ASEProcessing (missing from image — pipeline gap, extend restore logic prepare:379-388); mediaserverd (SIGSEGV, audio HW absent); UserEventAgent-System (SIGSEGV, power/assertion IOKit?); logd (SIGTRAP, blinds oslog debugging); RTC/time (absent, emulate apple,rtc); /var skeleton (only tmp/run/mobile/Library/Caches guaranteed prepare:171-174); recentsd+assertiond (present, NOT gaps). Premise corrections: frontboard daemon/wsd/notificationcenterd/assertionserviced DON'T exist by those names in 16B92.

**Other blockers beyond SEP/GPU/touch:** launchd asserts (maybe Mach-service registration impact, untested vs instruction patch); ASEProcessing copy-pipeline loss (installd failing → app/container provisioning broken, matters for launching apps under SB); 2 jobs rejected by hardware; /private/var sparseness (SB-as-root writes /var/root/Library/Preferences; apps need /var/mobile+/var/containers); display resolution (n66ap 1080×1920@3x, no screen geometry w/o display service, eShard DTB-spoofed framebuffer); sandbox/container (hits apps via installd more than SB's own launch); HideUntilCheckIn (diagnosis caveat); boot freezes pre-launchd (orthogonal but test-reliability).

**SB conclusions:** (1) job installed/imported/KeepAlive but no output/exit evidence — most probable spawned-and-hung in early graphics/BackBoard init (no GPU/display/touch IOKit by construction). (2) SEP not hard blocker for SB LAUNCH per eShard, but blocker for keybag/securityd/activation correctness. (3) Activation cannot succeed today → even launched SB shows Setup Assistant unless purplebuddy/activation patch. (4) guest image has integrity gaps (ASEProcessing; no-xattr rsync lossy) + /private/var nearly empty. (5) premise corrections (no frontboard/wsd/notificationcenterd daemons; recentsd+assertiond exist).

**Hypotheses:** H1 SB hung in BackBoardServices/CGS waiting on backboardd (can't init w/o display IOKit). H2 launchd asserts from missing endpoint/IOKit (not instruction patch), cosmetic for SB. H3 ASEProcessing loss = apfs-fuse/rsync artifact, fixable via existing restore block. H4 with graphics+input stubs + eShard consumer patches, 12.1 SB reaches Setup Assistant (not home screen) → "SB running" vs "usable UI" are separate milestones.

**NOTE:** Both agents' web fetches were network-blocked during their runs. eShard blog + Inferno docs + kOtusin/mwpcheung/hack-different URLs are cited via local docs but NOT freshly verified by them. MAIN SESSION (network now up) must verify eShard P1/P2 + Inferno status + prior-art URLs.

### DTB full node inventory (main session, 2026-12-24; /tmp wiped by reboot, re-parsed)

Parser: /tmp/dtb_parse.py (mirrors hw/arm/xnu_dtb.c read_dtb_node/read_dtb_prop:
node=u32 prop_count+u32 child_count; prop=32B name+u32 len(&~0x80000000)+value; 4-align).
Full 153-node list appended at end of this file. Sanity vs Wegener: /arm-io/aic
@0x5898 (his 0x5897), /arm-io/sep @0xb79c (his 0xb799), iop-sep-nub @0xb9c8 (exact) —
1-3 byte offset-convention difference; nodes/compatibles CONFIRMED identical.

Top-level: device-tree/{arm-io(126 nodes), product(6), chosen(5), cpus(3), vram, sacm,
pram, options, memory, dock, defaults, charger, buttons, baseband, backlight, aliases}.

Key hardware nodes (all currently SCRUBBED by KEEP_COMP except uart/root/wdt/arm-io):
- **Display**: `/arm-io/disp0` compatible=`adbe0,s8000`, device_type=`display-subsystem`,
  interrupts {0x8c,0x8f,0x90,0x91,0x92} via AIC (phandle 0x10), iommu-parent phandle 0x57,
  clock-ids {0x120,0x11f}, reg region incl. 0x206200000 (arm-io base 0x200000000),
  function-frame_swap, display-default-color, dot-pitch.
- **GPU**: `/arm-io/sgx` compatible=`gpu,s8000`, device_type=`sgx`, reg @0x100000000
  (+0x1e0000000 second region), interrupts {0xaa..0xae} via AIC, **metal-standard=0x100**,
  opengl-standard=0x300, gpu-pwr-* perf tables → Metal-first stack confirmed in DT.
- **Touch**: `/arm-io/spi2/multi-touch` compatible=`multi-touch,n66,2`,
  device_type=`multi-touch`, IRQ 0x8e (142), interrupt-parent phandle **0x18 (NOT AIC
  0x10 — SPI-domain interrupt router)**, reg + multi-touch-calibration
  (`syscfg/MtCl/0x400,zeroes/0x400`), orb-accel-cal etc.
- **Backlight (dual)**: `/arm-io/i2c0/lm3539` + `/arm-io/i2c2/lm3539-1`
  compatible=`backlight,lm3539` (reg-lm3534/compatible-lm3534 = `backlight,lm3534`);
  top-level `/backlight` compatible=`backlight` device_type=`backlight` use-AAP=1
  dual-backlight-controllers=1 function-backlight_enable("Elkb"). ← REM_NAMES targets.
- **Display PMU**: `/arm-io/i2c0/display-pmu` compatible=`display-pmu,chestnut`.
- **Display EEPROM**: `/arm-io/i2c2/display-eeprom` (`eeprom,i2c`) + `/display-eeprom-data`
  (`diagnostic-data,format1`).
- **Tristar**: `/arm-io/i2c1/tristar` compatible=`tristar,cbtl1610` (USB/acc IC, dock link).
- **Charger**: `/charger` compatible=`charger,n88`.
- **SEP/AIC**: `/arm-io/aic` (`aic,1`), `/arm-io/aic-timebase`, `/arm-io/sep` (`iop,s8000`),
  `/arm-io/sep/iop-sep-nub` (`iop-nub,sep`) — Wegener topology confirmed.
- Others of note: `/vram`, `/pram`, `/sacm`, `/baseband`, `/buttons`, `/dock`, `/options`.

### URL verification (main session, 2026-12-24; all re-checked live)
- 200: ChefKissInc/Inferno, kOtusin/QEMU-t8030, mwpcheung/AppleSEPFirmware,
  hack-different/apple-knowledge, alephsecurity/xnu-qemu-arm64(+ -tools),
  TrungNguyen1909/qemu-t8030, eshard.com P1+P2 blogs.
- 404: checkra1n/Driver (wrong repo name — eShard used PongoOS+checkra1n KPF; correct
  repos are checkra1n/checkra1n, checkra1n/PongoOS — verify before citing).
- eShard P1/P2 re-fetched to /tmp/eshard_p{1,2}.html (titles confirmed) after /tmp wipe.
0x000000 device-tree compatible=N66AP|iPhone8,2|AppleARM|
0x0003c4 device-tree/chosen compatible=
0x002fc8 device-tree/chosen/manifest-properties compatible=
0x003aa8 device-tree/chosen/manifest-object-properties compatible=
0x004590 device-tree/chosen/memory-map compatible=
0x00495c device-tree/chosen/iBoot compatible=
0x004a58 device-tree/options compatible=
0x004ab4 device-tree/cpus compatible=
0x004b60 device-tree/cpus/cpu0 compatible=apple,twister|ARM,v8|
0x004f14 device-tree/cpus/cpu1 compatible=apple,twister|ARM,v8|
0x005198 device-tree/aliases compatible=
0x0051f4 device-tree/memory compatible=
0x0052a8 device-tree/pram compatible=
0x005364 device-tree/vram compatible=
0x005420 device-tree/arm-io compatible=arm-io,s8000|
0x005898 device-tree/arm-io/aic compatible=aic,1|
0x005afc device-tree/arm-io/aic-timebase compatible=
0x005bc0 device-tree/arm-io/pmgr compatible=pmgr1,s8000|
0x0084f0 device-tree/arm-io/pmgr/soc-tuner compatible=soc-tuner,s8000|
0x008870 device-tree/arm-io/pmgr/clpc compatible=clpc,s8000|
0x009978 device-tree/arm-io/nco compatible=nco,s8000|nco,s5l8960x|
0x009ac4 device-tree/arm-io/nco compatible=nco,s8000|nco,s5l8960x|
0x009c10 device-tree/arm-io/wdt compatible=wdt,s8000|wdt,s5l8960x|
0x009e38 device-tree/arm-io/gpio compatible=gpio,s8000|gpio,s5l8960x|
0x00a070 device-tree/arm-io/mcc compatible=mcc,s8000|
0x00a27c device-tree/arm-io/error-handler compatible=error-handler,s8000|
0x00a3c4 device-tree/arm-io/dwi compatible=dwi,s8000|
0x00a5e8 device-tree/arm-io/pwm compatible=pwm,s8000|pwm,s5l8920x|
0x00a750 device-tree/arm-io/aes compatible=aes,s8000|
0x00a8bc device-tree/arm-io/aop compatible=iop,s8000|
0x00ab40 device-tree/arm-io/aop/iop-aop-nub compatible=iop-nub,rtbuddy|
0x00acf4 device-tree/arm-io/aop/iop-aop-nub/accel compatible=
0x00aebc device-tree/arm-io/aop/iop-aop-nub/gyro compatible=
0x00b084 device-tree/arm-io/aop/iop-aop-nub/compass compatible=
0x00b1c0 device-tree/arm-io/aop/iop-aop-nub/pressure compatible=
0x00b2d0 device-tree/arm-io/aop/iop-aop-nub/spherecontrol compatible=
0x00b39c device-tree/arm-io/aop/iop-aop-nub/mca compatible=
0x00b50c device-tree/arm-io/aop-gpio compatible=gpio,s8000|gpio,s5l8960x|
0x00b79c device-tree/arm-io/sep compatible=iop,s8000|
0x00b9c8 device-tree/arm-io/sep/iop-sep-nub compatible=iop-nub,sep|
0x00bac0 device-tree/arm-io/sio compatible=iop,s8000|
0x00bd18 device-tree/arm-io/sio/iop-sio-nub compatible=iop-nub,sio|
0x00bda8 device-tree/arm-io/sio/iop-sio-nub/sio-dma compatible=sio-dma-controller|
0x00be68 device-tree/arm-io/uart0 compatible=uart-1,samsung|
0x00c0a0 device-tree/arm-io/uart0/debug-console compatible=
0x00c104 device-tree/arm-io/uart1 compatible=uart-1,samsung|
0x00c3e0 device-tree/arm-io/uart1/bluetooth compatible=bluetooth,n88|
0x00c6d8 device-tree/arm-io/uart3 compatible=uart-1,samsung|
0x00c9b4 device-tree/arm-io/uart3/stockholm compatible=
0x00cc9c device-tree/arm-io/uart4 compatible=uart-1,samsung|
0x00cf78 device-tree/arm-io/uart4/wlan compatible=wlan-pcie-uart,bcm4350|wlan-pcie-uart,bcm|
0x00d7f8 device-tree/arm-io/uart5 compatible=uart-1,samsung|
0x00da0c device-tree/arm-io/uart5/gas-gauge compatible=gas-gauge,bq27540|gas-gauge,hdq|
0x00dc90 device-tree/arm-io/uart6 compatible=uart-1,samsung|
0x00dea4 device-tree/arm-io/uart6/iap compatible=
0x00df28 device-tree/arm-io/spi1 compatible=spi-1,samsung|
0x00e160 device-tree/arm-io/spi1/audio-codec compatible=audio-control,cs42l71|
0x00e6bc device-tree/arm-io/spi2 compatible=spi-1,samsung|
0x00e980 device-tree/arm-io/spi2/multi-touch compatible=multi-touch,n66,2|||||||||||||||||||||||||||||||||||||||||||||||
0x00ed64 device-tree/arm-io/spi3 compatible=spi-1,samsung|
0x00f020 device-tree/arm-io/spi3/mesa compatible=biosensor,mesa|
0x00f2fc device-tree/arm-io/otgphyctrl compatible=otgphyctrl,s8000|otgphyctrl,s5l8960x|
0x00f50c device-tree/arm-io/usb-complex compatible=usb-complex,s8000|usb-complex,s5l8960x|
0x00f788 device-tree/arm-io/usb-complex/usb-device compatible=usb-device,s8000|usb-device,t7000|usb-device,s5l8900x|
0x00fc20 device-tree/arm-io/usb-complex/usb-ehci0 compatible=usb-ehci,s8000|usb-ehci,t7000|usb-ehci,s5l8960x|
0x00fed8 device-tree/arm-io/usb-complex/usb-ehci0/usb-ehci0-port1 compatible=
0x010010 device-tree/arm-io/usb-complex/usb-ohci0 compatible=usb-ohci,s8000|usb-ohci,t7000|usb-ohci,s5l8960x|
0x0102a0 device-tree/arm-io/usb-complex/usb-ohci0/usb-ohci0-port1 compatible=
0x0103d8 device-tree/arm-io/i2c0 compatible=i2c,s8000|i2c,s5l8940x|iic,soft|
0x01065c device-tree/arm-io/i2c0/pmu compatible=pmu,d2255|
0x0109dc device-tree/arm-io/i2c0/display-pmu compatible=display-pmu,chestnut|
0x010b58 device-tree/arm-io/i2c0/lm3539 compatible=backlight,lm3539|
0x010ce4 device-tree/arm-io/i2c1 compatible=i2c,s8000|i2c,s5l8940x|iic,soft|
0x010f68 device-tree/arm-io/i2c1/audio-speaker compatible=audio-control,cs35l19|
0x0112cc device-tree/arm-io/i2c1/audio-actuator compatible=audio-control,cs35l19|
0x011604 device-tree/arm-io/i2c1/tigris compatible=charger,sn2400|
0x011798 device-tree/arm-io/i2c1/tristar compatible=tristar,cbtl1610|
0x011f00 device-tree/arm-io/i2c2 compatible=i2c,s8000|i2c,s5l8940x|iic,soft|
0x012184 device-tree/arm-io/i2c2/als compatible=als,ct821|
0x0123cc device-tree/arm-io/i2c2/display-eeprom compatible=eeprom,i2c|
0x01250c device-tree/arm-io/i2c2/display-eeprom/display-eeprom-data compatible=diagnostic-data,format1|
0x012604 device-tree/arm-io/i2c2/lm3539-1 compatible=backlight,lm3539|
0x012794 device-tree/arm-io/mipi-dsim compatible=mipi-dsim-1,synopsys|
0x012ca8 device-tree/arm-io/mipi-dsim/lcd compatible=lcd,pinot|
0x012e18 device-tree/arm-io/disp0 compatible=adbe0,s8000|
0x013170 device-tree/arm-io/dart-disp0 compatible=dart,s8000|dart,s5l8960x|
0x01344c device-tree/arm-io/dart-disp0/mapper-disp0 compatible=iommu-mapper|
0x0135b4 device-tree/arm-io/scaler0 compatible=scaler,s8000|scaler,s5l8960x|
0x0137f8 device-tree/arm-io/dart-scaler compatible=dart,s8000|dart,s5l8960x|
0x013aac device-tree/arm-io/dart-scaler/mapper-scaler compatible=iommu-mapper|
0x013c14 device-tree/arm-io/jpeg compatible=jpeg,s8000|jpeg,s5l8920x|
0x013e34 device-tree/arm-io/dart-jpeg compatible=dart,s8000|dart,s5l8960x|
0x0140ac device-tree/arm-io/dart-jpeg/mapper-jpeg compatible=iommu-mapper|
0x0141ec device-tree/arm-io/isp compatible=isp,s8000|isp,s5l8960x|
0x014960 device-tree/arm-io/dart-isp compatible=dart,s8000|dart,s5l8960x|
0x014c5c device-tree/arm-io/dart-isp/mapper-isp compatible=iommu-mapper|
0x014d98 device-tree/arm-io/ave compatible=ave,s8000|
0x014fcc device-tree/arm-io/dart-ave compatible=dart,s8000|dart,s5l8960x|
0x0152c8 device-tree/arm-io/dart-ave/mapper-ave compatible=iommu-mapper|
0x01542c device-tree/arm-io/vxd compatible=vxd,s8000|vxd,s5l8920x|
0x015664 device-tree/arm-io/sgx compatible=gpu,s8000|
0x015dbc device-tree/arm-io/i2s-switch compatible=i2s-switch,s8000|i2s-switch,s5l8960x|
0x015ecc device-tree/arm-io/mca0 compatible=mca,s8000|mca,s5l8950x|
0x01621c device-tree/arm-io/mca0/audio-codec compatible=audio-data,cs42l71|
0x01632c device-tree/arm-io/mca1 compatible=mca,s8000|mca,s5l8950x|
0x01667c device-tree/arm-io/mca1/audio-actuator compatible=audio-data,cs35l19|
0x016790 device-tree/arm-io/mca2 compatible=mca,s8000|mca,s5l8950x|
0x016ae0 device-tree/arm-io/mca2/audio-codec-reference compatible=audio-data,reference|
0x016c40 device-tree/arm-io/mca2/audio-speaker compatible=audio-data,cs35l19|
0x016d54 device-tree/arm-io/mca3 compatible=mca,s8000|mca,s5l8950x|
0x0170a4 device-tree/arm-io/mca3/audio-baseband-voice compatible=audio-data,baseband-voice|
0x017258 device-tree/arm-io/mca4 compatible=mca,s8000|mca,s5l8950x|
0x0175a8 device-tree/arm-io/mca4/audio-codec-voice compatible=audio-data,voice|
0x017740 device-tree/arm-io/swcpt compatible=swcpt,s8000|swcpt,t7000|
0x0179d8 device-tree/arm-io/apcie compatible=apcie,s8000|
0x017f18 device-tree/arm-io/apcie/pci-bridge0 compatible=
0x01821c device-tree/arm-io/apcie/pci-bridge0/s3e compatible=
0x018698 device-tree/arm-io/apcie/pci-bridge1 compatible=
0x018958 device-tree/arm-io/apcie/pci-bridge1/wlan compatible=wlan-pcie,bcm4350|wlan-pcie,bcm|
0x018b4c device-tree/arm-io/apcie/pci-bridge2 compatible=
0x018e4c device-tree/arm-io/apcie/pci-bridge2/baseband-pcie compatible=
0x019054 device-tree/arm-io/dart-apcie0 compatible=dart,s8000|dart,s5l8960x|
0x01931c device-tree/arm-io/dart-apcie0/mapper-apcie0 compatible=iommu-mapper|
0x01940c device-tree/arm-io/nvme-mmu0 compatible=nvme-mmu,s8000|
0x01965c device-tree/arm-io/dart-apcie1 compatible=dart,s8000|dart,s5l8960x|
0x0198fc device-tree/arm-io/dart-apcie1/mapper-apcie1 compatible=iommu-mapper|
0x0199ec device-tree/arm-io/dart-apcie2 compatible=dart,s8000|dart,s5l8960x|
0x019c8c device-tree/arm-io/dart-apcie2/mapper-apcie2 compatible=iommu-mapper|
0x019d7c device-tree/arm-io/amc compatible=amctempsensor,s8000|amctempsensor,s5l8960x|
0x01a070 device-tree/arm-io/sochot0 compatible=sochot,s5l8955x|
0x01a3e0 device-tree/arm-io/sochot1 compatible=sochot,s5l8955x|
0x01a730 device-tree/arm-io/tempsensor0 compatible=tempsensor,s8000|
0x01ab8c device-tree/arm-io/tempsensor1 compatible=tempsensor,s8000|
0x01afe8 device-tree/arm-io/tempsensor2 compatible=tempsensor,s8000|
0x01b444 device-tree/arm-io/tempsensor3 compatible=tempsensor,s8000|
0x01b8e8 device-tree/arm-io/tempsensor4 compatible=tempsensor,s8000|
0x01bd8c device-tree/arm-io/tempsensor5 compatible=tempsensor,s8000|
0x01c230 device-tree/arm-io/dietempctl0 compatible=dietempctl,s8000|
0x01c2f8 device-tree/arm-io/vtempctl0 compatible=vtempctl,s8000|
0x01c3bc device-tree/arm-io/cpu-debug-interface compatible=
0x01c790 device-tree/buttons compatible=buttons|
0x01cb7c device-tree/dock compatible=dock,9pin|
0x01cd64 device-tree/charger compatible=charger,n88|
0x01d048 device-tree/backlight compatible=backlight|
0x01dc4c device-tree/baseband compatible=baseband,n41|
0x01e1d0 device-tree/sacm compatible=sacm,1|
0x01e258 device-tree/defaults compatible=
0x01e4d8 device-tree/product compatible=
0x01ed54 device-tree/product/camera compatible=
0x01f238 device-tree/product/facetime compatible=
0x01f464 device-tree/product/maps compatible=
0x01f55c device-tree/product/haptics compatible=
0x01f5e0 device-tree/product/audio compatible=

### DTB additional identities (main session, 2026-12-24, second pass)
- **NO rtc node anywhere in the 153-node DTB** → "no RTC" confirmed at DT
  level; clock fix = userspace date sync or a new QEMU device (M1/M5).
- `/arm-io/spi1/audio-codec` = `audio-control,cs42l71` (Cirrus audio).
- `/arm-io/spi2` = `spi-1,samsung` bus carrying `multi-touch,n66,2`.
- `/arm-io/spi3/mesa` = `biosensor,mesa` (Touch ID sensor bus).
- `/arm-io/i2c0/pmu` = `pmu,d2255`.
- `/arm-io/i2c1/audio-speaker` + `audio-actuator` = `audio-control,cs35l19`.
- `/arm-io/i2c1/tigris` = `charger,sn2400`; `/charger` = `charger,n88`.
- `/arm-io/i2c2/als` = `als,ct821` (ambient light).
- `/arm-io/mca3/audio-baseband-voice` = `audio-data,baseband-voice`.
- `/arm-io/apcie/pci-bridge2/baseband-pcie` → `/baseband` = `baseband,n41`
  (baseband hangs off a PCIe bridge, not a simple MMIO node).
- `/buttons` (`buttons`), `/dock` (`dock,9pin`), `/sacm` (`sacm,1`),
  `/options`, `/vram`, `/pram` — all present, all scrubbed by KEEP_COMP.
- Implication for M3 (touch): touch lives on an SPI bus whose IRQs route
  through phandle 0x18 (not AIC 0x10) — a QEMU touch model must either
  emulate that router or inject at a higher level (IOHID/guest-socket).

### Kierkegaard (QEMU board audit) — COMPLETED (final report 2026-12-24)

Full report text (folded into roadmap §9; preserved here verbatim for provenance):

**Fork identity**: QEMU **4.2.0** base (`xnu-qemu-arm64-master/VERSION`), upstream `github.com/alephsecurity/xnu-qemu-arm64` pinned at `2694993f…` (`bin/download-required-files.sh`); README: "fork of the official QEMU repository… goal is to boot a fully functional iOS system… follow @alephsecurity and @JonathanAfek" (`README.md:9,36-46`). Machine type `iPhone6splus-n66-s8000` (`n66_iphone6splus.c:835`).

**CPU**: `max_cpus=1` (`:837`), default `cortex-a57` (`:844`), launcher overrides with `-cpu max -m 6G` (`bin/run-ios12.sh`). **EL2 and EL3 forced off** (`:397,:399` — "set secure monitor to false"); the single SMC in the kernel is NOPed. Apple SoC sysregs (HID11/3/5/4/8/7, LSU_ERR_STS, PMC0/1, PMCR1, PMSR, L2ACTLR_EL1) are **plain R/W storage with no behavior** (`:83-130,189-203`).

**Interrupts**: none. "currently support only a single CPU and thus use no interrupt controller and wire IRQs from devices directly to the CPU" (`:406-408`). The **only** interrupt wire: `GTIMER_PHYS → ARM_CPU_FIQ` (`:586`, "as expected by Apple's SoCs"). UART gets a **dummy, deliberately unconnected** platform-bus IRQ (`:219-225`); serial input is a polling thread (`serial=3`).

**Memory map** (`n66_ns_memory_setup :281-373`, base `0x40000000`): kernelcache at phys base via `arm_load_macho` (`xnu.c:444-489`, entry from `LC_UNIXTHREAD`); **kernel runs at preferred VA `0xFFFFFFF000000000`, no slide** (derived from `macho_file_highest_lowest_base` `xnu.c:414-442` + fixed-address comment `:447-450`) — this is what makes all hardcoded 16B92 patch VAs valid. Then optional ramdisk, DTB, boot-args struct (`xnu.h:98-112`), `AllocatedData` (hook code/funcs + `ramfb[0x2D4C00]` + `hook_globals[0x400]` at fixed PA `0x49BF4C00`, `n66_iphone6splus.h:92-97`), then general RAM. Reset: `x0=kbootargs_pa`, `pc=kpc_pa` (`:416-427`).

**Device inventory — complete**: CPU, memory/loads, driver-hook trampoline (if `driver-filename`), **qc-file-0/1/2** slots, hook-funcs (≤30), UART, timer-FIQ, ramfb. **Nothing else**: no AIC, no watchdog, no RTC, no GPU, no SEP, no USB, no DART. Unmodeled MMIO falls to QEMU default unassigned handling.

**qc-file-0/1 are not QEMU block devices** — host files opened `O_RDWR` into a static `file_fds[8]` table (`guest-file.c:28-42`), accessed by the guest via `qemu_call` ops `QC_READ/WRITE/SIZE_FILE` (0x2000/transaction, `abort()` on error, `guest-file.c:44-111`). `run-ios12.sh` maps qc-file-0→`hfs.main` (root), qc-file-1→`hfs.sec` (`/private/var`); both fsck'd before every boot. **All disk I/O = guest kext → coprocessor-register RPC → host file syscalls.**

**`qemu_call` channel** (the machine's only guest↔host RPC): system reg `S3_3_C15_C15_0` (`:134-139,:164-169`), `ARM_CP_IO`, writefn `qemu_call`. Guest writes a **guest-PA of a packed `qemu_call_t{call_number;args;retval;error}`** (`include/hw/arm/guest-services/general.h:55-78`); QEMU reads it via `cpu_memory_rw_debug`, dispatches (`guest-services.c:106-240`), writes response back. Calls: `QC_CLOSE 0x100, QC_FCNTL 0x101, QC_SOCKET 0x110, ACCEPT/BIND/CONNECT/LISTEN/RECV/SEND/WRITE_FILE/READ_FILE/SIZE_FILE`. **`value==0` is special**: kernel-task-port notification — QEMU installs the Aleph driver trampoline (MMU must be up), installs hook-funcs once, then **replays the patched-over original instruction** `str x20,[x23]` (`guest-services.c:114-151`). Guest-side MSR encoding: `0xD51BF000` (`aleph_bdev_drv/src/qemu-guest-services/general.c:29-37`); kernel patch writes `MSR …, xzr` = `0xd51bff1f` (`n66_iphone6splus.c:187`). `qemu_call_status` always returns 0 (`guest-services.c:100-104`). 12*86 adds a Darwin↔Linux compat layer: sockaddr_in translation (`guest-socket.c:32-89`), errno remap (`guest-services.c:45-98`), O_NONBLOCK bits (`guest-fds.c:141,161-196`); limits 256 fds / 4 KiB per socket xfer / 8 file fds; **blocking host syscalls inside vCPU context** ("TODO: timeout", `guest-socket.c:128,245`).

**DTB = Apple's native PE format, not FDT**: `DeviceTree.n66ap.im4p.out` is IM4P `dtre` (`prepare_firmware.py:160-166`); nodes are `{u32 nProperties; u32 nChildren; props…; children…}`, props `{char name[32]; u32 length; value}` (`xnu_dtb.h:32-45`, parser `xnu_dtb.c:46-111`) — byte-identical to XNU's `DeviceTreeNode` (`darwin-xnu/pexpert/pexpert/device_tree.h:70-86`); `DTInit()` is a bare pointer cast (`pexpert/gen/device_tree.c:161-165`). Parser masks the `0x80000000` `DT_PROP_FLAG_PLACEHOLDER` bit (`xnu_dtb.c:55-57`).

**DTB processing** (`macho_load_dtb`, `xnu.c:127-268`): extracts UART MMIO PA from `arm-io` `ranges[1]` + `uart0.reg[0]` (asserts `boot-console`, `:139-165`) → the console is an **Exynos 4210 UART model placed at the Apple UART's DTB address** (`:212-229`); **removes root `secure-root-prefix`** — "responsible for the waited for event in PE that never happens" (SEP/secure-root wait, `:167-173`); sets timebase/fixed-frequency 24 MHz (`:175-198`); random-seed `0xdead000d`×8; display-rotation/scale; `security-domain=0`, `chip-epoch=0`, `debug-enabled=0xffffffff` "needed by the image4 parser module" (`:232-237`); optional RAMDisk memory-map entry. Then the scrubber + re-serialize (`:253-264`).

**`macho_dtb_node_process` / KEEP_COMP** (`xnu.c:33-39,67-125`): for every node, if `compatible` doesn't prefix-match `KEEP_COMP`, the value is overwritten with `'~'` bytes (node + property kept); same for `name`/`device_type` vs `REM_NAMES`/`REM_DEV_TYPES` (only `"backlight"`). Matching = `memcmp` over **raw compatible bytes including embedded NULs**, entries `$`-terminated (`:77-81`, `sstrlen` `:60-65`). **Exactly 4 entries survive** (`xnu.c:33-35`): `"uart-1,samsung"`, `"N66AP\0iPhone8,2\0AppleARM"` (root), `"wdt,s8000\0wdt,s5l8960x"`, `"arm-io,s8000"`. Everything else in the 153-node tree is scrubbed → **those kexts can never match**. Node *names* survive (only `backlight` names are removed).

**disp0 mystery — resolved**: the DTB contains `device-tree/arm-io/disp0` (compatible `adbe0,s8000`, device_type `display-subsystem`; plus `dart-disp0`/`mapper-disp0` children). The Aleph driver's `IOService_nameMatching("disp0")` (`aleph_bdev_drv/src/main.c:74`) demonstrably succeeds (block devices appear, `serial.log:57-64`) — XNU's ARM platform layer (closed `AppleARMPE` kext) publishes DT nodes as IORegistry services named by node name, and the name survives scrubbing even though the compatible is `~`-scrubbed. So the fb device attaches to a **name-matched but driver-less** `disp0` node.

**ramfb path** (`xnu-ramfb=on`, machine property — *not* a kernel arg): `n66_set_xnu_ramfb` (`:735-747`) → `ramfb_pa` in AllocatedData; `TYPE_XNU_RAMFB_DEVICE` sysbus device with props `as` (AddressSpace ptr!), `fb_pa`, `fb_size=0x2D4C00`, `display_cfg{600×800, linesize 1800}` (`xnu_fb_cfg.c:181-193`); `GraphicHwOps.gfx_update` **pulls** guest RAM on display refresh (`xnu_ramfb.c:27-52,86-127`). No MMIO, no IRQ, no DTB node — kernel reaches it purely via `boot_args.Video`. Known inconsistency: `V_DEPTH 16` vs `PIXMAN_LE_r8g8b8`/linesize 600*3 (`xnu_fb_cfg.h:8-12`).

**Trampoline/hook engine** (`xnu_trampoline_hook.c:311-500`, `xnu_pagetable.c:93-230`): 3-inst `adrp/add/br` patch at absolute VA → RAM trampoline saves x0–x30 + d0–d31 → `blr` callback → restore → replay 3 original insts → resume. Buffers made executable by walking **guest EL1 page tables via TCR_EL1** (40-bit IPS only, `abort()` otherwise, `xnu_pagetable.c:108-111`). **Latent bug**: save/restore slot for regs (22,23) is `0x30` (`:355`, restore `:415`) — same slot as (6,7) (`:347,:407`); x6/x7 are not preserved across hooks (caller-saved, so benign today; a correctness trap for new hooks).

**Boot flow**: (1) run-ios12.sh QEMU_ARGS — QEMU's comma-splitting makes `kern-cmd-args="debug=0x8 kextlog=0xfff cpus=1 rd=disk0 serial=3"` and `xnu-ramfb=on` **two machine properties**; guest echo confirms boot-args WITHOUT xnu-ramfb (`serial.log:65`). (2) kern-cmd-args → `boot_args.CommandLine` (`xnu.c:364-367`); consumption: debug=0x8→DB_KPRT (`pe_kprintf.c:35`); kextlog=0xfff→`PE_parse_boot_argn` (`OSKext.cpp:703`); cpus=1 (`machine_routines.c:798`); serial=3 (`arm_init.c:409` + `SERIALMODE_OUTPUT`→`switch_to_serial_console()` `:428`); rd=disk0 (parse site not located). (3) Kernel entry: patched first instructions enable FP/SIMD (`CPACR_EL1=0x300000`, `:178-185`) → kernel maps at preferred VA (no slide) → MMU up → first `task_create_internal` kernel-task-port write hits patch #5 → `MSR qemu_call, xzr` → QEMU installs trampoline at `UBC_INIT_VADDR_16B92` (= start of `bsd_init`, chosen because "IOKIT system is already initialized… no mounting of any FS happened yet so we have a chance for our block device driver to present a new block device", `:63-81`) → Aleph `_start` registers bdev/fb/fbuc meta-classes, waits for `AppleARMPE` + `disp0`, presents `1AlephBDev`/`2AlephBDev` ("1…" prefix hack makes disk0 first-registered; `IOSleep(1000)` between devices fixes enumeration order; `main.c:44-100`) → returns into original `ubc_init` → `vfs_mountroot` finds disk0 → HFS+ root (`serial.log:57-64`) → patched launchd → console Bash (`:174`), TcpTunnel + Dropbear → root SSH (`:184`). (4) Aleph bdev class clones `IOBlockStorageDevice` vtable, overriding `doAsyncReadWrite` via `QC_READ_FILE`/`QC_WRITE_FILE` (`aleph_bdev_mclass.c:39-60`); build: `symbols.nm` = llvm-nm of the **real** kernelcache (`prepare-ios12-vm.sh:109-115`), headers from darwin-xnu @ xnu-4903.221.2, `aarch64-none-elf` flat PIC.

**Guest patch pipeline — three mechanisms, no fourth** (no firmware, no NVRAM, no SMC handling):
(a) Runtime kernel patches — `n66_patch_kernel` (`n66_iphone6splus.c:231-279`), in-memory via `vtop_static`. All addresses `#define …_16B92` (`:51-61,81`); **zero byte-validation**:
  1. `0xfffffff0070a5098` → 5-inst FP-enable + branch (CPACR_EL1=0x300000)
  2. `0xfffffff0070996d8` → `b +0xe4` (avoid `dc zva`)
  3. `0xfffffff0070a7d3c` → `nop` (SMC; "no longer use a secure monitor… disabled KPP")
  4. `0xfffffff00748ef30` → `mov w7,#0` (parse_machfile: zero slide → **userland ASLR off**)
  5. `0xfffffff0070f4d90` → `msr S3_3_C15_C15_0, xzr` (task_create_internal → QEMU notify/hook; original `str x20,[x23]` replayed)
  6–10. `0x74a27bc`→nop; `0x70d7cb8`, `0x70d82d8`, `0x70d7b04`, `0x70d810c`→`cmp x9,x9` (task_for_pid forced to succeed)
(b) On-disk launchd patch — `bin/patch_ios12_launchd.py`: at `LAUNCHD_VA=0x10002FB18` (`:15`) expects `f4 07 9f 1a` = `cset w20, ne` (`:16`), replaces with `34 00 80 52` = `mov w20, #1` (`:17`) — forces Aleph's identified-hardware/restore check always-true. Build-specificity handled by **instruction-content verification** (refuses unless bytes match, `:80-84`); VA→file offset via `LC_SEGMENT_64` (`:24-55`); backup → `ldid -e` entitlements → re-sign (`:103-123`); restore-on-failure. `bin/patch-ios12-vm.sh` (390 lines) orchestrates: VM-stopped check (`:44`), project ldid (`:47-49`), hfsplus mount, launchd working dirs + keybag removal (`:97`), Dropbear hostkeys (`:179`), python patcher (`:382`). `verify-ios12-guest.py` re-checks the launchd patch by importing the patcher's constants.
(c) Userland assembly — `bin/prepare-ios12-vm.sh`: firmware extraction, driver build, APFS-system-volume mount via apfs-fuse, copy into 6 GiB **HFS+** hfs.main + hfs.sec (Aleph driver expects HFS+, not APFS), fstab/launchd jobs (console Bash, tunnel, Dropbear), **keybag daemon removal** (`:404-405`), **SEPProcessing + SpringBoard rsync fallback from APFS source** (`:379-395`: SEP_BINARY `:379`, conditional rsyncs `:381-388`, warnings `:390-395`), dyld-cache/launchd asserts, ECDSA host key.
**Audit-confirmed gap**: the rsync fallback covers **SEPProcessing** and SpringBoard — **ASEProcessing.framework is a different framework and is NOT covered** (real remaining gap; M1 must add it).

**Extensibility patterns**: (4.1) new MMIO device: qdev_create + props + realize + memory_region_add_subregion at chosen PA in n66_machine_init; address fixed or DTB-derived (UART precedent); also FileMmioDev (host-fd-backed MMIO, `xnu_file_mmio_dev.c:24-70`), cp-register traps (`ARM_CP_IO`, `xnu_cpacr.c:24-60`). Caveat: machine registers no MMIO regions except UART; PA must be consistent DTB↔QEMU; compatible must survive KEEP_COMP. (4.2) DTB: un-scrub via KEEP_COMP (`"gpu,s8000$"`, `"adbe0,s8000$"`, `"aic,1$"`, `"multi-touch,n66,2$"`, NULs included, $-terminated); edit props via add_dtb_prop/remove_dtb_prop/get_dtb_child_node_by_name (`xnu_dtb.c:164-203,288-316`); add whole nodes — **no add_dtb_node helper** — construct DTBNode, append to parent child_nodes, bump child_node_count (serialization recurses generically); scrubbing runs LAST (`xnu.c:253`) so new nodes need KEEP_COMP in the same pass. (4.3) new RPC service: add QC_* number (`general.h:37-53`), handler in qemu_call switch (`guest-services.c:106-240`), guest wrapper (MSR `0xD51BF000`); share headers via `include/hw/arm/guest-services/`; no IRQ/MMIO/DTB change; costs: synchronous vCPU stall, 4 KiB caps; new file slot: extend file_fds[8] + machine property + QC_* op. Kernel-side consumers: trampoline hooks (hook-funcs ≤30 sites, `filepath@va@scratch_reg`, parser `:432-526`; templates in `function-hooks/` for ipc_kmsg_send/ipc_mqueue_send) or the driver binary; hook_globals fixed PA/VA shared page (`:447-450`) — adjust if AllocatedData layout changes. (4.4) interrupts without AIC, ranked: 1. **Polling/RPC (proven, zero infra)** — UART keyboard polls; ramfb pull-based; QC_TOUCH_POLL-style call or hook feeding IORegistry/HIDEventQueue needs no interrupts; **best fit for SEP mailbox (request-response) and touch latency tolerances**. 2. Trampoline hook injection (Aleph driver = template; per-build VA). 3. FIQ sharing (collides with timer semantics; needs kernel-side demux in closed PE timer code → fragile). 4. Real AIC model (new hw/intc device + keep "aic,1" in KEEP_COMP + DT interrupt props + qemu_irq wiring; prerequisite for faithful touch/GPU/SEP-IRQ; no platform-bus/AIC plumbing exists today; no DT node carries interrupt-parent after parsing). (4.5) bootargs: QEMU pass-through (`xnu.c:364-367`); kernel-consumable args need kernel-side parse sites (open: OSKext.cpp:703, machine_routines.c:798, arm_init.c:409; most closed); machine toggles are separate comma-split properties — mind quoting.

**QEMU-side issues relevant to SpringBoard**: launchd asserts `+65484 … 0x1e` (`serial.log:119,126,133,137`) non-fatal; err 138 SepUpdateTimer + iomfb_bics_daemon (`serial.log:105,146`) — hardware-gated plists; any SB-adjacent service gated on GPU/SEP hardware hits this class; SpringBoard plist only linted (`serial.log:150-154`), no SB process ever appears; ASEProcessing missing (`serial.log:178-179,188-189`) and NOT covered by prep fallback; AppleMobileApNonce NVRAM failures `0x0`/`e00002ca` (`serial.log:23-24,34-35`); no RTC (`serial.log:43`); logd SIGTRAP (`:171`), mediaserverd + UEA-System SIGSEGV (`:176-177`); RPC robustness (blocking host syscalls stall vCPU; abort() kills emulator; SB's IPC/disk churn raises odds; pre-shell freezes plausibly related to driver waitForMatchingService/IOSleep ordering hacks); graphics ceiling (ramfb pull-model text console only; disp0 name-only service; dart-disp0/mapper-disp0 scrubbed; sgx scrubbed → no AGX path; V_DEPTH 16 vs RGB888 inconsistency); latent traps (trampoline x6/x7 slot collision; unvalidated kernel patch VAs; 40-bit-IPS-only walker; no_sdcard commented out `:838-840`).

**Provenance (network verified 2026-12-24)**: `ChefKissInc/Inferno` **is a fork of `TrungNguyen1909/qemu-t8030`** ("iPhone 11 emulated on QEMU"; standalone repo, not itself a fork; 2,206★; archived; license NOASSERTION). Earlier hypothesis of direct Inferno↔Aleph descent **disproven**: alephsecurity/xnu-qemu-arm64 (n66/iOS 12.1, QEMU 4.2.0 base, MIT board code © Jonathan Afek 2019, guest-services © Lev Aronsky 2019, QEMU GPLv2) and qemu-t8030 (t8030/iPhone 11) are **independent lineages**; Inferno descends from the latter. docs/SEP-FEASIBILITY.md correctly treats Inferno as prior art (protocol-level sep-sim.c: A7IOP mailbox transport + AppleKeyStore IPC + ART ASN.1; full SEPROM/SEPOS emulator `hw/arm/apple-silicon/sep.c` ~5,700 lines for t8030; S8000 machine WIP/"boots, doesn't restore, no UI"). 12*86 (origin github.com/itzjigsaw/12-86, 16 commits, MPL-2.0 original code) sits on the **Aleph** branch, adding Linux socket-compat patches (patches/0001, 0002) + bin//docs//aio.sh automation.

**Still unverified (per Kierkegaard)**: exact call path triggering qemu_call(0); rd=disk0 parse site; DB_KPRT definition file; whether AppleWDT attaches and tolerates unmapped MMIO (fresh boot with `-d unimp`); root cause of pre-shell freezes; whether x6/x7 collision has ever bitten; KVM/HVC on Apple-Silicon hosts (out of scope).

### Feynman (touch/input) — COMPLETED (final report 2026-12-24)

Scratch: /tmp/touchres/ (dtparse.py, Inferno sources inf_*.c, mt-spi.c), /tmp/eshard_p{1,2}.html.

**(1) Exact iOS 12.1 multitouch IOKit chain — CONFIRMED from firmware:**
DT (parsed DeviceTree.n66ap.im4p.out, 153 nodes; reg = u64-LE offset from arm-io base 0x200000000, calibrated via uart0=+0x0A0C0000 which QEMU maps successfully, xnu.c:139-160):
- /arm-io/spi2/multi-touch: compatible="multi-touch,n66,2", name/device_type="multi-touch", interrupts=0x8e, interrupt-parent=phandle 0x18 = **gpio node** (gpio,s8000, +0x0F100000; itself interrupts aic phandle 0x10 at +0x0E100000), AAPL,phandle=0x3b, 32-byte reg blob (SPI-child encoding, not MMIO; 0x1388/0x2710 = 5000/10000 µs-style timing [unverified semantics]), rail hooks function-power_ana→ELpd, function-power_ldo→Lump, function-reset→OIPGK, function-enable_cs→OIPG,, calibration multi-touch-calibration=syscfg/MtCl/0x400,zeroes/0x400 + orb-gap/accel/dynamic-accel/force-cal (OrbG/OICo/FDAC/OFC1 — 3D Touch) + prox-calibration (PxCl). **No** auth-required/force-supported/maintain-power props (those are t8030/iOS-18-era).
- Parent spi2: compatible="spi-1,samsung", reg +0x0A088000, size 0x4000 → phys 0x20A088000, IRQ 0xbe. Siblings: spi1→audio-control,cs42l71, spi3→biosensor,mesa. Also: top-level buttons (6 GPIO/IRQ pairs via phandle 0x18), dock,9pin, /product/haptics, display chain (mipi-dsim→lcd,pinot; disp0 adbe0,s8000; scaler0; sgx gpu,s8000), device-mode-only USB nodes.
- Controller identity: no commodity vendor IC named anywhere; Apple-custom "N1" generation, "C1,N66" personality family, Z2Compliant protocol, on-chip FW the driver bootloads. Teardown cross-ref not done [unverified].

Kernel chain (kernelcache strings — prelinked kext Info.plists embedded):
1. **AppleSamsungSPI.kext** — personality AppleSamsungSPIController: IONameMatch="spi-1,samsung", IOProviderClass=AppleARMIODevice; enumerates DT children into **AppleARMSPIDevice** services (same pattern as AppleCS42L71Audio, AppleMesa←biosensor,mesa, AppleARMSPIFlashController←nor-flash,spi).
2. **AppleMultitouchSPI.kext v2110.10** (com.apple.driver.AppleMultitouchSPI; classes AppleMultitouchSPI, AppleMultitouchN1SPI, AppleMultitouchZ2SPI, AppleMultitouchSPIUserClient, MultiTouchPowerChild) + plug-in **AppleMultitouchSPIN66.kext** — personality **AppleMultitouchSPI - C1,N66,2**: IOClass=AppleMultitouchN1SPI, IOProviderClass=AppleARMSPIDevice, **IONameMatch=["multi-touch,n66,2"]**, ForceSupported=true (3D Touch), HIDServiceSupport=true, Z2Compliant=true, mt-merge-personality="C1F5C,2", chip regs fw-execute-addr=0x10003400, cal-dl-addr=0x10009000, prox-cal-addr=0x10009600, fll-mval-addr=0x10003060 (mval 0x17d3), clk32-clock-enable-addr=0x10003518, reset-deassert-delay=0xf, inter-packet-delay-us=0x7d, pressure bounds 1/0x190. Driver wait paths in strings: bootloadTimerFiredHandler(), doomTimerFiredHandler() - Reset Timer Expired, AppleMultitouchZ2SPI::resetDevice(), callPowerFunction … _powerFunction_ana/_powerFunction_mamba returned … — **a stub must satisfy bootload/power-function completion or the driver times out/resets**. Code at prelink addr 0xfffffff005de6ec0, size 0x469c (RE target; tools/ghidra available).
3. **MultitouchHID.plugin** (IOCFPlugInTypes UUID 0516B563-B15B-11DA-96EB-0014519758EF) → **IOHIDFamily** digitizer service (HIDServiceSupport=true).
4. backboardd validates the digitizer and dispatches; SpringBoard/UIKit consume via GSEvent/BackBoard event path [GSEvent specifics = public iOS-internals knowledge, not locally verified; backboardd+SpringBoard confirmed in serial.log 00:01:07/00:01:10, no exit by log end].
5. Secondary watcher: **AppleSPU.kext** AppleSPUControl IONameMatch=["multi-touch","opal"], IOProviderClass=AppleARMIODevice (SPU path; "opal" = another board's controller). AppleSPUButtonDriver consumes button HID usages — relevant for the buttons node later.
6. Negative results (0 hits in n66 kernelcache): AppleMultitouchInterfaceFamily, AppleLSD*, AppleGenericMultitouchDriver, agm-*. IONameMatch-vs-compatible semantics: pattern holds for 5 personalities (IONameMatch ≡ DT compatible); AppleSPUControl matching the node *name* suggests SPI-child services expose compatible while platform services expose name [strongly supported, not fully pinned].

**(2) agm-trusted — what it does and why it does NOT apply:**
eShard P2 (verified quote): "AppleGenericMultitouchDecider::start can use two kernel boot args agm-genuine and agm-trusted to bypass the authenticity check of the hardware. Our hardware being anything but genuine we tried these and we finally got some communication activity. The next was about implementing the minimum amount of communication so that the kernel would finish prob[e]…" → decider authenticity-check bypasses in the **iOS 14/t8030 AppleGenericMultitouchDriver**; eShard's working recipe = boot-args + **minimal SPI command responses in a QEMU device** (not kernel sig-verify bypass).
**Cross-reference (verified): n66ap/iOS 12.1 kernelcache contains zero genericmultitouch/agm-*/multitouch-decoder strings.** 12.1 uses board-specific AppleMultitouchSPIN66/N1SPI instead. 12.1 equivalents of the same idea: (a) satisfy/neutralize the N1SPI bootload + callPowerFunction waits in the stub, and/or (b) **DT surgery in QEMU** — exactly what Inferno does for t8030. The n66 DT node has no auth props to delete, but its function-power_*/reset/enable_cs rail props are the analog of Inferno's nulled function-power_ana.

**(3) QEMU injection options, ranked:**
1. **Port Inferno's mt-spi.c + AppleSPI controller bus model (best).** Proven, complete, migration-safe device. Needs: n66 glue (spi2 @0x20A088000, node arm-io/spi2/multi-touch, IRQ via gpio phandle 0x18 — same shape as t8030's aop-gpio wiring), KEEP_COMP += spi-1,samsung + multi-touch,n66,2, and **protocol adaptation N1/Z2 vs the AGM-generation LL/HBPP packets mt-spi.c speaks** (biggest unknown). License: AGPL-3.0 vs project MPL-2.0 — same copyleft call already flagged for sep-sim (docs/SEP-FEASIBILITY.md:81); reimplementation-from-protocol is the clean alternative.
2. **Fresh minimal MMIO/SPI stub in this fork's style** (xnu_file_mmio_dev.c template): license-clean, but controller + child-service + protocol emulation built from RE of AppleSamsungSPI + AppleMultitouchSPI/SPIN66 (addresses known). More work, same end state.
3. **qemu_call/guest-socket channel or shared-RAM page + guest agent:** viable only as the **host→QEMU event transport** (e.g. mouse over TCP, à la eShard's iproxy/VNC proxy); cannot inject into iOS by itself — backboardd refuses non-digitizer events without an AppleMultitouchDevice service (eShard P2, verified quote), so a kernel-level service is unavoidable for the clean path. Accessibility-device-id override exists but "at the cost of not handling touch events normally" (eShard P2) — degraded fallback.
4. **Pure IOHID/userspace injection, no kernel work:** not viable on iOS 12.1 per the above.
5. **USB host-HID:** dead end (DT USB is device-mode; fork instantiates no USB on this machine).

**(4) QEMU-t8030/Inferno touch — CONFIRMED via GitHub API + raw fetches:**
- ChefKissInc/Inferno (archived, AGPL-3.0), hw/arm/apple-silicon/ contains **mt-spi.c (37,644 B) — "Apple Multi Touch SPI Controller"**: TYPE_APPLE_MT_SPI (parent TYPE_SSI_PERIPHERAL, realized on an **AppleSPI bus**: AppleSPIState/apple_spi_get_bus — a real SPI-controller model this fork lacks), desc "Apple Multitouch HID SPI", full touch state machine (PATH_STAGE_NOT_TRACKING/START_IN_RANGE/HOVER_IN_RANGE/MAKE_TOUCH/TOUCHING/BREAK_TOUCH/LINGER_IN_RANGE/OUT_OF_RANGE, AppleMTSPITouchUpdate + bottom-halves), LL/HBPP packet layer (LL_PACKET_BUSY=0xF8E5179C, HID_PACKET_STATUS_BUSY, "type Multitouch" packets), **IRQ active-low** with VMState save/restore. Also lm-backlight.c, dart-stub.c, sart.c, sep-sim.c, s8000.c + s8000-config.c.inc.
- Wiring (t8030.c:2353-2390, called :2988 — t8030_create_mt_spi): machine spi1 link → qdev_new(TYPE_APPLE_MT_SPI) with display_width/height props → ssi_realize_and_unref on the SPI bus → DT node arm-io/spi1/multi-touch → **DT surgery: apple_dt_set_prop_null("function-power_ana"), apple_dt_del_prop_named("auth-required") (comment: "is deleting auth-required really necessary for iOS 18.5?"), null force-supported, null maintain-power** → connects APPLE_MT_SPI_IRQ gpio-out to the **aop-gpio** controller input at DT interrupts[0].
- **Inferno's s8000.c does NOT wire mt-spi** (touch refs only in t8030.c) — consistent with "S8000: boots, doesn't restore, no UI". **No turnkey S8000 touch exists; the glue is ours to write.**
- kOtusin/QEMU-t8030 ("iPhone 11 emulated on QEMU", branch master-rus-guide, pushed 2025-07-29): same hw/arm/apple-silicon/ file set **including mt-spi.c**, plus xnu_kpf.c/xnu_pf.c (kernel patcher) and lm-backlight.c — sibling/continuation fork with the same touch device; whether its machine wires it: likely [unverified].
- Note: both target the **t8030/iOS 14+ AppleGenericMultitouchDriver** protocol generation; n66ap/iOS 12.1 is AppleMultitouchN1SPI/Z2 — packet-format compatibility is the key RE question.

**(5) Minimal virtual-touchscreen design (Setup-Assistant-level):**
Phase A — service presence: (1) KEEP_COMP += "spi-1,samsung", "multi-touch,n66,2" (side effect: spi1/spi3 controllers re-enable; child compatibles stay ~ — verify controller tolerates inert children [H3]); (2) SPI controller model at 0x20A088000/0x4000 (port Inferno AppleSPI+mt-spi or minimal stub) producing AppleARMSPIDevice IOName multi-touch,n66,2; (3) stub satisfies N1SPI probe: minimal command responses (eShard method) covering fw-execute-addr 0x10003400, cal-dl 0x10009000, prox-cal 0x10009600, fll 0x10003060, clk32 0x10003518, reset-deassert-delay 15, inter-packet-delay 125 µs; answer callPowerFunction (ana/mamba rails) successfully; complete bootload before bootloadTimerFiredHandler/doom timers fire; (4) DT surgery (Inferno pattern): null function-power_ana/function-power_ldo/function-reset/function-enable_cs rail props on the multi-touch node; keep interrupts; (5) IRQ: try no-IRQ first (N1SPI may poll — [H2, unproven]); fallback minimal gpio(+0x0F100000)/aic(+0x0E100000) stub raising line 0x8e (t8030 wires via aop-gpio — same topology as n66's phandle 0x18); (6) verify: guest ioreg shows AppleMultitouchN1SPI + MultitouchHID service; backboardd accepts a digitizer.
Phase B — events: host input (GTK display events, or TCP client via existing guest-socket/TcpTunnel infra — eShard's dual-VNC+iproxy+proxy pattern) → device PATH_STAGE state machine → SPI report reads → digitizer reports with force fields (n66 has 3D Touch: ForceSupported, orb-force-cal). Guest-side injection API once service exists: IOHIDEventCreateDigitizerFingerEvent impersonating the device id (eShard P2) — VNC/accessibility tooling then works like on real devices.
Phase C — Setup Assistant: eShard skip-setup prefs-plist trick (+ activation work). Touch alone doesn't get past first-run setup/activation; graphics (M2) is the other hard prerequisite for *seeing* any of this.
Does SpringBoard hang without touch? No — it launches and stays alive (serial.log: SpringBoard 00:01:10, backboardd 00:01:07, no exits; 0 multitouch mentions). But un-interactive; backboardd refuses injected events without a digitizer service; Setup Assistant needs taps.

**(6) Unverified/open:** (1) N1/Z2 vs AGM packet-format compatibility — whether mt-spi.c's LL/HBPP protocol transfers to iOS 12.1 N1SPI, or needs RE of AppleMultitouchSPI (0xfffffff005de6ec0, 0x469c B) + SPIN66. *Biggest risk.* (2) mt-spi.c host-event input mechanism — no qemu_input/chardev/QMP hooks found in fetched file; state machine exists; input source unresolved. (3) H2/H3 — N1SPI IRQ tolerance without AIC; controller tolerance of inert spi1/spi3 children. (4) eShard QEMU device internals/repo — no repo link captured; check for Part 3 / their fork. (5) kOtusin machine wiring of mt-spi. (6) Physical touch IC (teardown) — DT/kexts indicate Apple-custom N1/C1; no vendor named. (7) GSEvent dispatch details — public knowledge, not locally verified. (8) parser-type/touch-size-id values (prelink IDREF 17/81). (9) multi-touch reg 32-byte blob semantics. (10) Whether N1SPI has any other trust/bootload bypass knob — none found in strings beyond bootload/doom timers; full RE pending.

Sources: local firmware (DTB parsed; kernelcache strings), xnu-qemu-arm64-master/hw/arm/{xnu.c:33-40,67-124,253; xnu_dtb.c/.h; n66_iphone6splus.c:134-139,164-169,187,259-260,357-360,567-576,740-752; guest-services.c:106,158-228; guest-socket.c:102,117; xnu_file_mmio_dev.c; xnu_fb_cfg.c}, logs/serial.log, docs/SEP-FEASIBILITY.md:87-99,101-161, /tmp/eshard_p{1,2}.html, github.com/ChefKissInc/Inferno raw hw/arm/apple-silicon/{mt-spi.c,t8030.c:2353-2390} + dir listing (verified this session), github.com/kOtusin/QEMU-t8030 API metadata + listings (verified this session).

### Popper (GPU/graphics) — COMPLETED (final report 2026-12-24)

Scratch: /tmp/inf_{s8000.c,boot.c,s8000-config.c.inc,tree.json}, /tmp/adp2.c, /tmp/eshard_p{1,2}.html.

**§1 Confirmed facts:**
1.1 Real n66ap DT display/GPU nodes (hexdump/strings this session; offsets cross-checked vs NOTES inventory): /arm-io/disp0 (adbe0,s8000) reg prop len **0x60 → 6 (addr,size) u64 pairs**, windows in 0x2_06xx_xxxx region (0x206000000, 0x206400000, 0x206440000, 0x206480000, 0x2064C0000, …) each 0x10000 — matches Inferno's s8000.c mapping reg[0,2,4,6,8,10]; /arm-io/dart-disp0 + mapper-disp0 (dart,s8000 / iommu-mapper); /arm-io/sgx (gpu,s8000) reg len 0x20 → 2 windows: bases **0x100000000** and **0x1e0000000**; metal-standard=0x100, opengl-standard=0x300; PowerVR-PVS tuning props (gpu-pwr-*/gpu-perf-*); /arm-io/clpc (clpc,s8000, IOClass AppleS8000CLPC, display-carveout-inhibitcache); /arm-io/MIPI_DSI + panel lcd,pinot/pinotnoir (mipi-dsim-1,synopsys), 1080×1920 panel path; /arm-io/display-pmu (display-pmu,chestnut, IOClass AppleChestnutDisplayPMU per kernelcache); i2c0/lm3539 + i2c2/lm3539-1 (backlight,lm3539; backlight,lm3534 child compat); top-level /backlight (use-AAP=1, dual-backlight-controllers=1). SoC internally "S8000" throughout; "PowerVR GT7600" marketing name appears nowhere in firmware (web-unverified).
1.2 iOS 12.1 kernelcache driver stack (strings — verified): **AGXG5P.kext** (com.apple.AGXG5P v128.37): IOClass AGXAcceleratorG5P_C0, IOProviderClass AppleARMIODevice, **IONameMatch gpu,s8000/gpu,s8003**, IOMMatchCategory IOAcceleratorES, IOGLESBundleName AppleMetalGLRenderer, **MetalPluginName AGXMetalA9**; symbols AGXA9Device, AGXAccelerator, AGXFamilyAccelerator, AGX3DChannelGen1, AGXCLChannel, AGXCommandBuffer; + AGXFirmwareKextG5P (firmware handshake via requestFirmwareBinary), AGXCompilerService. **`gpu=` bootarg EXISTS in 12.1**: strings "AGXk: Will%s start driver because you specified gpu=%d" and "gpu=[0|1]: Start/Not start the GPU driver" (eShard: removed in iOS 14 — present here; gpu=0 should make AGX kext decline to start — SINGLE MOST VALUABLE NEW LEVER). Display controller driver **AppleH8ADBE0.kext** (com.apple.driver.AppleH8ADBE0 v140.0), personality AppleADBE0-8970X: IOClass **AppleMobileADBE0**, **IONameMatch adbe0,t7000/adbe0,t7001/adbe0,s8000**, + BacklightMatching on backlight-control=true — the kext that would claim /arm-io/disp0. Framebuffer stack: **IOMobileFramebuffer v166.1.12** (source paths Kernel/AppleCLCD/AppleMobileADBE0.cpp, Kernel/AppleDisplayPipe/AppleDisplayPipe.cpp, AppleH7DisplayPipe.cpp (H7=A11+, not ours), IOMFBColorManagerDriverImpl.cpp), IOMobileGraphicsFamily v331.1.12, IOAcceleratorFamily2 v2.0.0 (deps IOSurface 52.x, AppleM2ScalerCSCDriver), AppleS8000CLPC, **AppleLMBacklight** (IONameMatch backlight,lm3534/lm3539/lp8559, IOProviderClass AppleARMIICDevice), AppleChestnutDisplayPMU. darwin-xnu open source: ZERO AGX/PowerVR/IOMFB code — all closed, kernelcache-only.
1.3 Current QEMU graphics: xnu-ramfb property (:743 validation, :823-827); ramfb_pa in AllocatedData (:357-360) → xnu_define_ramfb_device() + xnu_get_video_bootargs(); geometry xnu_fb_cfg.h:6-12 (RAMFB_SIZE 0x2D4C00, 600×800, V_DEPTH 16, V_LINESIZE 1800); video_boot_args is a field INSIDE xnu_arm64_boot_args (xnu.h:77-113) — same boot-args channel iBoot uses; NO DT display node involvement, NO IOKit device; xnu_ramfb.c (141 lines): gfx_update address_space_rw-copies guest RAM at fb_pa → PIXMAN_LE_r8g8b8 → dpy_gfx_replace_surface/update_full → GTK. **Conclusion: xnu-ramfb = pure host-side mirror of guest RAM; guest has no display IOAccelerator/IOMFB/backlight/panel — sees nothing IOKit-visible.** Board file: no gpu/agx/disp/dsim/clpc model (grep 0).
1.4 QEMU scrubs display/GPU nodes: KEEP_COMP (xnu.c:33-36) 4 entries; everything else compatible→"~"; REM_NAMES/REM_DEV_TYPES (:37-39) scrub backlight name/device_type. Today gpu,s8000 / adbe0,s8000 / clpc,s8000 / lcd,pinot / display-pmu,chestnut / backlight,lm353x NEVER reach the kernel — no kext can match even if QEMU modeled them.
1.5 eShard iOS 14 blog (mined from fetched copies): "emulating the Apple Silicon GPU would be way too complex" → software rendering over Metal-call forwarding (forwarding abandoned: "the road was still very long"). gpu=0 bootarg "was gone in iOS 14" (→ exists on 12.1). QuartzCore (Ghidra): "software rendering would only be called as a fallback if no Metal renderer was available"; confirmed on real jailbroken iPhone by patching QuartzCore: "UI was much slower, and had artifacts on parts which probably directly required Metal"; viable "for anything not using Metal or OpenGL directly (so basically all UIKit apps)". **Caveat**: "even though QuartzCore uses its software renderer, it still has hardcoded reference to a Metal context… our context being null, SpringBoard would just segfault" → fixed by "carefully patching QuartzCore so that it doesn't use a Metal context anymore"; also patched vImage AMX-dependent ops to generic-ARM software versions. IOMFB kext TWO modes: "A raw framebuffer at fixed hardware address… (early display)" and "a more complex API using registers to configure multiple planes and using dma to write surfaces data". Raw mode showed arbitrary ARGB surfaces but "when booting, that framebuffer was never written to by the system"; plane mode "the kernel would set up graphical planes using registers but then nothing happened" until remaining bugs fixed; Apple logo + progress bar from a fork "working on IOMFB support". **DTB spoofing = chip-id substitution**: surfaces GPU-compressed on t8030 but not t8015 → patched QEMU DTB "to pass 8015 as chip-id instead of 8030" → logo appeared (property-level fix, NOT node fabrication). Part 2 SpringBoard unblock: patched com.apple.datamigrator + BackBoardServices wait; SEP-dependent code (MobileKeyBag device-lock, SpringBoardFoundation user-auth, SpringBoard biometric); CommCenter crash loop disabled via launchctl → "a white screen finally showed up! … stable display with SpringBoard working"; screen-off/idle-sleep patched away "in a few places: SpringBoardFoundation, backboardd, FrontBoard and the SpringBoard framework"; "At the time there was no emulated backlight hardware" → patched SpringBoard to keep screen always on; touch injection requires AppleMultitouchDevice IO service to impersonate device id; PreBoard used as minimal backboardd test app; VNC for input.
1.6 Inferno (GitHub API tree + raw fetches — verified): **hw/display/apple_displaypipe_v2.c** (13,299 B): TYPE_APPLE_DISPLAY_PIPE_V2 sysbus device with vram MemoryRegion (:40), scan-out via framebuffer_update_memory_section + framebuffer_update_display (:242-246) — registers+VRAM→GTK, strictly more than xnu-ramfb — constructor adp_v2_from_node(AppleDTNode *node, MemoryRegion *dma_mr, AppleVideoArgs *video_args, uint64_t vram_size) (:326-327). Also apple_displaypipe_v4.c (A12+), apple_scaler.c, apple-gfx-pci.mm/apple-gfx-mmio.mm (relevance unverified). **hw/arm/apple-silicon/s8000.c**: DISPLAY_SIZE 0x854000, DISPLAY_BASE = REGION_50_BASE - DISPLAY_SIZE (:134-135); s8000_display_create() (:1297-1355) builds ADP v2 from REAL DT nodes arm-io/disp0 + arm-io/dart-disp0/mapper-disp0, maps **6 MMIO windows** (armio_base + reg[0,2,4,6,8,10] — confirms disp0 reg = 6 addr/size pairs), wires interrupts prop to AIC, maps VRAM (adp_v2_update_vram_mapping); s8000_create_backlight() uses lm-backlight.h + Apple I2C; references arm-io/i2c0/display-pmu (:789). **boot.c:83-114 KEEP-list PRESERVES** backlight, backlight,lm3539, disp0,t8030, display-pmu,chestnut, lcd,pinot, mipi-dsim-1,synopsys — exactly the nodes our xnu.c scrubs. **No GPU emulation**: tree grep agx/gpu/pvr/powervr matches only virtio-gpu*. Inferno = display pipeline + backlight emulated, GPU absent — consistent with guest-side software rendering (their SpringBoard rendering path not inspected; unknown).

**§2 Strongly-supported conclusions:**
1. Guest currently has ZERO IOKit-visible display; SB absence-from-crashlogs profile consistent with hang in early graphics/BackBoard init; no graceful-degradation path evidenced in 12.1.
2. Real 12.1 stack fully identified: GPU=AGXG5P (gpu,s8000, Metal plugin AGXMetalA9); display controller=AppleH8ADBE0/AppleMobileADBE0 (adbe0,s8000, 6 MMIO windows + DART + 5 AIC IRQs); framebuffer=IOMobileFramebuffer 166.1.12; backlight=LM3539/LM3534 over I2C + Chestnut PMU; CLPC carve-out power. Metal-first (metal-standard=0x100) BUT kernel retains gpu=0 opt-out that 12.1 still honors — single most valuable new lever.
3. Working recipe exists at the exact architecture class: eShard proved software-rendered SpringBoard on iOS 14 with (i) forced QuartzCore fallback + Metal-context-removal patches, (ii) QEMU-side IOMFB device (register planes + DMA), (iii) DTB property fixes. Inferno proves an A9-specific QEMU display device (ADP v2) + backlight + right KEEP-list already exists in an open repo. **Porting Inferno's apple_displaypipe_v2 + s8000_display_create + lm-backlight into the Aleph tree and un-scrubbing the DT is the shortest credible path to "Apple logo → progress bar → SpringBoard first screen".**
4. Full AGX emulation off the critical path: closed-source kext with firmware handshake, PVS command submission, no open AGX emulator found anywhere inspected (Inferno included). Both eShard and Inferno shipped usable UIs without a GPU.
5. Backlight/idle handling can be guest-patched, not emulated (eShard P2) — polish item, not milestone blocker.

**§3 Ranked options:** (1) eShard-style guest software rendering + ported ADP-v2 display device — Effort M (weeks; porting + dyld-cache patching); risks: 12.1 QuartzCore fallback unverified, ADBE0 plane/DMA protocol RE, AGX absence may break IOSurface-backed paths beyond QuartzCore. (2) Minimal fake IOKit display/accelerator stub — M-L; no evidence any 12.1 component accepts a stub provider without RE of match/init; higher risk (kext-land). (3) **DTB un-scrub only (diagnostic) — Effort S; expected outcome: IOMFB/AGX kexts probe real-looking MMIO that doesn't exist → hang/panic; cheap high-information (which kext dies first; crash/hang signature to target); DO BEFORE option 1's port.** (4) Full AGX/GPU emulation — L-XL (years); not recommended. DTB spoofing = property-level fixes (chip-id/compression), secondary.
**Recommended milestone sequence:** (3) un-scrub + gpu=0 diagnostic boot → (1) port Inferno ADP-v2/backlight + QuartzCore software-render patches → logo/progress bar → SpringBoard first screen (activation/Setup-Assistant gating separate workstream).

**§4 Hypotheses:** SB/backboardd hang in early CGS/BackBoard init (no guest trace yet); 12.1 QuartzCore has same SW fallback + hardcoded Metal-context refs as iOS 14 (same code lineage; unverified for 16B92); gpu=0 prevents AGXG5P start AND lets CoreGraphics proceed without IOAccelerator (bootarg semantics verified; downstream unverified); Inferno s8000 machine likely intends same ADP-v2 + software-render path (code exists; their s8000 UI status unverified).

**§5 Unknowns + paths:** (1) 12.1 QuartzCore fallback — extract /System/Library/Caches/dyld* + QuartzCore.framework from root disk; Ghidra-search SW-renderer selection + gpu=0 gating + Metal-context derefs (eShard methodology); blocks option-1 sizing. (2) gpu=0 runtime behavior — boot with gpu=0 (+un-scrubbed DT), capture serial; look for "AGXk: Will not start driver"; cheapest next experiment. (3) ADBE0 register protocol — RE AppleH8ADBE0 (AppleMobileADBE0.cpp:3195 anchors) or diff Inferno apple_displaypipe_v2.c register map vs kext pokes; eShard P1 QEMU-trace technique. (4) DT reg cell encoding re-derivation (low risk; addresses corroborated by NOTES + Inferno 6-window mapping). (5) Inferno rendering path on t8030/s8000 + apple-gfx-pci.mm relevance — one reading session. (6) "PowerVR GT7600" marketing-name confirmation — cosmetic.

**§6 Sources:** local firmware DTB+kernelcache (verified this session); NOTES inventory (cross-checked); hw/arm/xnu.c:33-39,67-125; xnu_fb_cfg.h:6-12; xnu.h:77-113; xnu_ramfb.c:44-63,87; n66_iphone6splus.c:357-360,743,823-827; run-ios12.sh:90,93; eshard.com P1+P2 (local copies); github.com/ChefKissInc/Inferno (API tree + raw s8000.c, boot.c, apple_displaypipe_v2.c — fetched this session). "PowerVR GT7600" = A9(G): ❌ web-unverified. Inferno s8000 UI status / apple-gfx-pci.mm role: ❌ not inspected.

### Noether (external prior-art survey) — COMPLETED (final report 2026-12-24)

Scope: only what main session did NOT already have (eShard P1/P2, Inferno
internals via Wegener, alephsecurity README excluded). All "verified" =
fetched the actual page/file this session. No repo writes; scratch in /tmp.

**§1 Prior art beyond eShard / Inferno / alephsecurity**

1.1 TrungNguyen1909/qemu-t8030 — ORIGINAL t8030 project (Inferno's parent).
Wiki IS accessible (corrects earlier "inaccessible" note). URL
https://github.com/TrungNguyen1909/qemu-t8030 (archived Apr 14 2023 per wiki
banner; 2206★; no README on master — wiki is the only doc).
- wiki/Boot-modes: root-device logic — modes auto/manual/enter_recovery/
  exit_recovery driven by an `auto-boot` nvram variable; auto mode boots
  ramdisk in restore mode with boot-args `-restore rd=md0
  nand-enable-reformat=1 -progress` until restore succeeds, then boots from
  disk; no `rd=` → auto-root disk0s1 if mountable; boot-args containing
  `-restore` make the device identify as a DEV board "to avoid restore
  issues".
- wiki/Project-status (edited Sep 14 2022; checkbox parse 40 done / 15
  incomplete): DONE = kernel boot→userspace, launchd, console shell, iOS 15
  support, S8000 SecureROM Emulation, UART, AIC, NVMe, GPIO, soft/HW I2C,
  Device Tree, DWC2 gadget, USB-over-UNIX, libimobiledevice, DWC3, AES
  accelerator, WDT/reboot, SPMI/RTC, SIO, SPI/PIO, NOR, DMA, GENTER/GEXIT,
  GXF_ABORT, page permission, VMSA_LOCK_EL1, KASLR, PAC sign/auth,
  kernel/userspace + per-boot diversifiers, DART, SART, kernel patchfinder.
  NOT DONE at archive: Framebuffer, Multitouch, SEP, GPU, iOS 14 restore,
  iOS 15+ restore, checkm8, SMC/shutdown, battery, register-lockdown.
  → (a) S8000 work existed in the original lineage (SecureROM emulation
  checked); (b) "qemu-t8030 boots to SpringBoard" claim (HN/NixOS,
  secondhand) post-dates this wiki state — SpringBoard came via Inferno-era
  FB/MT/SEP work, not the archived original.
- wiki/USB-and-Restore: USB-over-TCP on unix socket /tmp/usbqemu; companion
  Linux VM runs `-device usb-ehci + usb-tcp-remote`; companion VM must start
  BEFORE the iOS VM; restore driven from companion.
- wiki/Bringing-up-the-emulator: tools = TrungNguyen1909/qemu-t8030-tools +
  pyasn1 + jtool2 + lzfse; `configure --target-list=aarch64-softmmu,
  x86_64-softmmu --disable-capstone --enable-lzfse`; macOS needed for prep.
- wiki pages: Home, Adding-binaries-to-the-restored-system, Boot-modes,
  Bringing-up-the-emulator, Fuzzing, Project-status, Some-screenshots,
  USB-and-Restore.

1.2 TrungNguyen1909/qemu-t8030-tools — restore toolchain (STILL ALIVE;
successor repo dead). https://github.com/TrungNguyen1909/qemu-t8030-tools
(25★, master, pushed 2022-05-19). Tree verified: bootstrap_scripts/ =
create_apticket.py, ticket.shsh2, create_trustcache.py, dump_trustcache.py,
asn1dtredecode.py, asn1kerneldecode.py, asn1rdskdecode.py,
asn1trustcachedecode.py, decompress_lzfse.py, decompress_lzss.py;
libimobiledevice_patches/ = idevicerestore.patch, usbmuxd.patch.
Demonstrates: complete artifact set for fake AP tickets + trustcache creation
+ IPSW component decoding + patched idevicerestore/usbmuxd for emulated-
device restore. Most reusable if 12*86 ever needs a restore/ticket path —
ChefKiss equivalents (QEMUAppleSiliconTools) are now 404.

1.3 kOtusin/QEMU-t8030 — NOT independent: docs-only fork of Inferno with a
full Russian restore→SpringBoard runbook. https://github.com/kOtusin/
QEMU-t8030 (1★; parent = ChefKissInc/Inferno verified via API; default branch
= `master-rus-guide` — solves earlier raw-404 mystery; unique commits = 6-7
markdown files, no code). Files verified (raw fetch on master-rus-guide):
README.md, host_setup.md, emulator_file_setup.md, companion_vm_Setup.md,
running_and_restoring.md, fs_patches.md (+possible_problems.md linked).
Runbook demonstrates (all verified text):
- Build from ChefKissInc/QEMUAppleSilicon (now = Inferno) with --enable-lzfse
  --enable-slirp --enable-capstone --enable-nettle --enable-virtfs etc.
- Disk layout: nvme.1 16G (nsid=1 nstype=1, root), nvme.2 8M (nstype=2),
  nvme.3 128K (nstype=3), nvme.4 8K (nstype=4), nvram 8K via `-device
  apple-nvram` (nsid=5), nvme.6 4K (nsid=6), nvme.7 1M (nsid=7 nstype=8),
  nvme.8 3M, plus sep_nvram 2K + sep_ssc 128K as `-drive if=pflash`.
- Firmware: iOS 14.0b5 (18A5351d, iPhone11,8/12,1) IPSW from
  updates.cdn-apple.com.
- Run line: `-M t8030,trustcache=…dmg.trustcache,ticket=root_ticket.der,
  sep-fw=sep-firmware.n104.RELEASE.new.img4,sep-rom=AppleSEPROM-Cebu-B1,
  kaslr-off=true` + boot-args `tlto_us=-1 mtxspin=-1 agm-genuine=1
  agm-authentic=1 agm-trusted=1 serial=3 launchd_unsecure_cache=1 wdt=-1` +
  `-smp 7 -m 4G` + `-initrd …038-44135-124.dmg` for first (restore) boot.
  → Confirms current Inferno SEP story is real fw images (sep-fw/sep-rom
  machine opts), and the exact boot-arg set (matches eShard agm-* multitouch
  spoofing; mtxspin/tlto_us/wdt are documented XNU args — see 1.9).
- Restore flow: companion VM (USB via unix socket/TCP) runs `idevicerestore
  --erase --restore-mode -i 0x1122334455667788 …ipsw -T root_ticket.der`;
  after first-stage restore you must kill the iOS VM, then on macOS: hdiutil
  attach CRawDiskImage, diskutil enableownership, mount -urw, run PatchDYLD.sh
  on the dyld shared cache, and disable services in the
  /System/Library/xpc/launchd.plist cache: com.apple.voicemail.vmd,
  com.apple.CommCenter, com.apple.locationd (<key>Disabled</key><true/>);
  reboot with launchd_unsecure_cache=1 → "экран начальной настройки"
  (initial-setup screen) = SpringBoard reached. Without the fs patch → panic.
- Demonstrates: a complete documented restore → SpringBoard/setup-screen
  pipeline on Inferno, and the service-disable pattern for missing hardware
  (baseband/location/voicemail) — the exact category of patches 12*86 needs
  to keep SpringBoard alive without baseband/GPU/SEP.
- ⚠️ Its links to ChefKissInc/QEMUAppleSiliconTools/raw/... (create_apticket.
  py, ticket.shsh2, PatchDYLD.sh) are now 404 (verified) — repo deleted/
  private; equivalents survive only in 1.2, and PatchDYLD.sh is currently
  unobtainable.

1.4 KpwnZ/d22-qemu — iPhone X (D22AP/D221AP, A11/T8015) QEMU port,
kernel-level only, stalled. https://github.com/KpwnZ/d22-qemu (45★, last
push 2024-03-19, not archived, not a fork; base = QEMU 6.2-rc4). Files
verified (hw/arm/): t8015-idevice.c, xnu.c, xnudt.c, xnumem.c, apple-aic.c
(+ standard QEMU tree; README.rst stock QEMU — no project README). Commit
history verified (40): "D22AP/D221AP support" (2022-05-01) → macho/load-cmd
handling, dtre dynamic patching, DT preprocess, "add xnu ram framebuffer
option" (2023-03), "feat: load trustcache", "feat: load nvram from file"
(2024-03), apple-aic basic impl, uart0→AIC, "xnu/display: init xnu boot
display for d22 device", "fix: set bootargs" (final, 2024-03-19).
Demonstrates: alternative boot path — XNU loaded directly inside QEMU (in-QEMU
XNU loader + DT builder + trustcache load + RAM framebuffer) for an A11
device. No SEP, no multitouch, no evidence of iOS userspace/SpringBoard.
Relevance: reference only (trustcache-loading + ramfb patterns); uses same
T8015 family whose chip-ID quirk samhenrigold documents (1.6).

1.5 vphone-linux + vphone-windows — most advanced public "iOS in QEMU with
working display" (but on Apple's virtual platform, iOS 26/27). URLs
https://github.com/YahiaAngelo/vphone-linux (577★, pushed 2026-12-23) and
https://github.com/atomsprout/vphone-windows (2543★, pushed 2026-12-24) —
both READMEs verified.
- vphone-linux: runs vphone-cli's virtual iPhone (Lakr233; iOS on Apple's
  `vresearch101` platform used by Private Cloud Compute research VMs) on
  Linux x86-64. Stack: QEMU fork of ChefKissInc/QEMUAppleSilicon with
  `-M vresearch101` + `apple-gxf` CPU (GXF/SPRR for SPTM/TXM), TCG (or KVM on
  Apple Silicon); models the SEP coprocessor, GIC wiring, USB touchscreen,
  vsock, and a paravirtual GPU MMIO device; reims-vgpu (steelbrain)
  implements Apple's ParavirtualizedGraphics protocol host-side; metal2vulkan
  translates guest Metal→Vulkan. Shown: iOS 27.1 on Linux with NVIDIA GPU.
  Can create the VM bundle on Linux with no Mac.
- vphone-windows: native Windows port; QEMU TCG arm64→x86-64 (qemu-vphone
  fork); GPU chain apple-gfx → reims-vgpu → metal2vulkan → Vulkan; SDL3
  window; USB touch + keyboard; boots to lock screen in ~1 min, then home
  screen/Settings/Safari/weather/widgets/video; virtio sound; emulated
  battery; iOS 27.0.1 (iPhone17,3) + iPhone Duo (27.1) + iPad mini; "0.5.66,
  early proof of feasibility".
- Demonstrates/caveats for 12*86: proves a full iOS display+touch pipeline
  can run inside QEMU and that SEP can be modeled in-QEMU — but the graphics
  path is ParavirtualizedGraphics (a Virtualization.framework-era feature
  that did not exist for iOS 12); for 12*86 the applicable path remains
  eShard/Inferno QuartzCore software rendering. The SEP-model +
  USB-touchscreen + guest-services patterns and "create VM bundle without Mac"
  tooling are transferable. Not device-tree emulation of real hardware —
  different architecture class.

1.6 samhenrigold/qemu-ios (+ LightTouchMac) — legacy Apple devices boot to
home screen with touch, display, buttons, audio, Wi-Fi, USB, fake cellular,
GL — deepest public "SpringBoard-on-emulated-Apple-hardware" precedent.
https://github.com/samhenrigold/qemu-ios (94★, branch main, pushed 2026-11-29,
active, not a fork; license NOASSERTION; README self-discloses "Built with
use from agentic coding products" — weigh accordingly).
- README verified: machines iPod-Touch-1G (n45ap/S5L8900), iPhone-2G (m68ap),
  iPod-Touch (n72ap/S5L8720), n18, n88 (iPhone 3GS), iPod-Touch-4G
  (n81ap/A4), iPhone-4 (n90ap/A4), iPhone-5 (n42ap/A6/S5L8950), ipad1
  (k48ap/A4) — "emulates … well enough to run their stock firmware: from the
  boot ROM or a kernel bundle to the home screen, with touch, buttons,
  display, audio, Wi-Fi, USB (usbmux/AFC through libimobiledevice),
  persistent storage, a fake cellular network on the iPhones, and OpenGL ES
  through a host GL bridge". Firmware catalog:
  LightTouchMac/Resources/firmware-catalog.json. Shared infra:
  hw/arm/gles-host*.c (host GL executor), hw/arm/guest-services.c /
  guest-gles.c / guest-pasteboard.c / guest-package.c (guest-service
  hypercalls), hw/arm/ipod-agent.c (typed guest RPC), hw/misc/ios_baseband*.c
  (baseband model), docs/tcp-usb-protocol.md (usbmuxd-fork wire contract,
  branch idle-poll). Guest helpers contrib/it-*: it-agent, it-gles (MBX GL
  shim), it-boot, it-pasteboard, it-media, it-keybag, it-seal;
  contrib/gles-public = one OpenGLES.framework replacement for every 2.x–5.x
  firmware; AppSync interposer dylib.
- docs/research/web-sgx.md verified: deep RE of the iOS 3.2 (iPad1,1 7B367)
  GPU stack from decrypted firmware: kext com.apple.IMGSGX535 v38.10
  (personality IMGSGX535-H2: IOClass=SGXDriver, IONameMatch=sgx,s5l8920x,
  IOMatchCategory=IOAcceleratorES, IOGLESBundleName/IOGPUBlitBundleName);
  com.apple.iokit.IOMobileGraphicsFamily provides IOMobileFramebuffer +
  IOMobileFramebufferUserClient + the IOAcceleratorES class name; siblings
  present: com.apple.iokit.IOSurface, com.apple.driver.AppleCLCD (match
  clcd,s5l8930x), com.apple.driver.AppleDisplayPipe, AppleM2ScalerCSC,
  AppleRGBOUT; DT sgx node layout; kext tunables (GART*, clock-gating).
  Status note: "superseded by contrib/ipad1-gles/README.md (GLI shim; no SGX
  model)".
- Demonstrates for 12*86: (a) the IOMFB/IOSurface/DisplayPipe family lineage
  is documented from actual firmware — corroborates the adbe0→IOMFB→displaypipe
  path 12*86 must satisfy (though pre-Metal SGX-era; iOS 12's AGX family is
  closed, see §2); (b) guest-service hypercalls + framework-replacement dylibs
  (gles-public) + keybag/seal helpers are a complete public pattern for "make
  SpringBoard render and accept input without modeling the GPU"; (c) the fake-
  baseband model is prior art for 12*86's missing-baseband problem. iPhone 5
  (n42ap, A6) is the closest machine to the A7/A9 era in this lineage.

1.7 devos50/qemu-ios — the original legacy-iOS QEMU emulator.
https://github.com/devos50/qemu-ios (1296★, default branch ipod_touch_2g —
README 404s on master; README on that branch verified): iPod touch 1G/2G
only, with hardware schematic image and technical blog posts
(devos50.github.io/blog/2022/ipod-touch-qemu/, …-pt2/, RUNNING.md on branch).
Secondhand (via samhenrigold docs + checkpoint): boots SpringBoard with
software rendering (LK_ENABLE_MBX2D=0). Demonstrates: first public iOS-in-QEMU
SpringBoard precedent (old iOS, dumb framebuffer).

1.8 checkra1n/PongoOS — "KPF" is real (resolves open question), and contains
an S8000-specific patch. https://github.com/checkra1n/PongoOS (2806★, branch
master; checkra1n/checkra1n = 404 confirmed — main CLI repo gone/renamed; org
still has PongoOS, pongoModules, toolchain, SDK). Files verified:
checkra1n/kpf/main.c, checkra1n/kpf/shellcode.S, checkra1n/kpf/not_strip.txt
(_module_entry, _module_name, _exported_symbols), checkra1n/kpf-test/main.c
(Mach-O-parsing test harness). MIT-style license header.
- kpf/main.c demonstrates: runtime kernel-text patching with NOP 0xd503201f /
  RET 0xd65f03c0, a dyld hook, offsetof_p_flags; APFS privcheck/keygen patches
  logging "KPF: Preparing keygen" and "AESs8000 patch, more sigh" → "KPF:
  Gatekeeping 0x3e8" — i.e. an S8000 (iPhone 6s) instruction-pattern patch
  (cmp 0x711f3c3f-family → mov w0,#0 + ret) in the AES/keybag gatekeeping
  path, from the checkra1n era (which covered iOS 12–13 on A9 devices).
- kpf/shellcode.S demonstrates: classic checkra1n AMFI bypass: amfi_execve_hook
  rewrites cs_flags — sets CS_PLATFORM_BINARY (0x04000000), keeps
  CS_VALID|CS_ADHOC|CS_GET_TASK_ALLOW|CS_INSTALLER, clears
  CS_HARD|CS_KILL|CS_CHECK_EXPIRATION|CS_RESTRICT|CS_ENFORCEMENT|CS_REQUIRE_LV
  ("you can't kill me"), plus mpo_cred_label_update_execve_t hook, setuid
  patch, sandbox shellcode (denies .fsevent), _dyld_hook_shellcode.
- Relevance to 12*86: real hardware (checkm8, A7–A11), not QEMU — no code
  port. But: (a) conceptual ancestor of Inferno's kernel_patches.c (TrungNguyen
  wiki lists "kernel patchfinder" as done); (b) the S8000 AES/keygen patch +
  AMFI cs_flags pattern is authoritative iOS-12-era A9 RE of exactly the
  code-signing/keybag walls 12*86 hits — a reference for which checks to
  neutralize, complementing alephsecurity's CoreTrust bypass; (c) KPF's module
  model (not_strip.txt symbols) shows how patch sets were packaged per-OS-
  version.

1.9 hack-different/apple-knowledge — machine-readable Apple hardware DB;
contains a fully decoded iPhone 6s Plus device tree.
https://github.com/hack-different/apple-knowledge (1453★, MIT, pushed
2026-12-23, very active; 1273 files; site/Jekyll repo).
- _data/devices/iPhone8,2.yaml verified (this is the 6s Plus): decoded DT —
  model iPhone8,2, target-type N66m, compatible N66mAP / iPhone8,2 / AppleARM;
  aic,1 (aic-version 2); spi-1,samsung buses with function-spi_cs0;
  multi-touch,n66,2 + multi-touch-calibration syscfg/MtCl/0x400; adbe0,s8000 →
  disp0; dart,s8000 + dart,s5l8960x; display-pmu,chestnut; backlight,lm3539
  parent with reg-lm3534/compatible-lm3534: backlight,lm3534 child,
  dual-backlight-controllers: 1, use-AAB-architecture: 1, use-AAP: 1;
  display-eeprom(-data); baseband,n41 node with full function-bb_* GPIO set;
  charger,n88; dock,9pin; buttons node (hold/menu/voldown/volup/ringerab);
  product node: product-name iPhone 6s Plus, wifi-chipset '4350',
  baseband-chipset mav13, graphics-featureset-class APPLE3,
  graphics-featureset-fallbacks APPLE3v1:APPLE2:APPLE1:GLES2,0,
  single-stage-boot: 0, allow-32bit-apps: 1, camera/facetime/maps children;
  fstab volumes (xART/System/preboot/Data/Baseband-Data/Update/Hardware) and
  OS environments: recovery-environment, diagnostics-environment,
  darwinos-ramdisk-environment with properties no-sepfw-load-at-boot,
  amfi-allows-trust-cache-load: 1, no-protected-data-access,
  use-recovery-securityd, disable-accessory-firmware.
- _data/cores.yaml verified: chip-id 0x8000 = s8000 = A9; boards 0x02 iPhone
  SE (iPhone8,4/N69uAP), 0x04 iPhone 6s (iPhone8,1/N71AP), 0x06 iPhone 6s
  Plus (iPhone8,2/N66AP), 0x10/0x12 iPad5 (J71sAP/J72sAP); 0x8001 = s8001 =
  A9X; rev 0x01: security_epoch 1, iBoot-2234.0.0.3.3, sha1.
- _data/boot_args.yaml verified: DB of XNU boot-args including mtxspin,
  tlto_us, wdt, launchdsuffix, -disable_aslr (descriptions empty, but keys
  confirm the Inferno/eShard boot-args are real XNU args).
- _data/coprocessor.yaml verified (head): core_entitlements incl.
  kAMAuthInstallEntitlementBbActivationBypassEnable, BbJtag/Upload/EraseAll/
  Calibration/FactoryDebug/Provisioning, FDR allow-unsealed/incomplete/
  claim-failure; provisioning key list (MEID/IMEI/IMEI2/EID/ICCID) —
  activation/baseband auth-install RE database.
- Also verified present: _data/certificates/apple/S8000-TssLive-RevA-DataCenter.
  der (S8000-specific TSS/attestation cert), sik-*.der chains,
  symbols/libGPUSupportMercury.txt, device yamls for iPhone7,1/7,2/8,1/8,2/
  8,4/9,1–9,4 (A9/A10 era).
- Demonstrates for 12*86: independent, actively-maintained corroboration of
  every n66ap identity fact in the local DTB (multi-touch,n66,2 / adbe0,s8000
  / lm3534+lm3539 / chestnut / dart,s8000), plus the graphics-featureset
  fallback chain SpringBoard's UI stack consults, the OSE (recovery/
  diagnostics/ramdisk) property semantics behind "DIAGNOSTICS MODE ENABLED,
  SKIP INIT"-style behavior, and S8000 cert material. High-value reference
  data, MIT-licensed.

1.10 mwpcheung/AppleSEPFirmware — SEP RE corpus, no S8000 firmware (verified
earlier; summary). https://github.com/mwpcheung/AppleSEPFirmware (62★, pushed
2020-03-31, no license). Contents verified: 17E255/, SEP_firmware_14G60
iPhone5S.zip (A7/iPhone 5S, iOS 10.2 dump), seputil (IOKit SEP CLI), USENIX
Sec '16 Mandt paper ("Demystifying the Secure Enclave Processor"), sik.md
(Chinese: 3 local ECDSA root-CA derivation schemes — system-version+chip /
SEP-chip-type / SEP-embedded-private-key — + countermeasures). README: SEP =
armv7 coprocessor w/ own OS; kernel↔SEP via ipc_xxx + AppleKeyStore; sks=
ECDSA sign/attest; class-shared key encrypted with AES-GID-as-CA.
Demonstrates: SEP/keybag RE methodology and the Mandt paper — not needed on
the consumer-patch path 12*86 follows (eShard), and contains zero S8000
material.

1.11 tiann/iDroid — native (not QEMU) iOS userspace; patterns only (verified
earlier). https://github.com/tiann/iDroid (20,126★, GPL-3.0, pushed
2026-12-24). "Run unmodified iOS natively on Android… no CPU emulation":
ikernel stands in for XNU; up to Home Screen; iOS 27.2 demo. From
docs/development.md (code-search verified): launchd loads jobs only from the
/System/Library/xpc/launchd.plist cache; fwprep; --device-model rewrites
hw.machine/product/IOKit model/compatible/sub-product-type/fdr-product-type +
MobileGestalt cache invalidation; SBDontLockEver; SBAlwaysRenderSystem
ApertureFillOnGPU. Relevance: same-ISA trick — not portable to x86 QEMU — but
the launchd-cache-only job loading (independently confirmed by kOtusin's 1.3
runbook) and device-identity rewriting are directly informative for
SpringBoard-on-12*86.

1.12 Other search hits (repo-API metadata only, not deep-fetched):
- Real-hardware N66AP ports (not emulation, but confirm active n66ap RE):
  Peterdobby/6sp-iOS-16 (14★, "iOS 16.7.16 for iPhone 6s Plus (N66AP)"),
  drift0x/plusra1n (10★, "Tethered iOS 16.1 port for iPhone 6s Plus (N66AP)
  with working Wi-Fi, SEP, Touch").
- Inferno wrappers/ports (low signal): MakrSas/Inferno-iOS (173★, iPhone 11
  iOS 14 as an app on real iPhone), flyingsquirrel0419/VirtualPhone (1★),
  AhmetBaki2131/a05m-ios-qemu (Inferno on Galaxy A05), ZitXCheat1/IOSEmulator
  + inferno-ios-recovery-tracing, Legasitech/ios-emulator-linux,
  MarbleLabs1/IOS-emulator (Go/React VM dashboard), Sype0/qemu-ios-termux
  (devos50 on Termux), hmascs/hackios-android, spianmo/VirtualAndroid-iOS
  (Android-in-iOS, unrelated).
- App-level (not system) emulation: c12n/nexttouch ("Run iOS 8, 9 and 10 —
  Rust emulator built on LightTouch"), samhenrigold/LightTouchMac (437★, macOS
  host app for 1.6), Yuki-1018/ClassicTouch, Akatsubaki-Emu.
- "toos": not found in any search — dead end (see §6).

**§2 iPhone 6s Plus / n66ap hardware identity (verified sources)**

- SoC: A9 = S8000, chip-id 0x8000; boards N66AP (6s Plus), N71AP (6s), N69uAP
  (SE); marking APL1022; rev0 iBoot-2234.0.0.3.3, security_epoch 1 —
  apple-knowledge cores.yaml (verified); iFixit teardown 48171 "Apple A9
  APL1022 SoC" (verified).
- GPU: PowerVR GT7600, PowerVR Series7XT — Wikipedia Apple A9 article
  (verified via grep). iFixit teardown does NOT name the GPU — so GT7600 rests
  on the Wikipedia source alone. DT is vendor-neutral: gpu,s8000 (local DTB).
  No open-source AGX/GT7600 driver or RE writeup exists — the only public
  GPU-stack RE is the pre-Metal SGX535/IMG kext era (1.6 web-sgx.md).
- GPU featureset (what the OS consults): graphics-featureset-class APPLE3,
  graphics-featureset-fallbacks APPLE3v1:APPLE2:APPLE1:GLES2,0 — apple-
  knowledge iPhone8,2.yaml product node (verified) — relevant to how
  SpringBoard/CoreAnimation pick render paths.
- Display controller: adbe0,s8000 → disp0, behind dart,s8000/dart,s5l8960x
  IOMMUs; display-pmu,chestnut; display-eeprom(-data) — apple-knowledge
  iPhone8,2.yaml + local DeviceTree.n66ap.im4p.out — independent corroboration.
- Display driver family (OS side): IOMFB = com.apple.iokit.IOMobileGraphicsFamily
  providing IOMobileFramebuffer / IOMobileFramebufferUserClient, class
  IOAcceleratorES; siblings com.apple.iokit.IOSurface, AppleCLCD,
  AppleDisplayPipe, AppleM2ScalerCSC, AppleRGBOUT (documented for iOS 3.2/A4;
  family lineage continues into iOS 12; Inferno models apple_displaypipe_v2
  for S8000) — samhenrigold web-sgx.md (verified); Inferno displaypipe
  (verified earlier); Inferno issue #207: S8000 DART needed "for components
  like the display".
- Backlight: backlight,lm3539 parent + backlight,lm3534 child,
  dual-backlight-controllers: 1, use-AAB-architecture: 1, use-AAP: 1, nits↔mA
  calibration tables — apple-knowledge iPhone8,2.yaml + local DTB; Inferno has
  lm-backlight.c.
- Touch: multi-touch,n66,2 on spi-1,samsung SPI bus (function-spi_cs0),
  calibration syscfg/MtCl/0x400 → touch IC hangs off SPI (matches Inferno's
  SSIPeripheral mt-spi.c and eShard's agm-* spoofing) — apple-knowledge
  iPhone8,2.yaml + local DTB. Vendor part number of the touch IC: UNVERIFIED —
  iFixit teardown chip list does not include a touchscreen controller (inside
  the display assembly; not separately identified).
- Baseband/Wi-Fi: DT baseband,n41, baseband-chipset mav13, wifi-chipset '4350'.
  iFixit (Qualcomm variant): Qualcomm MDM9635M Cat.6 modem + PMD9635 PMIC, USI
  339S00043 Wi-Fi module, NXP 66V10 NFC — discrepancy noted: DT compatible
  says n41 while torn-down unit is Qualcomm MDM9635M (Intel/Qualcomm variant
  split; unresolved, low impact for SpringBoard).
- Other board chips (iFixit 48171): SK Hynix H9HKNNNBTUMUMR-NLH 2GB LPDDR4;
  SK Hynix H23QDG8UD1ACS 16GB NAND; Apple/Dialog 338S00122 PMIC; Apple/Cirrus
  338S00105 audio; Skyworks SKY77357/SKY77812, TriQuint TQF6405, Avago AFEM-
  8030, Qualcomm QFE1100 PAs; likely InvenSense 6-axis IMU.
- AIC: aic,1, aic-version: 2 — apple-knowledge iPhone8,2.yaml; Inferno
  apple_aic + d22-qemu apple-aic.c.

**§3 iOS 12-specific emulation attempts**

- alephsecurity/xnu-qemu-arm64 (iOS 12.1, n66ap) remains the ONLY known
  iOS-12-in-QEMU effort. Nothing else surfaced across repo searches (qemu
  t8030, ios qemu emulator, s8000 qemu, n66ap) or the wiki/blog landscape.
- Adjacent iOS-12-era A9 RE (real hardware, not emulation): checkra1n/PongoOS
  KPF with its S8000 AES/keygen patch and AMFI cs_flags bypass (1.8) — same OS
  version, same chip, different substrate.
- Coverage map of everything else: iOS ≤5.x-era system emulation =
  devos50/samhenrigold (1.6/1.7, up to iPhone 5/A6); app-level iOS 8–10 =
  nexttouch/LightTouch (1.12); iOS 14/15 = TrungNguyen→Inferno (1.1–1.3);
  iOS 26/27 = vphone family (1.5) + iDroid native (1.11); iOS 16 = real-
  hardware N66AP ports (1.12). Gap confirmed: no public system-level iOS 8–13
  emulation beyond alephsecurity.

**§5 Most reusable findings — ranked for the SpringBoard milestone**

1. Inferno restore→setup-screen runbook (kOtusin guides, 1.3) — the service-
   disable pattern for missing hardware (disable com.apple.voicemail.vmd,
   com.apple.CommCenter, com.apple.locationd in the
   /System/Library/xpc/launchd.plist cache), the launchd_unsecure_cache=1
   requirement after dyld-cache patching, and the confirmed current boot-arg
   set (agm-genuine/authentic/trusted=1, mtxspin=-1, tlto_us=-1, wdt=-1,
   serial=3). Closest public template for "keep SpringBoard alive on a guest
   with no baseband/location/GPU".
2. TrungNguyen1909/qemu-t8030-tools (1.2) — create_apticket.py, ticket.shsh2,
   create_trustcache.py, dump_trustcache.py, ASN.1 decoders (DTRE/kernel/RDSK/
   trustcache), idevicerestore.patch, usbmuxd.patch. Only surviving copy of
   the restore-toolchain (ChefKiss's is dead). Needed if 12*86 ever requires
   ticket/trustcache/restore work. PatchDYLD.sh itself is lost — would need
   reimplementation (dyld-cache patching already done differently in 12*86 per
   eShard ASLR-off).
3. samhenrigold/qemu-ios (1.6) — most complete public pattern for
   SpringBoard-visible, touch-accepting emulation without a GPU model:
   guest-service hypercalls (guest-services.c), OpenGLES.framework replacement
   dylib (gles-public), it-keybag/it-seal helpers, fake baseband
   (ios_baseband*.c), usbmux-over-TCP contract; plus web-sgx.md's firmware-RE
   methodology for the IOMFB/IOSurface/DisplayPipe family. Pre-Metal iOS only,
   but the architecture patterns map onto 12*86's QuartzCore-software-render
   path.
4. checkra1n/PongoOS KPF (1.8) — S8000-specific AES/keygen patch + AMFI
   cs_flags bypass shellcode + dyld hook: authoritative iOS-12-era A9 RE of
   the code-signing/keybag walls; use as a checklist of what to neutralize
   alongside alephsecurity's CoreTrust bypass (different substrate: real HW vs
   QEMU).
5. hack-different/apple-knowledge (1.9) — MIT-licensed reference data: decoded
   iPhone8,2 (N66mAP) device tree (corroborates every local DTB fact), S8000
   board/chip-id table, graphics-featureset-fallbacks APPLE3v1:APPLE2:APPLE1:
   GLES2,0, OSE recovery/diagnostics property semantics (no-sepfw-load-at-
   boot, amfi-allows-trust-cache-load), boot_args.yaml, S8000-TssLive cert,
   activation entitlements. Direct feed for DT/identity-spoofing correctness.
6. TrungNguyen wiki Boot-modes + USB-and-Restore (1.1) — auto-boot nvram
   semantics, restore boot-args (-restore rd=md0 nand-enable-reformat=1
   -progress), DEV-board identification, disk0s1 auto-root, companion-VM-first
   USB-over-socket rule — design vocabulary for any future restore/activation.
7. vphone-linux/windows (1.5) — proof that SEP modeling + USB touchscreen + a
   full host-rendered display pipeline run inside QEMU for a modern iOS guest;
   the SEP-in-QEMU and touch-injection patterns transfer; the PV-GPU
   (ParavirtualizedGraphics/metal2vulkan) half does not (postdates iOS 12).
8. KpwnZ/d22-qemu (1.4) — in-QEMU XNU loader (xnu.c/xnudt.c/xnumem.c),
   trustcache-from-file, nvram-from-file, RAM-framebuffer boot-display init for
   an A11 device — reference for boot-path tricks; kernel-level only, stalled
   2024-03.
9. mwpcheung/AppleSEPFirmware + Mandt paper (1.10) — only if real SEP/keybag
   semantics ever become necessary; the consumer-patch path (eShard, main has)
   obviates it today. No S8000 fw inside.

**§6 Dead ends / debunked / unverifiable**

- kOtusin/QEMU-t8030 is not prior art as an implementation — docs-only fork of
  Inferno (parent verified); its value is the runbook text, not code. The
  earlier "raw 404" was a branch-name issue (master-rus-guide).
- TrungNguyen wiki IS accessible (corrects prior "wiki inaccessible via API"
  note — plain HTML fetch works, 8 pages). But the repo has no README, and at
  archive time (Apr 14 2023) the wiki shows Framebuffer/Multitouch/SEP/GPU
  incomplete — so "qemu-t8030 booted to SpringBoard" is a secondhand claim
  about a later/Inferno-era state (HN/NixOS), not confirmed by the archived
  repo's own docs.
- checkra1n/checkra1n = 404 (confirmed). "KPF" resolved: real directory
  checkra1n/PongoOS/checkra1n/kpf/ (main.c, shellcode.S, not_strip.txt,
  kpf-test) — but real-hardware checkm8 tooling, not QEMU, and the expanded
  acronym is not spelled out in the sources.
- ChefKissInc/QEMUAppleSilicon no longer exists as a name — redirects (repo
  628071211) to ChefKissInc/Inferno; ChefKissInc/QEMUAppleSiliconTools =
  404/deleted, so the kOtusin guide's create_apticket.py/ticket.shsh2/
  PatchDYLD.sh raw links are dead. Equivalents survive in TrungNguyen's tools
  repo except PatchDYLD.sh (no surviving copy found).
- git.chefkiss.dev/AppleHax/Inferno (canonical successor): Cloudflare "Just a
  moment" challenge, HTTP 403 — could not access; wayback not attempted.
- eShard part 3+ does not exist — blog index (verified) lists only part1 +
  part2. (Closes the original mission's question.)
- PowerVR GT7600: single verified source (Wikipedia A9 article grep); iFixit
  teardown never names the GPU; no primary Apple doc found; DT is
  vendor-neutral (gpu,s8000). Treat as well-established but singly-sourced.
- Touch IC vendor part number: unverified. Solid facts are only the DT
  compatibles (multi-touch,n66,2 on spi-1,samsung); iFixit's chip list doesn't
  identify a touchscreen controller.
- Baseband identity conflict (unresolved): DT baseband,n41 / baseband-chipset
  mav13 (apple-knowledge) vs iFixit-torn-down unit = Qualcomm MDM9635M.
  Likely Intel/Qualcomm variant split; not chased.
- "toos": not found in any search (repo search, wiki, blog indexes) —
  unidentifiable from available evidence.
- No public AGX/GT7600 RE exists — the only public Apple-GPU-stack RE is the
  SGX535/IMG-kext era (1.6); iOS 12's AGX family is closed, and no one has
  publicly stubbed it in QEMU (consistent with the finding that even
  Inferno/qemu-t8030 reach SpringBoard via software rendering + IOMFB
  emulation, "no GPU model").
- Not accessed within budget: chefkiss.dev wayback snapshot; Lakr233/vphone-cli
  repo internals; steelbrain/reims-vgpu + metal2vulkan repos; devos50 blog
  posts; iFixit guide 42735/42736 (wrong IDs — correct teardown is 48171).
