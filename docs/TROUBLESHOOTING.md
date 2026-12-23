# Troubleshooting

## Stop QEMU safely

QEMU uses `-serial mon:stdio`. Press Ctrl+A and then C to switch between the guest serial console and the monitor. At the `(qemu)` prompt, use `info status` or `info cpus` to inspect the VM; use `quit` to stop it.

Ctrl+C while the guest serial console is selected is delivered to the guest. It may interrupt a guest process instead of stopping QEMU. Stop QEMU before running disk repair, patch, or cleanup commands.

## Console output appears only in the framebuffer window

The guest selects its console with the `serial` boot-arg: bit 0 (`0x1`) routes `/dev/console` output (launchd, Bash, kernel printf) to the emulated UART, bit 1 (`0x2`) enables serial keyboard input. `bin/run-ios12.sh` passes `serial=3` (OUTPUT|INPUT), so all console output should appear as plaintext on the serial console — the terminal that launched QEMU — via `-serial mon:stdio`.

If you only see kernel-style `kprintf` messages on serial but no launchd/Bash output, the `serial` boot-arg is missing its OUTPUT bit; check `kern-cmd-args` in `bin/run-ios12.sh`. With `serial=3` the GTK framebuffer no longer updates with text; the serial console is the single source of truth.

To capture a boot log while keeping the interactive console, turn on serial logging in the aio Settings page (menu option 13) and then run the VM; everything the guest prints is also written to `logs/serial.log` in the project root. As a one-off alternative, `./aio.sh run --log` logs to the same file and `./aio.sh run --log=/path/to/file.log` picks a different location. The console itself stays interactive; the log is a copy of the output stream (keystrokes are not recorded), truncated at each start.

## SSH: connection refused on port 2222

This means no service accepted the host connection at that moment. The guest tunnel or Dropbear may not have started, or the guest may not have reached that boot stage.

1. Confirm QEMU is still running and the guest booted to launchd/shell.
2. Check the guest serial output for tunnel and Dropbear launch failures.
3. Confirm `bin/` preparation installed `/bin/tunnel`, Dropbear, its host key, and their launchd plists.
4. Retry `ssh -vvv -p 2222 -o HostKeyAlgorithms=+ssh-rsa root@127.0.0.1`.

Do not start a duplicate guest tunnel listener before checking the launchd job.

## SSH: no matching host key type, server offers ssh-rsa

The old guest Dropbear version offers only `ssh-rsa`. Allow it for this local connection:

```sh
ssh -vvv -p 2222 -o HostKeyAlgorithms=+ssh-rsa root@127.0.0.1
```

This option gets past host-key algorithm negotiation; it does not repair a server-side key-exchange failure.

## SSH: connection closes at SSH2_MSG_KEX_ECDH_REPLY

The observed trace receives the Dropbear banner, negotiates algorithms, sends SSH message 30, and then the server closes while the client waits for `SSH2_MSG_KEX_ECDH_REPLY`. This is before host-key verification and password authentication. A password change cannot fix this stage.

Try a forced group14 exchange and preserve the full output:

```sh
ssh -vvv -p 2222 \
  -o HostKeyAlgorithms=+ssh-rsa \
  -o KexAlgorithms=diffie-hellman-group14-sha1 \
  root@127.0.0.1
```

The user previously reported the same close for that option, but no detailed output was saved. Collect guest Dropbear logs during the attempt. If launchd does not show the cause, run Dropbear in the foreground with stderr logging from the guest shell after stopping its launchd instance. Confirm the host key file can be read. The exact cause is not yet known.

Only if key exchange completes and OpenSSH reaches password authentication should credentials be investigated. The upstream guide gives `alpine` as an example root password; this project has not independently confirmed that password.

## Guest tunnel: bind failed 97

The guest-side manual command `/bin/tunnel -d 2223:127.0.0.1:22` returned `bind failed 97`. This is not the configured host-side test. The installed launchd job invokes `/bin/tunnel 2222:127.0.0.1:22`; connect to host `127.0.0.1:2222` and inspect its logs.

## launchd reports missing working directories

Earlier output included errors such as:

```text
Service could not initialize: Unable to set current working directory
error = 2: No such file or directory
```

The preparation scripts create fallback `/private/var/tmp`, `/private/var/run`, and mobile cache directories on the system disk, plus the corresponding data-disk directories. If this returns, identify the exact path from the full serial log and check both disks' contents and mount state. Do not assume all respawning jobs share the same cause.

## SEPProcessing, keybagd, and SpringBoard errors

The current QEMU board has no SEP device. SEP timeouts and SEPProcessing/keybag-dependent service failures cannot be resolved by adding a launchd directory. The preparation removes the keybag daemon job, but this does not provide SEP functionality.

There is no Apple GPU or touchscreen model either. The RAM framebuffer supports text output only. These hardware gaps prevent a usable SpringBoard session on the current machine model.

## APFS-FUSE does not find the iOS system volume

The IPSW contains a DMG with an APFS disk. APFS-FUSE initially reported that volume 0 did not contain the expected iOS paths; in another run, the mounted contents were under `<mount>/root`. The current preparation script searches both `<mount>` and `<mount>/root` for the dyld shared cache and required system paths.

If the error returns, preserve the APFS-FUSE log and the short listing of the mounted root. Do not pick a volume by number without checking for iOS system files.

## rsync says com.apple.decmpfs is unsupported

Linux HFS+ cannot store the Apple `com.apple.decmpfs` extended attributes shown by APFS-FUSE. The current preparation uses rsync archive, hard-link, ACL, and sparse-file options without requesting xattr preservation. Reintroducing rsync `-X` causes the unsupported xattr warnings.

## HFS+ disk mounted read-only

If patching reports that a disk mounted read-only, stop. The patch script checks mount options before editing. Ensure QEMU is stopped, run the HFS+ preen/check step, then rerun patching. Do not try to chmod the read-only mount or continue writes.

## Project-local ldid is missing

The download and tunnel preparation scripts fetch the pinned Procursus x86-64 Linux release into `.tools/ldid` and verify its SHA-256 checksum. If that fails, check that `curl` and `sha256sum` are installed and GitHub is reachable, then retry with `./aio.sh download` or `./aio.sh tunnel`. The downloaded executable is ignored by Git and preserved by cleanup.

## QEMU binary or VM preparation files missing

Use the full setup action:

```sh
./aio.sh install
```

It builds QEMU, then lets `prepare-ios12-vm.sh` extract firmware, prepare tools, build the block driver, and create disks. If a source directory is missing, recover that source before deleting or replacing any local QEMU edits.
