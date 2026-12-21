#!/usr/bin/env python3
"""Apply the iOS 12.1 launchd patch used by Aleph's QEMU recipe."""

from __future__ import annotations

import shutil
import struct
import subprocess
import sys
import tempfile
import os
from pathlib import Path


LAUNCHD_VA = 0x10002FB18
EXPECTED_INSTRUCTION = bytes.fromhex("f4 07 9f 1a")  # cset w20, ne
PATCHED_INSTRUCTION = bytes.fromhex("34 00 80 52")  # mov w20, #1
BACKUP_SUFFIX = ".ios12-qemu-original"
LAUNCHD_IDENTIFIER = "com.apple.xpc.launchd"
LC_SEGMENT_64 = 0x19
MH_MAGIC_64 = 0xFEEDFACF


def macho_file_offset(data: bytes, address: int) -> int:
    if len(data) < 32:
        raise ValueError("launchd is too small to be a Mach-O executable")

    magic, = struct.unpack_from("<I", data, 0)
    if magic != MH_MAGIC_64:
        raise ValueError(f"unexpected launchd Mach-O magic: 0x{magic:08x}")

    ncmds, = struct.unpack_from("<I", data, 16)
    cursor = 32
    for _ in range(ncmds):
        if cursor + 8 > len(data):
            raise ValueError("launchd has a truncated Mach-O load command")
        command, command_size = struct.unpack_from("<II", data, cursor)
        if command_size < 8 or cursor + command_size > len(data):
            raise ValueError("launchd has an invalid Mach-O load command")

        if command == LC_SEGMENT_64:
            if command_size < 72:
                raise ValueError("launchd has a truncated LC_SEGMENT_64 command")
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from(
                "<QQQQ", data, cursor + 24
            )
            if vmaddr <= address < vmaddr + vmsize:
                offset = fileoff + address - vmaddr
                if address - vmaddr >= filesize or offset + 4 > len(data):
                    raise ValueError("launchd patch address is outside file-backed data")
                return offset

        cursor += command_size

    raise ValueError(f"launchd has no file-backed segment at 0x{address:x}")


def run() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {Path(sys.argv[0]).name} /mounted/system/sbin/launchd", file=sys.stderr)
        return 2

    launchd = Path(sys.argv[1])
    ldid = os.environ.get("IOS12_LDID") or shutil.which("ldid")
    if not launchd.is_file():
        print(f"ERROR: launchd is missing: {launchd}", file=sys.stderr)
        return 1
    if not ldid:
        print("ERROR: ldid is required to re-sign the patched launchd.", file=sys.stderr)
        return 1
    if not Path(ldid).is_file():
        print(f"ERROR: ldid was not found: {ldid}", file=sys.stderr)
        return 1

    backup = launchd.with_name(launchd.name + BACKUP_SUFFIX)
    if not backup.exists():
        shutil.copy2(launchd, backup)

    original = backup.read_bytes()
    offset = macho_file_offset(original, LAUNCHD_VA)
    if original[offset : offset + 4] != EXPECTED_INSTRUCTION:
        print(
            "ERROR: the backup launchd does not contain the expected iOS 12.1 "
            f"instruction at 0x{LAUNCHD_VA:x}; left it unchanged.",
            file=sys.stderr,
        )
        if launchd.read_bytes()[offset : offset + 4] == PATCHED_INSTRUCTION:
            print("The live launchd already has the patch.")
        return 1

    live = bytearray(launchd.read_bytes())
    live_instruction = bytes(live[offset : offset + 4])
    if live_instruction == EXPECTED_INSTRUCTION:
        live[offset : offset + 4] = PATCHED_INSTRUCTION
    elif live_instruction != PATCHED_INSTRUCTION:
        print(
            "ERROR: launchd at the patch address is neither the expected original "
            "nor the patched instruction; left it unchanged.",
            file=sys.stderr,
        )
        return 1

    try:
        with tempfile.TemporaryDirectory(prefix="ios12-launchd-") as temp_dir:
            entitlements = Path(temp_dir) / "launchd-entitlements.plist"
            extracted = subprocess.run(
                [ldid, "-e", str(backup)],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            entitlements.write_bytes(extracted.stdout)

            launchd.write_bytes(live)
            subprocess.run(
                [
                    ldid,
                    f"-S{entitlements}",
                    f"-I{LAUNCHD_IDENTIFIER}",
                    str(launchd),
                ],
                check=True,
            )
    except (OSError, subprocess.CalledProcessError) as error:
        shutil.copy2(backup, launchd)
        print(f"ERROR: failed to patch or re-sign launchd: {error}", file=sys.stderr)
        return 1

    print(f"Patched and re-signed {launchd}")
    print(f"Original launchd backup: {backup}")
    return 0


if __name__ == "__main__":
    raise SystemExit(run())
