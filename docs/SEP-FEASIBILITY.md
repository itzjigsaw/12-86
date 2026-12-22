# SEP feasibility study

Investigation date: 2026-12-21 (updated same day after source analysis of ChefKiss Inferno's SEP implementation — see "How Inferno emulates the SEP" below). Question: can the Secure Enclave Processor (SEP) be made to work in 12*86, and what would it take?

## Verdict

A *working system without real SEP* remains the recommended path: the proven approach used by the eShard iPhone-in-QEMU project is to patch the userspace and kernel consumers of SEP instead of emulating the processor. 12*86 already has half of the tooling needed for that approach. A fake-SEP device is no longer speculative, though: ChefKiss Inferno ships a working protocol-level SEP simulator (`sep-sim.c`) that runs on the same SoC family as this project (S8000/iPhone 6s Plus), and a full SEP firmware emulator for iPhone 11. Both are open source and readable.

"SEP working" therefore splits into three distinct goals with very different feasibility:

| Goal | Feasibility |
| --- | --- |
| A. Emulate real SEP: boot `sep-firmware.n66` / SEPOS, real keybags, attestation | Not a project goal. Achieved by Inferno for iPhone 11 (iOS 13–27) with real SEPROM+SEPOS on an emulated CPU, but never for n66ap (Inferno's S8000 machine leaves SEP firmware loading a `// TODO`); porting to iOS 12.1 SEPOS would still be a research program |
| B. Fake SEP device: mailbox responder so kernel SEP kexts attach and stop waiting | **Demonstrated feasible** — Inferno's `sep-sim.c` is a working reference implementation on the S8000; porting to this fork is adaptation, not invention. Caveat: no data encryption, no passcode/biometrics (see below) |
| C. Consumer patching: neutralize SEP-dependent code paths so iOS runs without SEP (eShard approach) | Most feasible for the project's stated goal (custom IPSW, boot logo); proven prior art; unblocks SpringBoard rather than emulating hardware |

## What SEP is in this stack

### Hardware interface (from the device tree)

`firmware/DeviceTree.n66ap.im4p.out` is Apple's iBoot device-tree format (not FDT; `dtc` cannot read it; QEMU parses it with `hw/arm/xnu_dtb.c`). SEP appears as exactly two nodes, both under `arm-io`:

- `sep` device: `compatible = "iop,s8000"`, `device_type = "sep"`, `role = "SEP"`, `reg` = offset `0x0DA00000`, size `0x10000` (64 KiB; with the arm-io base `0x200000000` this is physical `0x20DA00000`), `interrupts` = four AIC lines 98/99/100/101 (`interrupt-parent` phandle `0x10`, the `aic` node), plus `clock-ids`, `clock-gates`, `power-gates`, `iop-version`.
- `iop-sep-nub` child: `compatible = "iop-nub,sep"`, with `function-wait_for_power_gate` and `function-sep_sleep_prep` callback references used by ApplePMGR (`ApplePMGRFunctionSEPSleepPrep`).

There is no SEP CPU node, no SEP firmware load-address node, and no mailbox node anywhere in the tree. The root also carries `effective-production-status-sep` and `effective-security-mode-sep` (both zero here); the kernel updates these at runtime ("Device tree update with SEP status", `AppleSEPManagerARM.cpp`). The whole hardware emulation surface is therefore one 64 KiB MMIO window plus four interrupts plus two PMGR function hooks.

### Kernel side (closed-source, inside the 16B92 kernelcache)

Four kexts participate (identified from embedded Info.plists and source-path strings in `firmware/kernelcache.release.n66.out`):

- `com.apple.driver.AppleSEPManager` (source `AppleSEPManager-378.220.2`, `OSBundleRequired = Root`): the core SEP driver. Personalities match `IONameMatch = "iop-nub,sep"` with provider class `AppleA7IOPNub` (the A7IOP/RTBuddy IOP framework) — i.e. the DT nub decoded above. It boots the SEP through `AppleSEPBooter::bootSEP` using SEPROM mailbox commands (`EP_BOOTSTRAP` endpoint), locates and loads SEPOS out of the firmware blob (`sepos_va`, "UNKNOWN SEPOS"), then multiplexes roughly eleven endpoints (`EP_CONTROL, EP_BOOTSTRAP, EP_DEBUG, EP_LOG, EP_PAIRING, EP_HILO, EP_TESTING, EP_ART_SAVE, EP_XART_SEP_MASTER, EP_XART_SEP_SLAVE, EP_L4INFO`) over shared-memory channels (`AppleSEPSharedMemoryBuffer`, `AppleSEPCoreBuffer`, command pools, trace/panic buffers). Failure strings include "SEP ROM timeout - no response" and "SEP ROM boot panic".
- `com.apple.driver.AppleSEPKeyStore` (source `AppleKeyStore-639.220.5`): exposes the `AppleKeyStore` IOKit service and `AppleKeyStoreUserClient` to userspace; depends on AppleSEPManager. Logs "Failed to initialize SEP" and "no SEP endpoint" when the SEP stack is unavailable, and contains the keybag machinery ("Create keybag failed: %d. Retrying %d more times", sync bags, SEP-wrapped CPX keys).
- `com.apple.driver.AppleSEPCredentialManager` (source `AppleCredentialManager-226.220.4`): `AppleCredentialManager` service + user client; depends on AppleSEPManager.
- `com.apple.driver.AppleMesaSEPDriver` (source `Mesa-496.220.8`): the Touch ID stack; rides on `AppleBiometricSensor`/`AppleBiometricServices` and depends on AppleSEPManager.

Related: `AppleMobileApNonce` asks the SEP for AP nonces (boot-nonce entanglement). The open-source XNU in `darwin-xnu/` (xnu-4903.221.2) contains no SEP code at all — no `sep_stash`, no AppleSEP, nothing; `AppleKeyStoreInterface.h` there is the legacy Full-Disk-Encryption keystore, unrelated. Note also that `symbols.nm` is generated from the open-source XNU build for the Aleph block driver, not extracted from the real kernelcache, so it contains no Apple SEP symbols; the kernelcache strings are the source of truth for kernel-side RE.

### Userspace consumers

Daemons and frameworks that talk to SEP through AppleKeyStore/AppleSEPManager user clients: `keybagd` (XPC: `com.apple.mobile.keybagd.xpc`, `com.apple.mobile.keybagd.UserManager.xpc`), `SEPProcessing.framework`, securityd/data-protection keybag operations, `lockdownd` (stores the pairing private key in a keybag), `mobileactivationd` (activation), and the biometric daemons.

### SEP firmware

The signed SEP firmware **does** ship in the IPSW: `Firmware/all_flash/sep-firmware.n66.RELEASE.im4p` (~2.9 MB, verified present in `downloads/iPhone_5.5_12.1_16B92_Restore.ipsw`). `BuildManifest.plist` lists `SEP` and `RestoreSEP` components for n66 with `Personalize = true` and `RequiredCapacity = 0xE00000` (14 MiB of SEP RAM). Public SEP firmware archives (e.g. `mwpcheung/AppleSEPFirmware`) only cover iPhone 5S/iOS 10-era builds.

The AP-to-SEP wire protocol, however, **is** now publicly documented in working source: ChefKiss Inferno (archived GitHub repo `ChefKissInc/Inferno`, fully readable) implements the A7IOP mailbox transport, the SEP endpoint/opcode surface, the AppleKeyStore IPC header format, and the ART (attestation/counter) ASN.1 structures — for iOS 13–27. Conference talks (Mandt, "Demystifying the Secure Enclave Processor", Black Hat US 2016; "SEPOS: A Guided Tour") remain the only other public protocol documentation. The endpoint/opcode enums in Inferno's `sep-sim.c` are a superset of the ~11 endpoints found in this project's iOS 12.1 `AppleSEPManager-378.220.2` (`EP_CONTROL`/'cntl', `EP_LOG`/'log ', `EP_ART_SAVE`/'arts', `EP_DEBUG`/'debu', `EP_TESTING`/'unit', `EP_PAIRING`, `EP_HILO`/'hilo', `EP_XART_SEP_MASTER`/'xarm', `EP_XART_SEP_SLAVE`/'xars', `EP_L4INFO`=254, `EP_BOOTSTRAP`=255), so the protocol knowledge transfers to iOS 12.1 even though Inferno itself does not support iOS 12.

## Current state in 12*86

- QEMU already neutralizes the SEP device node at boot: `macho_dtb_node_process` (`xnu-qemu-arm64-master/hw/arm/xnu.c:67-125`) overwrites every `compatible` property with `~` unless it matches the `KEEP_COMP` allowlist (`xnu.c:33-35`: uart, platform-id strings, watchdog, `arm-io,s8000`). Neither `iop,s8000` nor `iop-nub,sep` is kept, so both SEP nodes lose their compatible strings while keeping `reg`, `interrupts`, `name`, and `device_type`. There are TODO comments about removing whole nodes instead.
- Consequence (to be confirmed in the guest — see open questions): AppleSEPManager's DT personality cannot match, so the kernel SEP stack likely never boots the SEP, and `AppleSEPKeyStore` reports "no SEP endpoint"/"Failed to initialize SEP". The "SEP timeouts" observed in guest logs are probably these kernel/user client errors plus the failing SEPProcessing launchd job, not a live SEPROM boot attempt.
- QEMU has no SEP MMIO device and no AIC interrupt-controller model; the board wires only the arch timer to the CPU and hangs everything else off the `qemu_call` coprocessor channel or polled RAM buffers. Accesses to the unmapped SEP region fall off the end of the address space.
- Preparation removes `com.apple.mobile.keybagd.plist` and tolerates the SEPProcessing job failure (`bin/prepare-ios12-vm.sh`, `bin/prepare-ios12-vm.sh:318-323`); `bin/verify-ios12-guest.py` asserts keybagd's absence. The secure world is disabled rather than emulated (`has_el2/has_el3 = false`, the kernel's `smc` instruction is NOP-ed, `hw/arm/n66_iphone6splus.c:396-399,244-248`).
- The project already patches: one launchd instruction (re-signed with the project `ldid`), CoreTrust checks, ASLR, and task-port checks in the kernelcache, all at build-16B92-specific addresses.

## Goal A: emulate real SEP — not a project goal (and no longer "without prior art")

An earlier revision of this study claimed no public SEP emulator existed. That was wrong: ChefKiss Inferno's source (archived but readable at `github.com/ChefKissInc/Inferno`) contains a complete SEP firmware emulator (`hw/arm/apple-silicon/sep.c`, ~5,700 lines) that boots **real, unmodified-in-substance Apple SEPROM and SEPOS firmware** on an emulated SEP CPU for the iPhone 11 (t8030). The mechanism is summarized in the "How Inferno emulates the SEP" section below.

Why this still does not make Goal A a project goal for 12*86:

- Inferno's full SEP path is wired for t8030 only. Its S8000 (iPhone 6s Plus) machine — the same board as n66ap — is listed as "WIP; boots, doesn't restore, no UI", uses only the protocol simulator, and its SEP firmware loading is an explicit `// TODO` in `s8000.c`. Nobody has run n66ap SEPROM/SEPOS under emulation.
- Inferno supports iOS 13.x–27.x. This project targets iOS 12.1 (16B92), whose SEPOS generation Inferno has never touched. The emulator's per-chip tables do include S8000 register sizes and a 32-bit (`aarch64=false`) SEP CPU path, so the hardware surface is at least contemplated — but zero public evidence exists that iOS 12-era SEPOS boots under it.
- Even Inferno's working full-SEP setup does not deliver the services that would matter: their own FAQ states biometrics and passcode do **not** work ("Feel free to implement PKA for the latter"), iServices do not work (missing "Legacy FairPlay Key Descrambler" hardware), and NFC/Apple Pay do not work. Real keybags/attestation are not achieved by booting SEPOS alone.
- The firmware is personalized per device; Inferno's answer is to patch the SEPROM's signature/valid-string checks in memory rather than reproduce fused secrets.

Verdict unchanged (not feasible as a project goal), but the reasoning is now "achieved elsewhere for a different chip/OS generation; porting is a research program", not "impossible / no prior art".

## Goal B: fake SEP device — demonstrated feasible (Inferno `sep-sim`), payoff to SpringBoard unproven

An earlier revision rated this "feasible in principle; uncertain payoff" and estimated weeks of protocol reverse-engineering from the kernelcache. That estimate is obsolete: Inferno's `hw/arm/apple-silicon/sep-sim.c` (~1,200 lines, AGPL-3.0) is a working, in-tree reference implementation of exactly this device, and Inferno instantiates it on the **S8000 — the same SoC family as n66ap** — from the real device tree's `arm-io/sep` node (`s8000_create_sep` in `s8000.c`: map the DT `reg` window, wire the DT `interrupts` to an AIC, link system memory as the DMA region, realize). It speaks the A7IOP V2 mailbox (`modern=false`, matching pre-A12 chips like S8000) and answers the AP kernel's SEP requests with plausible fake data — bootstrap handshake, endpoint/OOL advertisement, keybag IPC, ART structures, nonces (see "How Inferno emulates the SEP").

Porting shape for 12*86 would be: (1) add `iop,s8000`, `iop-nub,sep`, and `iop-nub,rtbuddy-v2` to the `KEEP_COMP` allowlist in `hw/arm/xnu.c` so the SEP nodes survive DTB processing (Inferno's `boot.c` keeps exactly these plus `N66AP\0iPhone8,2\0AppleARM`); (2) instantiate an A7IOP-V2 mailbox responder at `0x20DA00000` modeled on `sep-sim.c`; (3) solve interrupt delivery — this fork has **no AIC model**, while Inferno's S8000 machine wires the SEP's four AIC lines to a full `apple_aic` device (`hw/intc/apple_aic`), which would itself need porting or a polling workaround.

Honest caveats:

- Inferno's S8000 machine "boots, doesn't restore, no UI" — the simulator has **not** been demonstrated to carry an S8000 guest all the way to SpringBoard. Their iPhone 11 SpringBoard result uses the *full* SEP path, not the simulator.
- Inferno's t8030 code refuses the simulated SEP when data encryption is enabled ("Simulated SEP cannot be used with data encryption at the moment"). iOS 12.1 always-on data protection may interact badly with a fake keystore; this is unknown territory and may be part of why eShard patched keybag consumers instead.
- A fake SEP provides no real keybags, no attestation, no passcode/biometrics — same limits as Goal C.
- Licensing: Inferno's own code is AGPL-3.0 (QEMU base GPL-2.0+). Copying source into this MPL-2.0-licensed project carries copyleft implications; reimplementing from the protocol knowledge (enums, message layouts, response semantics) avoids inheriting their license terms. User's call.

Position: now a well-understood, bounded porting task with a reference implementation, rather than open-ended RE. Still worth attempting only after Goal C, and only if kernel-side SEP waits are shown to block SpringBoard or cause the boot freezes.

## Goal C: consumer patching (eShard approach) — the recommended path

The eShard "Emulating an iPhone in QEMU" series (iOS 14, t8030, started from the same QEMU lineage this project uses) reached a working SpringBoard **without any SEP emulation**, by patching the consumers:

- `lockdownd`: injected shellcode replaced a function so keybag queries return a pre-generated key pair from the filesystem (real pairing stores its private key in a SEP-backed keybag).
- `MobileKeyBag` framework: patched device-locking/key-storage code paths.
- `SpringBoardFoundation` and `SpringBoard`: patched user-authentication and biometric-authentication code.
- `mobileactivationd`: patched to get past activation.
- Plus non-SEP work that 12*86 will need anyway: DTB spoofing for the framebuffer, software rendering patches (QuartzCore/Metal), a stubbed SPI multitouch device in QEMU, kernel signature-check patches, and skipping the first-run setup assistant via a written preferences plist.

Their stated starting assumption matches this project's: "we didn't have SEP emulation... we wanted to see how far we could get without it." Nothing in their list requires iOS 14 specifically; the iOS 12.1 equivalents (MobileKeyBag, SpringBoardFoundation, SpringBoard, lockdownd, mobileactivationd, SEPProcessing) all exist in the guest image this project already prepares.

12*86's existing pipeline supports this approach directly: `bin/patch-ios12-vm.sh` mounts `hfs.main`/`hfs.sec`, modifies guest files, re-signs with `ldid`, and verifies; the launchd instruction patch is precedent for binary-level guest patching; keybagd removal is precedent for job-level SEP mitigation.

What Goal C does not provide: Touch ID, real keybags, data-protection keys wrapped by SEP, or attestation. For an emulator target those are cosmetic; the goal is a running SpringBoard, and eShard's evidence says SEP is not a hard blocker for it.

## How Inferno emulates the SEP (source analysis, Dec 2026)

Inferno (`github.com/ChefKissInc/Inferno`, archived; QEMU fork, their code AGPL-3.0) implements SEP support in **two tiers**, selected per machine and per availability of firmware images:

```c
// t8030.c
if (t8030->sep_rom_filename && t8030->sep_fw_filename) {
    t8030_create_sep(t8030);       // tier 1: full firmware emulation
} else {
    t8030_create_sep_sim(t8030);   // tier 2: protocol simulator
}
```

Machine properties: `sep-rom` ("SEP ROM") and `sep-fw` ("SEP Firmware") take raw image files; `smp.cpus` is reduced by one when SEP firmware is present (a host CPU is reserved for the emulated SEP).

### Tier 1 — full SEP firmware emulation (`sep.c`, iPhone 11)

- **Real firmware on a real emulated CPU.** `apple_sep_from_node()` creates a dedicated ARM CPU for the SEP: `apple_a13_create("sep-cpu", ...)` for modern chips (64-bit), or `apple_a9_create("sep-cpu", ...)` with `aarch64=false` for legacy chips — a 32-bit ARMv7 core, which is what S8000-era SEPOS needs. The chip table explicitly handles `chip_id == 0x8000`.
- **SEPROM is loaded and patched in memory.** The `sep-rom` image is read, run through `ck_sep_seprom_patches()` (a byte-pattern patcher), then written to `SEPROM_BASE` (0x240000000 on t8030, 8 MiB; 0x20D000000 on S8000, 16 MiB). The patches replace `verify_rsa_signature` and the `memcmp_validstrs30`/`memcmp_validstrs14` call sites with `mov w0, #0` — i.e. the ROM's signature-verification and valid-string checks are neutralized so it boots without real fused secrets/personalization.
- **SEPOS firmware is mapped into the SEP's address space** (`map_sepfw`: clears the first 0x4000 bytes — "needed because of a bug occurring on XNU" — then writes `fw_data` at VA 0x4000; 16 MiB `SEPFW_MAPPING_SIZE`; a `SEPFW` range is also registered in the DT `chosen/memory-map` so the AP side can see it).
- **~20 emulated SEP peripheral register blocks**, sized per chip generation (S8000 sizes included): PMGR (power manager, with fuse-changer bit tracking — `pmgr_fuse_changer_bit1_was_set` drives an "SEP DSEC img4 tag demotion" state), TRNG (nettle AES-256 CTR DRBG seeded from emulated ecid), KEY/KEY_FKEY/KEY_FCFG (key-manager fuse config), MONI (thermal monitor), EISP + HMAC, AESS/AESH/AESC (AES engines with UID0/UID1 keywrap keys and custom key indices), PKA + TMM (public-key accelerator with img4 digest, attest hash, emulated 1024-bit public key), MISC0-2, PROGRESS, BOOT_MONITOR, optional debug-trace/shmbuf (chip ≥ 0x8020).
- **Boot handoff via the boot-monitor register.** On reset the SEP CPU starts at the SEPROM base; SEPOS/firmware writes a load address to `boot_monitor_regs[0x20/8]`, and `apple_sep_cpu_moni_jump()` wipes the CPU state (ttbr0/ttbr1/mair/keys — "clearing ttbr0_el1 is absolutely required for sepfw 26") and jumps there, with TCG-specific `tb_flush`/`tlb_flush` workarounds for "intermittent sep boot errors".
- **Mailbox + timers.** The device is an `AppleA7IOP` (V4 mailbox for modern chips): mailbox SEP-CPU-IRQ → CPU IRQ; `GTIMER_PHYS` → mailbox timer0; `GTIMER_VIRT` → timer1 ("sepos >= 16"). At reset it injects the messages iBoot would have sent — a fake GenerateNonce (ep 0xFF, op 0x67) and a fake Opcode17 INTEGRITY_TREE_SIZE=0x8000 ("straight from the decompiler"; "iOS warns about the responses, because it doesn't expect them").
- **Tuning scars** (evidence this is real-firmware debugging): `tz0_size = 240 MiB` "workaround for sepos >= 16"; "256 MiB doesn't seem to work properly with sepos 18.5"; "SEP's MPIDR influences stack/sp address".
- An **SSC** device (I2C slave, file-backed NVRAM, KBKDF/ECC key slots, commands `init0/init1/connect_sp/disconnect_sp/metadata_*/sleep/panic`, "LYNX" CPSN ops) exists for newer chips' secure co-processor — the n66ap DTB has no such node, so it is irrelevant to this board.

### Tier 2 — protocol simulator (`sep-sim.c`, iPhone 6s Plus + fallback)

No firmware, no SEP CPU. An `AppleA7IOP` device (V2 mailbox on S8000, `modern=false`) that *is* the SEP as far as the guest kernel is concerned: it tracks per-endpoint out-of-line (OOL) buffer addresses/sizes set via `EP_CONTROL` messages, reads/writes guest memory over DMA, and replies to messages with hand-crafted responses:

- **EP_BOOTSTRAP**: `PING`→ACK ("needed for S8000 and T8015"), `GET_STATUS`→status, `GENERATE_NONCE`→0xa0 bits, `GET_NONCE_WORD`→random word, `BOOT_TZ0`→accept ("TrustZone 0 is totally OK, trust me") and go ACTIVE, `BOOT_IMG4`→accept + `NOTIFY_ALIVE` + **advertise all endpoints**, opcode 16/17 responses.
- **EP_CONTROL**: OOL in/out addr+size setters→ACK; `GET_SECURITY_MODE`→3; `SELF_TEST`→ACK; `ERASE_INSTALL`→ACK plus a synthesized ASN.1 ART structure (libtasn1: `ART.Header`, Version, Info.Counter/ManifestHash/SleepHash/Nonce, InfoHMAC) DMA-written to the ART endpoint's out buffer.
- **EP_KEYSTORE**: full AppleKeyStore IPC emulation — parses the 0x54-byte `KeystoreIPCHeader` (version 1/2, payload hash, id, uid, audit session), handles message codes (e.g. 0x01 "Create Keybag") by building response buffers with correct headers and a SHA-256 "sks hash" over the payload, writing them to the OOL out address, and replying with `tag|0x80` and `size<<16`. A disabled `#if 0` hook that dumps captured SKS messages to disk shows how the protocol was reverse-engineered.
- **Other endpoints**: ART storage/requests, XART master/slave, SECURE_CREDENTIALS, L4INFO, DISCOVERY (EP + OOL advertisement), LOGGER, DEBUG, UNIT_TESTING, HILO — enough that `AppleSEPManager`/`AppleSEPKeyStore` see a coherent, if fictional, SEP.

### What it buys (and doesn't), per Inferno's own docs

Device status (docs snapshot, Dec 2026): **iPhone 11 — "boots to SpringBoard"** (with tier-1 SEP); **iPhone 6s Plus — "WIP; boots, doesn't restore, no UI"** (tier-2 sim only; `sep-fw` loading is a `// TODO`). Supported versions: **iOS 13.x–27.x** — iOS 12 is out of scope for Inferno. FAQ: biometrics/passcode **do not work** ("Feel free to implement PKA for the latter"); iServices **do not work** (missing Legacy FairPlay key-descrambler hardware); NFC/Apple Pay **do not work**. So even tier 1 means "the OS stops waiting on the SEP and boots", not "SEP services work" — which is the same outcome Goal C achieves by patching consumers, reached from the other side.

## Recommended next steps

1. **Characterize the current SEP failure precisely.** Capture a full boot log and classify the messages: kernel-side AppleSEPManager strings ("SEP booting", "SEP ROM timeout") versus AppleKeyStore strings ("no SEP endpoint", "Failed to initialize SEP") versus userspace SEPProcessing/keybag failures. In the guest shell, `ioreg -l | grep -i sep` shows whether any SEP IOKit service exists. This decides whether Goal B is even reachable by restoring DT compatibles.
2. **Correlate SEP waits with the boot freezes** (docs/TODO.md item 3). If freezes line up with keybag retry storms, a targeted kernel stub or job disable may fix boot stability without any SEP work.
3. **Enumerate SEP-dependent launchd jobs and XPC services** in the prepared guest image (keybagd is done; check SEPProcessing, securityd interactions, mobileactivationd, biometric daemons, lockdownd) and decide per-service: disable, patch, or stub.
4. **Port the eShard patch list to the 12.1 binaries** (MobileKeyBag, SpringBoardFoundation, SpringBoard auth paths, mobileactivationd, lockdownd keybag reads) and apply it through the existing patch pipeline with ldid re-signing.
5. **Only then revisit Goal B** if kernel-side SEP waits still block something — and if so, port Inferno's `sep-sim` design (A7IOP V2 mailbox responder at the DT `reg` address, bootstrap/control/keystore/ART responses) rather than inventing a stub from scratch. Prerequisites: `KEEP_COMP` entries for `iop,s8000`/`iop-nub,sep`/`iop-nub,rtbuddy-v2`, and an answer for SEP→AP interrupts (no AIC model in this fork). Watch the data-encryption caveat.
6. **Goal A stays closed** as a project goal. It is no longer "without prior art" (Inferno boots real t8030 SEPROM+SEPOS under emulation), but n66ap/iOS 12.1 SEPOS has never been run under any emulator, and Inferno's own S8000 SEP-firmware path is an unimplemented `// TODO`.

## Open questions

- Does AppleSEPManager attach at all today? The DT compatible scrub says no, but the A7IOP framework may enumerate IOP nubs through a path that bypasses the scrubbed `compatible` (the `arm-io,s8000` compatible is kept). Resolution: guest `ioreg` output and boot-log string classification (step 1).
- Do the intermittent boot freezes correlate with SEP retries? (TODO item 3.)
- Does iOS 12.1 SpringBoard hard-require activation on first boot in this configuration, and does the purplebuddy-skips-setup trick from eShard apply?
- Is `AppleMobileApNonce`'s SEP nonce generation gating anything at boot, or is it only needed for activation/attestation flows?

## Sources

- eShard, "iOS in QEMU: Emulating an iPhone, Part 1": https://www.eshard.com/blog/emulating-ios-14-with-qemu
- eShard, "Emulating an iPhone in QEMU - Part II": https://www.eshard.com/blog/emulating-ios-14-with-qemu-part2
- hack-different/apple-knowledge (SEP RE index, Inferno description, firmware tooling): https://github.com/hack-different/apple-knowledge
- ChefKissInc/Inferno (archived; readable): https://github.com/ChefKissInc/Inferno — SEP sources analyzed 2026-12-21: `hw/arm/apple-silicon/sep.c` (tier-1 full SEP firmware emulation), `sep-sim.c`/`sep-sim.h` (tier-2 protocol simulator), `s8000.c` (iPhone 6s Plus machine; `s8000_create_sep`, `// TODO` SEP-fw load), `t8030.c` (tier selection), `boot.c` (DT compat keep-list incl. `iop-nub,sep`, SEPFW memory-map), `a9.c` (32-bit-capable SEP CPU type)
- Inferno docs (device status, iOS 13–27 support, SEP-feature FAQ), Wayback snapshot 2026-12-07: http://web.archive.org/web/20261207113016/https://chefkiss.dev/applehax/inferno/
- kOtusin/QEMU-t8030 (guide fork): https://github.com/kOtusin/QEMU-t8030
- mwpcheung/AppleSEPFirmware (iPhone 5S-era SEP firmware archive, Mandt talk PDF): https://github.com/mwpcheung/AppleSEPFirmware
- GitHub topic "secure-enclave-processor": https://github.com/topics/secure-enclave-processor