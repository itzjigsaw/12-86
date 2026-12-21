# Next milestones

## 1. Verify the reorganized scripts

- Review the root-path calculations in every shell script under `bin/`.
- Confirm `aio.sh install` invokes QEMU build and VM preparation in that order and does not launch QEMU.
- Run the syntax checks and a dry-run cleanup preview.
- Rebuild and boot the VM once using only the new `aio.sh` interface.

## 2. Diagnose the SSH key-exchange close

- Reproduce the failure with `ssh -vvv` and record the selected KEX after explicitly forcing group14.
- Capture guest Dropbear output at the same time. If launchd logging is insufficient, stop the launchd Dropbear instance and run Dropbear in the foreground from the guest shell with stderr enabled.
- Confirm the RSA host key exists and can be read by the guest Dropbear process.
- Determine whether the socket bridge closes the connection or whether Dropbear itself exits while producing the KEX reply.
- Keep authentication and password investigation separate until key exchange completes.

## 3. Characterize boot freezes

- Capture the last serial output for a frozen boot and compare it with a successful shell boot.
- Check whether QEMU is still running and whether its CPU threads make progress before terminating it.
- Re-check filesystem state after unclean stops; only run disk checks with QEMU stopped.
- Identify whether the freezes correlate with SEP waits, data-disk mounting, or a specific launchd service.

## 4. Decide the SpringBoard scope

- Treat SEP, graphics, and touch input as hardware emulation work.
- Identify the exact guest services and device interfaces required before attempting to launch SpringBoard.
- Decide whether to extend this QEMU board with device models or keep 12*86 scoped to the existing Aleph shell/text target.

## 5. Improve reproducibility

- Record source revisions and hashes for QEMU and the Aleph tools source trees.
- Keep generated state out of source directories and preserve the QEMU socket patches.
- After a stable setup path exists, add automated checks for script paths and guest disk preparation.
