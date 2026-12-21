#!/usr/bin/env python3
"""Extract the iPhone 6s Plus payloads needed by the Aleph iOS 12.1 QEMU fork."""

from __future__ import annotations

import argparse
import plistlib
import subprocess
import sys
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
TOOLS = ROOT / "xnu-qemu-arm64-tools-master" / "bootstrap_scripts"
IPSW_NAME = "iPhone_5.5_12.1_16B92_Restore.ipsw"


def read_der_item(data: bytes, offset: int) -> tuple[int, bytes, int]:
    """Return (tag, value, next_offset) for one DER item."""
    if offset >= len(data):
        raise ValueError("unexpected end of DER data")
    tag = data[offset]
    offset += 1
    if offset >= len(data):
        raise ValueError("missing DER length")

    first_length = data[offset]
    offset += 1
    if first_length < 0x80:
        length = first_length
    else:
        count = first_length & 0x7F
        if count == 0 or count > 8 or offset + count > len(data):
            raise ValueError("invalid DER length")
        length = int.from_bytes(data[offset : offset + count], "big")
        offset += count

    end = offset + length
    if end > len(data):
        raise ValueError("DER item extends past end of data")
    return tag, data[offset:end], end


def decode_im4p(data: bytes, expected_type: str) -> bytes:
    tag, sequence, end = read_der_item(data, 0)
    if tag != 0x30 or end != len(data):
        raise ValueError("expected one complete IM4P DER sequence")

    fields: list[tuple[int, bytes]] = []
    offset = 0
    while offset < len(sequence):
        field_tag, value, offset = read_der_item(sequence, offset)
        fields.append((field_tag, value))

    if len(fields) < 4:
        raise ValueError("IM4P has fewer than four fields")
    if fields[0][1].decode("ascii", "replace") != "IM4P":
        raise ValueError("input is not an IM4P")
    if fields[1][1].decode("ascii", "replace") != expected_type:
        raise ValueError(f"expected IM4P type {expected_type!r}")
    if fields[3][0] != 0x04:
        raise ValueError("IM4P payload is not an OCTET STRING")
    return fields[3][1]


def copy_member(archive: zipfile.ZipFile, name: str, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    with archive.open(name) as source, destination.open("wb") as target:
        while chunk := source.read(8 * 1024 * 1024):
            target.write(chunk)


def write_member(archive: zipfile.ZipFile, name: str, destination: Path) -> bytes:
    with archive.open(name) as source:
        data = source.read()
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(data)
    return data


def validate_ipsw(archive: zipfile.ZipFile) -> None:
    """Reject a restore image for a different iOS build or iPhone board."""
    try:
        manifest = plistlib.loads(archive.read("BuildManifest.plist"))
    except (KeyError, plistlib.InvalidFileException) as error:
        raise ValueError("IPSW has no readable BuildManifest.plist") from error

    if manifest.get("ProductVersion") != "12.1" or manifest.get("ProductBuildVersion") != "16B92":
        raise ValueError(
            "expected iOS 12.1 build 16B92, got "
            f"{manifest.get('ProductVersion')} build {manifest.get('ProductBuildVersion')}"
        )
    if "iPhone8,2" not in manifest.get("SupportedProductTypes", []):
        raise ValueError("the IPSW does not support the iPhone 6s Plus (iPhone8,2)")

    board_configs = {
        identity.get("Info", {}).get("DeviceClass", "").lower()
        for identity in manifest.get("BuildIdentities", [])
    }
    if "n66ap" not in board_configs:
        raise ValueError("the IPSW has no n66ap iPhone 6s Plus build identity")

    required_members = {
        "kernelcache.release.n66",
        "Firmware/all_flash/DeviceTree.n66ap.im4p",
        "048-32651-104.dmg",
        "048-31952-103.dmg",
    }
    missing = sorted(required_members.difference(archive.namelist()))
    if missing:
        raise ValueError("IPSW is missing required files: " + ", ".join(missing))


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Extract iOS 12.1 iPhone 6s Plus boot files from the local IPSW."
    )
    parser.add_argument(
        "ipsw",
        nargs="?",
        type=Path,
        default=None,
        help=f"IPSW path (default: downloads/{IPSW_NAME}; downloaded if missing)",
    )
    args = parser.parse_args()
    if args.ipsw is None:
        subprocess.run([str(ROOT / "bin" / "download-required-files.sh")], check=True)
        ipsw = ROOT / "downloads" / IPSW_NAME
    else:
        ipsw = args.ipsw.expanduser().resolve()
        if not TOOLS.is_dir():
            subprocess.run([str(ROOT / "bin" / "download-required-files.sh")], check=True)
    if not ipsw.is_file():
        parser.error(f"IPSW not found: {ipsw}")
    if not TOOLS.is_dir():
        parser.error(f"support scripts not found: {TOOLS}")

    sys.path.insert(0, str(TOOLS))
    from decompress_lzss import decompress_lzss

    firmware = ROOT / "firmware"
    firmware.mkdir(exist_ok=True)
    with zipfile.ZipFile(ipsw) as archive:
        validate_ipsw(archive)
        kernel_asn = write_member(
            archive,
            "kernelcache.release.n66",
            firmware / "kernelcache.release.n66.im4p",
        )
        kernel_compressed = decode_im4p(kernel_asn, "krnl")
        (firmware / "kernelcache.release.n66.asn1decoded").write_bytes(
            kernel_compressed
        )
        kernel = decompress_lzss(kernel_compressed)
        if not kernel:
            raise ValueError("kernel LZSS decompression failed")
        (firmware / "kernelcache.release.n66.out").write_bytes(kernel)

        dtree_im4p = write_member(
            archive,
            "Firmware/all_flash/DeviceTree.n66ap.im4p",
            firmware / "DeviceTree.n66ap.im4p",
        )
        dtree = decode_im4p(dtree_im4p, "dtre")
        (firmware / "DeviceTree.n66ap.im4p.out").write_bytes(dtree)

        ramdisk_im4p = write_member(
            archive,
            "048-32651-104.dmg",
            firmware / "048-32651-104.dmg.im4p",
        )
        ramdisk = decode_im4p(ramdisk_im4p, "rdsk")
        (firmware / "048-32651-104.dmg.out").write_bytes(ramdisk)

        system_dmg = firmware / "048-31952-103.dmg"
        copy_member(archive, "048-31952-103.dmg", system_dmg)

    # The IPSW system image is a DMG containing a GPT/APFS disk. Keep a raw
    # copy for inspection; Aleph's guest driver cannot use this as hfs.main.
    system_raw = firmware / "048-31952-103.raw"
    if not system_raw.exists():
        subprocess.run(
            [
                "qemu-img",
                "convert",
                "-p",
                "-f",
                "dmg",
                "-O",
                "raw",
                "-S",
                "4k",
                str(system_dmg),
                str(system_raw),
            ],
            check=True,
        )
    subprocess.run(
        [
            "qemu-img",
            "compare",
            "-f",
            "dmg",
            "-F",
            "raw",
            str(system_dmg),
            str(system_raw),
        ],
        check=True,
    )

    print(f"Extracted iPhone 6s Plus iOS 12.1 boot payloads to {firmware}")
    for path in sorted(firmware.iterdir()):
        if path.is_file():
            print(f"{path.name}: {path.stat().st_size:,} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
