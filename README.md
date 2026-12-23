# 12*86

12*86 is an experimental project for booting iOS 12.1 on an x86-64 Linux computer. QEMU emulates the ARM64 iPhone 6s Plus board (n66ap, S8000) and boots Apple's iOS 12.1 build 16B92 from the matching IPSW.

It is a real iOS guest running in QEMU's software emulator. It is not an x86 build of iOS or a complete emulation of iPhone hardware.

(Fyi: Real human here uh this project is entirely vibecoded if you cant tell cuz im too lazy to learn how to do ts so anyways If you want you could make prs or issues for this and help me get springboard working or smt)

## Current progress

The guest has reached a root Bash shell and the text framebuffer. Some boots freeze before reaching the shell. SSH works against the guest's Dropbear server via an ECDSA host key — the earlier key-exchange failures are fully analyzed in [docs/SSH_INVESTIGATION.md](docs/SSH_INVESTIGATION.md). A usable SpringBoard is blocked by missing SEP, GPU, and touchscreen emulation.

See [STATUS](docs/STATUS.md) for the exact current observations and [TODO](docs/TODO.md) for the next milestones.

## Start here

Run the interactive project menu:

```sh
./aio.sh
```

It can download missing inputs and sources, build QEMU, extract firmware, prepare the guest tools, prepare or patch the VM, verify mounted disks, run it, preview cleanup, or install everything. The full installation option downloads missing inputs, builds QEMU, and prepares the VM disks; it returns to the menu without launching the guest. The Settings page (menu option 13) can turn on persistent serial logging so every Run VM also writes `logs/serial.log`. The same actions are available as commands:

```sh
./aio.sh install     # download missing inputs, build QEMU, then prepare the VM
./aio.sh download    # fetch the IPSW and pinned source trees when absent
./aio.sh run         # start the VM
./aio.sh run --log   # start the VM and log all serial console output to logs/serial.log
./aio.sh ssh         # open a root shell on the running VM (ssh -p 2222 root@127.0.0.1;
                     # root password: alpine)
./aio.sh cleanup     # preview generated files selected for removal
./aio.sh cleanup-apply
```

For exact package names and manual build steps, read [BUILD](docs/BUILD.md). For the QEMU-to-iOS boot path, read [ARCHITECTURE](docs/ARCHITECTURE.md). Known failures and their diagnostic steps are in [TROUBLESHOOTING](docs/TROUBLESHOOTING.md). The feasibility of emulating or working around the Secure Enclave Processor is analyzed in [SEP-FEASIBILITY](docs/SEP-FEASIBILITY.md).

## Layout

- `aio.sh`: root-level menu and command dispatcher.
- `bin/`: project build, firmware, VM preparation, patching, verification, run, and cleanup scripts.
- `docs/`: build instructions, architecture, current status, roadmap, and troubleshooting.
- `downloads/iPhone_5.5_12.1_16B92_Restore.ipsw`: original firmware input. The downloader creates this folder and fetches the IPSW when missing. Cleanup preserves it.
- `xnu-qemu-arm64-master/`: Aleph QEMU source; local Linux socket compatibility changes are versioned in `patches/`.
- `xnu-qemu-arm64-tools-master/`: Aleph driver, tunnel, and helper source.
- `darwin-xnu/`: XNU source at `xnu-4903.221.2`, used to build the Aleph block driver.
- `.tools/ldid`: pinned x86-64 Linux code-signing helper downloaded automatically from the Procursus release and checksum-verified.

Generated items such as `firmware/`, `hfs.main`, `hfs.sec`, `.cache/`, QEMU build output, and the compiled driver can be recreated. Third-party source trees and the IPSW are excluded from Git; their pinned source revisions and the QEMU patch are documented in [BUILD](docs/BUILD.md).

## Cleanup

`./aio.sh cleanup` or `./bin/cleanup-ios12-vm.sh` previews cleanup. Stop QEMU and unmount both HFS+ disks before applying it with `./aio.sh cleanup-apply` or `./bin/cleanup-ios12-vm.sh --apply`. The script preserves the IPSW, source trees, project scripts, docs, and `.tools/ldid`.

If generated Python bytecode is owned by another account, cleanup retries removing only those `__pycache__` directories with `sudo`.

## License

Original 12*86 code is licensed under MPL-2.0.
See [LICENSE](LICENSE).

Third-party components retain their respective licenses.
