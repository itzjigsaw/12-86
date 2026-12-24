# Current status

Snapshot date: 2026-12-23.

## Working observations

- The host is x86-64 Linux and the custom AArch64 QEMU binary was built successfully.
- The iOS 12.1 n66 kernel boots in QEMU on some runs.
- An interactive root Bash shell has appeared on the serial console.
- Text is visible in the GTK framebuffer.
- SSH works end-to-end: with the VM running, `./aio.sh ssh` (or
  `ssh -p 2222 root@127.0.0.1`) completes key exchange on
  `ecdsa-sha2-nistp256`, authenticates, and opens an interactive root Bash
  shell (verified on the live guest 2026-12-23). The three earlier failure
  causes — tunnel `send()` EAGAIN abort, Dropbear host-key/mount race, and
  the KEXINIT host-key algorithm mismatch — are fixed; the full analysis is
  in [SSH_INVESTIGATION](SSH_INVESTIGATION.md).
- The IPSW, QEMU source, Aleph tools source, and XNU source are present in the project directory.

## Broken or unresolved

- Some guest boots freeze during startup before reaching the shell. The cause and point of failure are not known.
- The guest has no SEP model, SEPProcessing cannot start, and SEP-dependent startup messages continue.
- There is no Apple GPU or touchscreen model, so the project does not currently provide a usable SpringBoard UI.
- A full evidence-backed investigation and implementation roadmap for
  SpringBoard is complete (research/planning only; no implementation):
  [SPRINGBOARD_ROADMAP.md](SPRINGBOARD_ROADMAP.md) (final, 2026-12-24).
- The guest's manual `/bin/tunnel -d 2223:127.0.0.1:22` attempt returned `bind failed 97`. The launchd-managed tunnel on host port 2222 is the configured connection path.

## Resolved since the 2026-12-21 snapshot

- SSH key exchange: all three root causes fixed (v0.3.0–v0.4.0) and
  verified end-to-end on the live guest (2026-12-23). The previous
  snapshot's "SSH closes during key exchange" and forced-`group14`
  observations are obsolete — see
  [SSH_INVESTIGATION](SSH_INVESTIGATION.md) for the full chain of evidence.
- Console output is plaintext on the serial console (`serial=3`), with
  optional logging to `logs/serial.log` (menu 13 / `./aio.sh run --log`);
  Dropbear and tunnel diagnostics reach the console (v0.3.0).
- `./aio.sh ssh` connects to the running guest from another terminal
  (v0.4.1).

## Preparation history that may matter

- APFS-FUSE initially exited before mounting; later it mounted APFS volume 0 but files appeared under an extra `root/` directory. The current prep scripts look for the dyld cache at both mount root candidates.
- rsync previously printed repeated failures setting `com.apple.decmpfs` xattrs on HFS+. The current scripts do not request xattr copying because Linux HFS+ does not support those Apple attributes.
- A previous patch attempt tried to chmod `/private/var/tmp` while the HFS+ data disk was read-only. The patch script now verifies read/write mount options before changing disk contents.
- launchd has logged missing working-directory errors and respawning jobs. The current preparation adds early fallback directories on the system disk and directories on the data disk, but these changes have not eliminated all boot-time launchd errors.
- The project-local `ldid` is fetched from the pinned Procursus x86-64 Linux release and checksum-verified automatically by setup scripts.

## Latest file organization

`aio.sh` is at the project root. Project scripts and Python helpers are in `bin/`. This layout was exercised by the successful boots and disk patches of 2026-12-22/23 (prepare/patch/run and serial logging all went through `aio.sh`).
