# Architecture and boot flow

## Goal and host/guest split

12*86 runs an ARM64 iOS 12.1 guest on an x86-64 Linux host. QEMU's TCG software CPU emulation runs the Apple kernel; the host does not need Apple Silicon. The board target is the Aleph QEMU iPhone 6s Plus machine, identified by `n66ap` and S8000.

The project uses real firmware and userspace files extracted from the iOS 12.1 build 16B92 IPSW. The QEMU machine is only a partial device model. It can boot far enough for a shell and text output, but it does not reproduce all physical iPhone components.

## Main components

### QEMU board

`xnu-qemu-arm64-master/hw/arm/n66_iphone6splus.c` defines the board setup and loads the kernel, device tree, Aleph block-device driver, and disk images. The launcher enables a RAM framebuffer and connects a GTK display and serial/monitor interface.

The board source sets CPU `has_el3` to false. It has no Secure Enclave Processor (SEP), Apple GPU, or iPhone touchscreen model. The text RAM framebuffer is not an emulated iPhone display/input path.

The QEMU source has additional local changes in the guest socket and file descriptor bridge. They translate Darwin socket address structures and flags into Linux host forms and map host errors back into guest values. The guest TCP tunnel relies on this compatibility layer.

### Firmware inputs

`bin/prepare_firmware.py` reads the IPSW in `downloads/` and extracts:

- `kernelcache.release.n66`, decoded and LZSS-decompressed as the boot kernel.
- `DeviceTree.n66ap.im4p`, decoded as the board device tree.
- `048-32651-104.dmg`, the ramdisk payload.
- `048-31952-103.dmg`, the iOS system disk image, converted to raw form for APFS-FUSE.

The system DMG is an APFS disk. APFS-FUSE mounts it read-only on Linux; the preparation process copies its files into HFS+ images because the Aleph guest block driver expects HFS+ disks.

### Guest disks and driver

The generated `hfs.main` and `hfs.sec` images are each 6 GiB logical HFS+ images. The first holds the copied iOS system and patched launchd. The second is mounted by iOS as `/private/var`.

The Aleph block driver is built against the matching XNU headers and kernel symbols. It exposes two block devices to the guest machine. The first device contains the root system; the second contains writable data.

The preparation scripts add the expected fstab entries, link `/tmp` and `/var` through `/private/var`, create fallback launchd working directories, install an interactive Bash launchd job, and remove the keybag daemon job that requires SEP functionality. When helper compilation succeeds, they also install the tunnel and Dropbear jobs.

### Launch sequence

1. `run-ios12.sh` checks the two HFS+ filesystems.
2. QEMU creates the emulated n66 board, starts an ARM64 CPU, and loads the iOS kernel, device tree, and block driver.
3. The kernel sees the HFS+ system disk and starts patched launchd.
4. launchd starts the secondary-disk mount job and the console Bash job. The console is connected to `/dev/console`.
5. If installed, launchd also starts the guest TCP tunnel and Dropbear SSH server. The tunnel forwards host port 2222 to guest port 22.
6. The RAM framebuffer can show text. A normal SpringBoard UI still needs hardware services and devices that this machine does not model.

## Why a real SpringBoard session is blocked

The SEP is a separate security processor used by iOS services. The guest log reports SEP timeouts and SEPProcessing failures, and the QEMU board source contains no SEP model. Removing the keybag daemon job avoids one dependent startup path but does not emulate SEP functionality.

SpringBoard also depends on graphics and touch input. This project's RAM framebuffer can provide text, but there is no Apple GPU or touchscreen implementation. Adding missing application files to the HFS+ image cannot provide these devices. A later SpringBoard effort needs an emulation design for the hardware and services, not only additional disk preparation.
