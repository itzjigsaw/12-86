# SEP feasibility study

Investigation date: 2026-12-21. Question: can the Secure Enclave Processor (SEP) be made to work in 12*86, and what would it take?

## Verdict

There is no realistic path to a *real* SEP (booting Apple's SEPOS firmware or faithfully reimplementing SEP services) in this project. There is a realistic path to a *working system without SEP*: the proven approach used by the eShard iPhone-in-QEMU project is to patch the userspace and kernel consumers of SEP instead of emulating the processor. 12*86 already has half of the tooling needed for that approach.

"SEP working" therefore splits into three distinct goals with very different feasibility:

| Goal | Feasibility |
| --- | --- |
| A. Emulate real SEP: boot `sep-firmware.n66` / SEPOS, real keybags, attestation | Not feasible as a project goal (research-grade, closed firmware and protocol, no public emulator) |
| B. QEMU stub device: fake SEP mailbox so kernel SEP kexts attach and stop waiting | Feasible in principle; medium-high effort; uncertain payoff |
| C. Consumer patching: neutralize SEP-dependent code paths so iOS runs without SEP (eShard approach) | Most feasible; proven prior art; unblocks SpringBoard rather than emulating hardware |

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

The signed SEP firmware **does** ship in the IPSW: `Firmware/all_flash/sep-firmware.n66.RELEASE.im4p` (~2.9 MB, verified present in `downloads/iPhone_5.5_12.1_16B92_Restore.ipsw`). `BuildManifest.plist` lists `SEP` and `RestoreSEP` components for n66 with `Personalize = true` and `RequiredCapacity = 0xE00000` (14 MiB of SEP RAM). Public SEP firmware archives (e.g. `mwpcheung/AppleSEPFirmware`) only cover iPhone 5S/iOS 10-era builds; there is no public n66ap SEP emulator and no public documentation of the AP-to-SEP wire protocol beyond conference talks (Mandt, "Demystifying the Secure Enclave Processor", Black Hat US 2016; "SEPOS: A Guided Tour") and fragmentary reverse-engineering notes.

## Current state in 12*86

- QEMU already neutralizes the SEP device node at boot: `macho_dtb_node_process` (`xnu-qemu-arm64-master/hw/arm/xnu.c:67-125`) overwrites every `compatible` property with `~` unless it matches the `KEEP_COMP` allowlist (`xnu.c:33-35`: uart, platform-id strings, watchdog, `arm-io,s8000`). Neither `iop,s8000` nor `iop-nub,sep` is kept, so both SEP nodes lose their compatible strings while keeping `reg`, `interrupts`, `name`, and `device_type`. There are TODO comments about removing whole nodes instead.
- Consequence (to be confirmed in the guest — see open questions): AppleSEPManager's DT personality cannot match, so the kernel SEP stack likely never boots the SEP, and `AppleSEPKeyStore` reports "no SEP endpoint"/"Failed to initialize SEP". The "SEP timeouts" observed in guest logs are probably these kernel/user client errors plus the failing SEPProcessing launchd job, not a live SEPROM boot attempt.
- QEMU has no SEP MMIO device and no AIC interrupt-controller model; the board wires only the arch timer to the CPU and hangs everything else off the `qemu_call` coprocessor channel or polled RAM buffers. Accesses to the unmapped SEP region fall off the end of the address space.
- Preparation removes `com.apple.mobile.keybagd.plist` and tolerates the SEPProcessing job failure (`bin/prepare-ios12-vm.sh`, `bin/prepare-ios12-vm.sh:318-323`); `bin/verify-ios12-guest.py` asserts keybagd's absence. The secure world is disabled rather than emulated (`has_el2/has_el3 = false`, the kernel's `smc` instruction is NOP-ed, `hw/arm/n66_iphone6splus.c:396-399,244-248`).
- The project already patches: one launchd instruction (re-signed with the project `ldid`), CoreTrust checks, ASLR, and task-port checks in the kernelcache, all at build-16B92-specific addresses.

## Goal A: emulate real SEP — not feasible

Running the actual `sep-firmware.n66.RELEASE.im4p` would require emulating the SEP's own CPU and peripherals (its AES/TRNG/effaceable-storage/UART hardware and the RTBuddy mailbox as SEPOS sees it) well enough to boot SEPOS, a closed L4-derived microkernel, and then implementing or running every SEP service the AP calls: keybag management, effaceable storage, nonces, pairing, xART attestation, biometrics. The firmware is personalized per device. No public SEP emulator exists for any iPhone; the only project claiming SEP with SpringBoard (ChefKissInc/Inferno, iPhone 11/t8030) is archived, moved to a host that blocks anonymous access, and targets a different SoC and iOS generation anyway. Even the SEPROM boot protocol — the first thing a stub must speak — is only partially documented publicly. This is a multi-year reverse-engineering program with no guaranteed endpoint, and it would not be distinguishable from a stub for most userspace purposes.

## Goal B: QEMU stub SEP device — feasible in principle, uncertain payoff

The emulation surface is small (one 64 KiB MMIO window at `0x20DA00000`, four AIC interrupts, two PMGR callbacks) and the board has good integration points: the `REG_QEMU_CALL` coprocessor channel (`hw/arm/guest-services.c`) could carry mailbox traffic with new `QC_*` call numbers; MMIO device patterns exist (`hw/arm/xnu_file_mmio_dev.c`, `hw/display/xnu_ramfb.c`); trampoline hook injection (`hw/arm/xnu_trampoline_hook.c`) and the `hook-funcs` machine property can install guest-side code; DTB property surgery is already done by `macho_load_dtb` (though there is no node-removal API yet).

The hard part is behavioral, not structural. A stub would need to: survive whatever matching path AppleSEPManager actually uses (see open questions), answer the SEPROM bootstrap mailbox protocol, and then return semantically plausible responses across the endpoints userspace touches (keybag create/unlock, nonces, effaceable storage, pairing, credential manager). Every wrong-but-structured answer risks daemon crashes or retry storms instead of clean failures. The board also has no AIC model, so interrupt-driven mailbox traffic would need either AIC emulation or rewiring. And a stub still would not provide real keybags or attestation — it would only stop the waiting and errors.

Estimated position: a dedicated effort of weeks, with the protocol reverse-engineered from the kernelcache (disassembly of `AppleSEPManager-378.220.2` and friends) and guest log iteration. Worth attempting only after Goal C, and only if kernel-side SEP waits are shown to block SpringBoard or cause the boot freezes.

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

## Recommended next steps

1. **Characterize the current SEP failure precisely.** Capture a full boot log and classify the messages: kernel-side AppleSEPManager strings ("SEP booting", "SEP ROM timeout") versus AppleKeyStore strings ("no SEP endpoint", "Failed to initialize SEP") versus userspace SEPProcessing/keybag failures. In the guest shell, `ioreg -l | grep -i sep` shows whether any SEP IOKit service exists. This decides whether Goal B is even reachable by restoring DT compatibles.
2. **Correlate SEP waits with the boot freezes** (docs/TODO.md item 3). If freezes line up with keybag retry storms, a targeted kernel stub or job disable may fix boot stability without any SEP work.
3. **Enumerate SEP-dependent launchd jobs and XPC services** in the prepared guest image (keybagd is done; check SEPProcessing, securityd interactions, mobileactivationd, biometric daemons, lockdownd) and decide per-service: disable, patch, or stub.
4. **Port the eShard patch list to the 12.1 binaries** (MobileKeyBag, SpringBoardFoundation, SpringBoard auth paths, mobileactivationd, lockdownd keybag reads) and apply it through the existing patch pipeline with ldid re-signing.
5. **Only then revisit Goal B** (stub SEP device or kernel-level SEP stubbing via the hook mechanism) if kernel-side SEP waits still block something.
6. **Goal A stays closed** unless Inferno's SEP work becomes publicly available and portable, which is unlikely given the t8030-to-n66ap gap.

## Open questions

- Does AppleSEPManager attach at all today? The DT compatible scrub says no, but the A7IOP framework may enumerate IOP nubs through a path that bypasses the scrubbed `compatible` (the `arm-io,s8000` compatible is kept). Resolution: guest `ioreg` output and boot-log string classification (step 1).
- Do the intermittent boot freezes correlate with SEP retries? (TODO item 3.)
- Does iOS 12.1 SpringBoard hard-require activation on first boot in this configuration, and does the purplebuddy-skips-setup trick from eShard apply?
- Is `AppleMobileApNonce`'s SEP nonce generation gating anything at boot, or is it only needed for activation/attestation flows?

## Sources

- eShard, "iOS in QEMU: Emulating an iPhone, Part 1": https://www.eshard.com/blog/emulating-ios-14-with-qemu
- eShard, "Emulating an iPhone in QEMU - Part II": https://www.eshard.com/blog/emulating-ios-14-with-qemu-part2
- hack-different/apple-knowledge (SEP RE index, Inferno description, firmware tooling): https://github.com/hack-different/apple-knowledge
- ChefKissInc/Inferno (archived; iPhone 11 SEP+SpringBoard claim): https://github.com/ChefKissInc/Inferno
- kOtusin/QEMU-t8030 (guide fork): https://github.com/kOtusin/QEMU-t8030
- mwpcheung/AppleSEPFirmware (iPhone 5S-era SEP firmware archive, Mandt talk PDF): https://github.com/mwpcheung/AppleSEPFirmware
- GitHub topic "secure-enclave-processor": https://github.com/topics/secure-enclave-processor