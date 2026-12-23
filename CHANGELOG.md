# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Releases are tagged `vMAJOR.MINOR.PATCH`; the current version is in [`VERSION`](VERSION).

Versions 0.1.0 and 0.2.0 are retroactive milestone tags on the project's
existing history: they were pushed before versioning was adopted, and the
tags mark those earlier update rounds without rewriting any history.
0.3.0 is the first release cut with this scheme in place.

## [Unreleased]

## [0.3.0] - 2026-12-23

Minor bump over 0.2.0: it adds new user-facing functionality (serial console
routing and plaintext logging) plus significant SSH reliability fixes, without
breaking existing workflows. The project does not claim a stable 1.0 contract
yet, so this release is deliberately not 1.0.0.

### Added

- Semantic versioning: this file, the root `VERSION`, and `vMAJOR.MINOR.PATCH`
  release tags.
- Serial console routing: the guest boots with `serial=3` (OUTPUT|INPUT) so all
  `/dev/console` output (launchd, Bash, kernel printf) appears as plaintext on
  the serial console instead of only in the framebuffer window
  (`bin/run-ios12.sh`).
- Plaintext serial logging: `./aio.sh run --log[=PATH]` (or
  `bin/run-ios12.sh --log[=PATH]`) records everything the guest prints to
  `logs/serial.log` while the console stays interactive; keystrokes are not
  logged and the file is truncated at each start.
- Settings page in the aio menu (option 13) that persistently toggles serial
  logging via `.aio.conf`; when enabled, every Run VM also writes
  `logs/serial.log` (`aio.sh`).
- Dropbear and TCP tunnel launchd jobs now write stdout/stderr to
  `/dev/console`, so guest SSH diagnostics reach the serial console/log
  instead of `/dev/null`; `bin/verify-ios12-guest.py` asserts this
  (`bin/prepare-ios12-vm.sh`, `bin/patch-ios12-vm.sh`).
- Pre-mount Dropbear host-key fallback: an identical host-key copy is
  installed at the main disk's `/private/var/dropbear/`, so Dropbear's
  `RunAtLoad` always finds a readable key even when it starts before
  `mount_sec` mounts the data disk.
- `patches/0002-tcp-tunnel-send-eagain-retry.patch`: the guest TCP tunnel no
  longer tears down connections on transient `send()` failures (EAGAIN or
  short writes) — the root cause of SSH sessions closing during key
  exchange. `bin/download-required-files.sh` applies it to fresh checkouts
  and self-heals existing unpatched trees; `bin/prepare-tcp-tunnel.sh`
  refuses to build against an unpatched tree.
- `docs/SSH_INVESTIGATION.md`: full root-cause analysis (tunnel EAGAIN abort,
  Dropbear host-key/mount race, suppressed diagnostics), evidence, changes,
  tests, and the on-device verification runbook.

### Fixed

- SSH connections to the iOS 12.1 guest closing right after the banner and
  KEXINIT, before authentication.
- Dropbear `Service exited with abnormal code: 1` at boot (host-key vs.
  `/private/var` mount race).

## [0.2.0] - 2026-12-21

Retroactive milestone: the project became properly licensed and its setup
fully self-contained.

### Added

- Project contribution info in the README (`e93daaa`).
- Mozilla Public License 2.0 (`c19ded1`) and matching README license details
  (`eec205c`).
- Automatic download of the pinned ldid code-signing helper during setup
  (`ce3a4ba`), so a fresh clone no longer needs a manual ldid install.

## [0.1.0] - 2026-12-20

Retroactive milestone: initial project bootstrap and input acquisition.

### Added

- Initial 12*86 project repository: the `aio.sh` menu/command dispatcher and
  the build, firmware, guest-tools, VM prepare/patch/run, and cleanup scripts
  with their docs (`0d85473`).
- `bin/download-required-files.sh`: fetches the iOS 12.1 IPSW and the pinned
  QEMU/tools/XNU source trees when missing (`6c0f8e1`).
- Cleanup handling for protected bytecode caches (`62df3e3`).

[Unreleased]: https://github.com/itzjigsaw/12-86/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/itzjigsaw/12-86/releases/tag/v0.3.0
[0.2.0]: https://github.com/itzjigsaw/12-86/releases/tag/v0.2.0
[0.1.0]: https://github.com/itzjigsaw/12-86/releases/tag/v0.1.0
