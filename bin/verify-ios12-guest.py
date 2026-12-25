#!/usr/bin/env python3
"""Verify the files and launchd jobs installed on the mounted guest disks.

Usage: verify-ios12-guest.py SYSTEM_MOUNT DATA_MOUNT SSH_ENABLED(0|1) [APFS_ROOT]

When APFS_ROOT (the mounted IPSW system volume root) is given, the script
also runs the M1 source-integrity audit: every path on the APFS source must
exist on the prepared disks (the system disk, except /private/var which lives
on the data disk). This catches framework/file copy losses in the restore
pipeline (roadmap risk R4). The M1 audit proved the iOS 12.1 16B92 firmware
is cache-only for system dylibs: ASEProcessing.framework (and every other
system framework binary) ships ONLY inside dyld_shared_cache_arm64, so its
absence on disk is expected firmware behavior, not a pipeline loss — see
notes/NOTES-M1-implementation.md §A2-§A3.

The guest clock cannot be checked from mounted disks (it is a runtime
property); guest-side runtime verification lives in bin/verify-ios12-runtime.sh.
"""

from __future__ import annotations

import os
import plistlib
import sys
from pathlib import Path

from patch_ios12_launchd import (
    EXPECTED_INSTRUCTION,
    LAUNCHD_VA,
    PATCHED_INSTRUCTION,
    macho_file_offset,
)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(f"ERROR: {message}")


def read_plist(path: Path) -> dict:
    try:
        with path.open("rb") as file:
            value = plistlib.load(file)
    except (OSError, plistlib.InvalidFileException) as error:
        raise SystemExit(f"ERROR: cannot read launchd plist {path}: {error}") from error
    require(isinstance(value, dict), f"launchd plist is not a dictionary: {path}")
    return value


def walk_paths(root: Path) -> set:
    """Return relative POSIX paths of every entry under root (root itself excluded)."""
    paths = set()
    for dirpath, dirnames, filenames in os.walk(root):
        base = Path(dirpath)
        for name in dirnames + filenames:
            paths.add((base / name).relative_to(root).as_posix())
    return paths


# M1: the iOS 12.1 16B92 firmware is cache-only for system dylibs. These
# paths are verified to exist at runtime references but are EXPECTED to be
# absent from disk (their code lives in dyld_shared_cache_arm64). Documented
# in notes/NOTES-M1-implementation.md §A2.
CACHE_ONLY_EXPECTED_ABSENT = (
    "System/Library/PrivateFrameworks/ASEProcessing.framework/ASEProcessing",
)

# M1: intentional source-vs-disk differences (prepare-ios12-vm.sh removes
# these on purpose). Anything else missing from the disks is a pipeline loss
# and fails the audit.
INTENTIONAL_SOURCE_REMOVALS = {
    # SEP-dependent keybag daemon; removed by prepare-ios12-vm.sh and asserted
    # absent below.
    "System/Library/LaunchDaemons/com.apple.mobile.keybagd.plist",
}


def verify_source_integrity(main: Path, data: Path, apfs_root: Path) -> None:
    """M1 audit: the prepared disks must contain every APFS source path.

    The system disk comparison excludes private/var (moved to the data disk);
    the data disk comparison covers it. Additions on the disks (iosbinpack,
    plists, tunnel, containers/Bundle/Application, HFS+ artifacts that exist
    on both sides) are fine — only losses fail.
    """
    require(apfs_root.is_dir(), f"APFS source root is not a directory: {apfs_root}")
    source_all = walk_paths(apfs_root)
    source_system = {p for p in source_all if not p.startswith("private/var/")}
    source_var = {p for p in source_all if p.startswith("private/var/")}

    disk_system = walk_paths(main)
    disk_data = walk_paths(data)

    lost_system = source_system - disk_system - INTENTIONAL_SOURCE_REMOVALS
    lost_var = {p[len("private/var/"):] for p in source_var} - disk_data
    if lost_system or lost_var:
        all_lost = sorted(lost_system | {f"private/var/{p}" for p in lost_var})
        details = "; ".join(all_lost[:20])
        more = "" if len(all_lost) <= 20 else f" (+{len(all_lost) - 20} more)"
        raise SystemExit(
            f"ERROR: {len(all_lost)} source path(s) missing from the prepared disks "
            f"(restore-pipeline loss): {details}{more}"
        )
    print(
        f"Source-integrity audit passed: all {len(source_system)} system + {len(source_var)} /private/var "
        f"APFS source paths present on the disks (removals allow-listed: {len(INTENTIONAL_SOURCE_REMOVALS)})."
    )


def verify(main: Path, data: Path, ssh_enabled: bool) -> None:
    expected_fstab = [
        "/dev/disk0 / hfs ro 0 1",
        "/dev/disk1 /private/var hfs rw,nosuid,nodev 0 2",
    ]
    fstab = (main / "etc/fstab").read_text().splitlines()
    require(fstab == expected_fstab, "the guest fstab does not match the two-disk layout")

    for link, targets in (
        (main / "tmp", {"/private/var/tmp", "private/var/tmp"}),
        (main / "var", {"/private/var", "private/var"}),
    ):
        require(link.is_symlink(), f"expected an iOS symlink at {link}")
        require(link.readlink().as_posix() in targets, f"unexpected target for {link}")

    required_directories = (
        main / "AppleInternal/Library/LaunchDaemons",
        data / "tmp",
        data / "run",
        data / "mobile/Library/Caches",
        # M1: Apple's rsynced /private/var skeleton ships everything else the
        # goal-listed structure needs; containers/Bundle/Application is the
        # installd app-install target its skeleton lacks (added by prepare).
        data / "containers/Bundle/Application",
        data / "root",
        data / "db",
        data / "installd",
        data / "networkd",
        data / "preferences",
        data / "Keychains",
        data / "folders",
        data / "vm",
        data / "staged_system_apps",
    )
    for directory in required_directories:
        require(directory.is_dir(), f"required guest directory is missing: {directory}")

    # M1: ownership of the /private/var structure (rsync --numeric-ids must
    # have preserved Apple's uids/gids; see NOTES-M1-implementation.md §B2).
    for path, (uid, gid) in (
        (data / "mobile", (501, 501)),
        (data / "root", (0, 0)),
        (data / "db", (0, 0)),
        (data / "containers", (0, 0)),
        (data / "containers/Bundle/Application", (0, 0)),
    ):
        stat = path.stat()
        require(
            (stat.st_uid, stat.st_gid) == (uid, gid),
            f"{path} ownership is {stat.st_uid}:{stat.st_gid}, expected {uid}:{gid}",
        )

    bash = main / "iosbinpack64/bin/bash"
    require(bash.is_file() and bash.stat().st_size > 0, "the guest bash binary is missing")
    require(bash.stat().st_mode & 0o111, "the guest bash binary is not executable")

    daemons = main / "System/Library/LaunchDaemons"
    mount_sec = read_plist(daemons / "mount_sec.plist")
    require(
        mount_sec.get("ProgramArguments") == ["/sbin/mount", "/private/var"],
        "mount_sec does not mount the data disk at /private/var",
    )
    require(
        not (daemons / "com.apple.mobile.keybagd.plist").exists(),
        "the SEP-dependent keybag daemon is still enabled",
    )
    require("HighPriorityIO" not in mount_sec, "mount_sec contains an unsupported launchd key")

    bash_job = read_plist(daemons / "bash.plist")
    require(
        bash_job.get("ProgramArguments") == ["/iosbinpack64/bin/bash"],
        "the console Bash job has the wrong executable",
    )
    require(bash_job.get("StandardInPath") == "/dev/console", "Bash is not attached to the console")

    if ssh_enabled:
        tunnel = main / "bin/tunnel"
        dropbear = main / "iosbinpack64/usr/local/bin/dropbear"
        host_key = data / "dropbear/dropbear_rsa_host_key"
        ecdsa_host_key = data / "dropbear/dropbear_ecdsa_host_key"
        require(tunnel.is_file() and tunnel.stat().st_size > 0, "the guest TCP tunnel is missing")
        require(dropbear.is_file() and dropbear.stat().st_size > 0, "the guest Dropbear binary is missing")
        require(host_key.is_file() and host_key.stat().st_size > 0, "the Dropbear host key is missing")
        # Dropbear 2016.74 only compares the client's first 19 host-key
        # algorithms; modern OpenSSH puts ssh-rsa 21st, so the ECDSA key
        # (offered 12th) is what makes KEX succeed. See SSH_INVESTIGATION.md §4.4.
        require(
            ecdsa_host_key.is_file() and ecdsa_host_key.stat().st_size > 0,
            "the Dropbear ECDSA host key is missing",
        )
        tunnel_job = read_plist(daemons / "tcptunnel.plist")
        dropbear_job = read_plist(daemons / "dropbear.plist")
        require(
            tunnel_job.get("ProgramArguments") == ["/bin/tunnel", "2222:127.0.0.1:22"],
            "the TCP tunnel launchd job has the wrong arguments",
        )
        require(
            dropbear_job.get("ProgramArguments", [None])[0]
            == "/iosbinpack64/usr/local/bin/dropbear",
            "the Dropbear launchd job has the wrong executable",
        )
        require(
            "/private/var/dropbear/dropbear_ecdsa_host_key"
            in dropbear_job.get("ProgramArguments", []),
            "the Dropbear launchd job does not load the ECDSA host key",
        )
        require(
            dropbear_job.get("StandardErrorPath") == "/dev/console",
            "the Dropbear launchd job does not log stderr to the console",
        )
        require(
            tunnel_job.get("StandardErrorPath") == "/dev/console",
            "the TCP tunnel launchd job does not log stderr to the console",
        )
        # Dropbear's RunAtLoad can win the race against mount_sec, so the main
        # disk must carry a pre-mount copy of the host key at the -r path.
        fallback_host_key = main / "private/var/dropbear/dropbear_rsa_host_key"
        require(
            fallback_host_key.is_file() and fallback_host_key.stat().st_size > 0,
            "the pre-mount Dropbear host key fallback is missing",
        )
        fallback_ecdsa_host_key = main / "private/var/dropbear/dropbear_ecdsa_host_key"
        require(
            fallback_ecdsa_host_key.is_file()
            and fallback_ecdsa_host_key.stat().st_size > 0,
            "the pre-mount Dropbear ECDSA host key fallback is missing",
        )

    launchd = main / "sbin/launchd"
    backup = main / "sbin/launchd.ios12-qemu-original"
    require(launchd.is_file() and backup.is_file(), "the launchd binary or its backup is missing")
    current = launchd.read_bytes()
    original = backup.read_bytes()
    offset = macho_file_offset(current, LAUNCHD_VA)
    require(current[offset : offset + 4] == PATCHED_INSTRUCTION, "launchd patch bytes are not installed")
    original_offset = macho_file_offset(original, LAUNCHD_VA)
    require(
        original[original_offset : original_offset + 4] == EXPECTED_INSTRUCTION,
        "launchd backup does not contain the expected original iOS 12.1 instruction",
    )

    print("Guest disk layout, launchd plists, console Bash job, and launchd patch checks passed.")
    # M1: daemons/binaries that reference the cache-only frameworks at runtime
    # must be present (they are on-disk executables, unlike the frameworks).
    for relpath in (
        "usr/libexec/xpcproxy",
        "usr/libexec/installd",
        "System/Library/Frameworks/Accounts.framework/accountsd",
    ):
        path = main / relpath
        require(path.is_file() and path.stat().st_size > 0, f"required guest binary is missing: {relpath}")
    for relpath in CACHE_ONLY_EXPECTED_ABSENT:
        if (main / relpath).exists():
            print(
                f"WARNING: {relpath} exists on disk although the 16B92 firmware is cache-only for it; "
                "this is not firmware content (see NOTES-M1-implementation.md §A2)."
            )
    springboard = main / "System/Library/CoreServices/SpringBoard.app/SpringBoard"
    if springboard.is_file() and springboard.stat().st_mode & 0o111:
        print("SpringBoard executable is present.")
    else:
        print("WARNING: SpringBoard executable is missing; no graphical SpringBoard can start.")
    sep = main / "System/Library/PrivateFrameworks/SEPProcessing.framework/SEPProcessing"
    if sep.is_file() and sep.stat().st_size > 0:
        print("SEPProcessing executable is present.")
    else:
        print("WARNING: SEPProcessing is absent; its launchd service cannot start.")


def main_cli() -> int:
    if len(sys.argv) not in (4, 5) or sys.argv[3] not in {"0", "1"}:
        print(
            f"Usage: {Path(sys.argv[0]).name} SYSTEM_MOUNT DATA_MOUNT SSH_ENABLED(0|1) [APFS_ROOT]",
            file=sys.stderr,
        )
        return 2
    verify(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3] == "1")
    if len(sys.argv) == 5:
        verify_source_integrity(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[4]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main_cli())
