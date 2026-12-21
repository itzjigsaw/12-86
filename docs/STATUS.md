# Current status

Snapshot date: 2026-12-21.

## Working observations

- The host is x86-64 Linux and the custom AArch64 QEMU binary was built successfully.
- The iOS 12.1 n66 kernel boots in QEMU on some runs.
- An interactive root Bash shell has appeared on the serial console.
- Text is visible in the GTK framebuffer.
- The configured guest SSH tunnel has reached the Dropbear server and received its `dropbear_2016.74` banner.
- The IPSW, QEMU source, Aleph tools source, and XNU source are present in the project directory.

## Broken or unresolved

- Some guest boots freeze during startup before reaching the shell. The cause and point of failure are not known.
- SSH closes during key exchange. The last detailed host trace selected `curve25519-sha256@libssh.org` and host-key algorithm `ssh-rsa`, sent SSH message 30, and closed while waiting for `SSH2_MSG_KEX_ECDH_REPLY`. This occurs before receiving/verifying the host key or starting password authentication.
- The user reports the same close after forcing `diffie-hellman-group14-sha1`, but did not provide that attempt's trace. The actual selected KEX should be confirmed.
- The guest has no SEP model, SEPProcessing cannot start, and SEP-dependent startup messages continue.
- There is no Apple GPU or touchscreen model, so the project does not currently provide a usable SpringBoard UI.
- The guest's manual `/bin/tunnel -d 2223:127.0.0.1:22` attempt returned `bind failed 97`. The launchd-managed tunnel on host port 2222 is the configured connection path.

## Preparation history that may matter

- APFS-FUSE initially exited before mounting; later it mounted APFS volume 0 but files appeared under an extra `root/` directory. The current prep scripts look for the dyld cache at both mount root candidates.
- rsync previously printed repeated failures setting `com.apple.decmpfs` xattrs on HFS+. The current scripts do not request xattr copying because Linux HFS+ does not support those Apple attributes.
- A previous patch attempt tried to chmod `/private/var/tmp` while the HFS+ data disk was read-only. The patch script now verifies read/write mount options before changing disk contents.
- launchd has logged missing working-directory errors and respawning jobs. The current preparation adds early fallback directories on the system disk and directories on the data disk, but these changes have not eliminated all boot-time launchd errors.
- The project-local `ldid` is fetched from the pinned Procursus x86-64 Linux release and checksum-verified automatically by setup scripts.

## Latest file organization

`aio.sh` is at the project root. Project scripts and Python helpers are in `bin/`. This file layout was added after the last successful guest boot, so the next agent should check the path updates and run a normal setup/boot cycle before treating the reorganization as runtime-verified.
