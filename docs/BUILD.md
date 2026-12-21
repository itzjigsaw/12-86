# Build and setup

This guide describes the current x86-64 Linux setup. The scripts are written for an Arch-based host and use `yay` or `paru` for several packages.

## Requirements

The full setup needs:

- A C build toolchain, `make`, `pkgconf`, Python 3, GLib, Pixman, and zlib for QEMU.
- `qemu-img` for IPSW disk conversion.
- `llvm-nm` for XNU kernel symbols.
- `aarch64-none-elf-gcc` and `aarch64-none-elf-objcopy` for the Aleph block-device driver.
- `apfs-fuse`, `hfsprogs` (`mkfs.hfsplus`, `fsck.hfsplus`), Linux HFS+ support, and `rsync` for disk preparation.
- `clang`, `ld64.lld`, `git`, and `dropbearkey` for the guest TCP tunnel and SSH host key.
- `curl` and `sha256sum` to download and verify the pinned project-local `.tools/ldid` signer.

On Arch Linux, these package names are used by the current setup:

```sh
sudo pacman -S --needed base-devel pkgconf glib2 pixman zlib python qemu-img llvm clang lld dropbear
yay -S --needed aarch64-none-elf-gcc-bin apfs-fuse-git hfsprogs rsync
```

Use `paru` in place of `yay` if that is the installed AUR helper. `prepare-ios12-vm.sh` installs the cross compiler, APFS-FUSE, HFS tools, and rsync when it finds either helper. It does not install the QEMU build dependencies or the tunnel compiler tools for you.

The Linux kernel must have HFS+ support available. The preparation scripts try `modprobe hfsplus` and stop if the filesystem is unavailable. Scripts should run as the normal user; they call `sudo` for package and disk operations.

Allow at least 15 GiB free for the preparation script. More is useful because firmware extraction creates a multi-GiB raw image, QEMU compiles in-tree, and temporary disk copies are used. The two HFS+ images are each 6 GiB logically and are sparse.

## Full setup

From the project root:

```sh
./aio.sh install
```

This downloads missing inputs and pinned source trees, builds QEMU, and prepares the VM. It does not boot the VM. When it finishes, start the guest with:

```sh
./aio.sh run
```

The installation command stops on an error. It does not overwrite existing `hfs.main` or `hfs.sec`; use the patch action for existing disks.

## Restore third-party source trees

The root Git repository intentionally excludes the IPSW and the large upstream QEMU, Aleph tools, and Apple XNU source trees. These source revisions match the source archives used to prepare this workspace:

- Aleph QEMU: `2694993f9281a8678d519704c3cd29d4c9d39415`
- Aleph QEMU tools: `92fd8db223d48b57724605b1cb5d6d691f10d69d`
- Apple XNU: tag `xnu-4903.221.2`

The downloader performs these steps automatically, including downloading the pinned Procursus `ldid` x86-64 Linux release into `.tools/ldid` when it is missing. Run it directly to create `downloads/`, fetch a missing IPSW, restore absent source trees, and prepare the signing helper:

```sh
./aio.sh download
```

The IPSW comes from the Apple URL supplied for this project:

```text
http://updates-http.cdn-apple.com/2018FallFCS/fullrestores/091-91479/964118EC-D4BE-11E8-BC75-A45C715A3354/iPhone_5.5_12.1_16B92_Restore.ipsw
```

It is stored at `downloads/iPhone_5.5_12.1_16B92_Restore.ipsw`. Interrupted transfers keep a `.part` file and resume on the next run. A legacy copy in the project root is moved into `downloads/`. Firmware extraction uses this location by default.

For manual source restoration, fetch these revisions and apply the tracked socket patch:

```sh
git clone https://github.com/alephsecurity/xnu-qemu-arm64.git xnu-qemu-arm64-master
git -C xnu-qemu-arm64-master fetch --depth 1 origin 2694993f9281a8678d519704c3cd29d4c9d39415
git -C xnu-qemu-arm64-master checkout --detach FETCH_HEAD
(cd xnu-qemu-arm64-master && git apply ../patches/0001-linux-guest-socket-compat.patch)

git clone https://github.com/alephsecurity/xnu-qemu-arm64-tools.git xnu-qemu-arm64-tools-master
git -C xnu-qemu-arm64-tools-master fetch --depth 1 origin 92fd8db223d48b57724605b1cb5d6d691f10d69d
git -C xnu-qemu-arm64-tools-master checkout --detach FETCH_HEAD

git clone --depth 1 --branch xnu-4903.221.2 \
  https://github.com/apple/darwin-xnu.git darwin-xnu
```

The current workspace already has these source directories. The downloader preserves existing source trees and does not clone over them. The QEMU patch is generated against the pinned Aleph QEMU revision above.

## Individual commands

### Build the host QEMU binary

```sh
./bin/build-qemu.sh
```

The script configures `xnu-qemu-arm64-master` with:

```sh
cd xnu-qemu-arm64-master
./configure \
  --target-list=aarch64-softmmu \
  --disable-capstone \
  --disable-pie \
  --disable-slirp \
  --disable-libnfs \
  --disable-nettle \
  --disable-werror
make -j2
cd ..
```

The script defaults to two jobs to limit memory use. Override with, for example, `QEMU_BUILD_JOBS=4 ./bin/build-qemu.sh`. The resulting binary is `xnu-qemu-arm64-master/aarch64-softmmu/qemu-system-aarch64`.

The QEMU source tree includes local edits in `hw/arm/guest-socket.c`, `hw/arm/guest-fds.c`, `hw/arm/guest-services.c`, and `include/hw/arm/guest-services/fds.h`. Do not replace or reset these edits when rebuilding.

### Extract firmware

The default input is `downloads/iPhone_5.5_12.1_16B92_Restore.ipsw`. If it is missing, the firmware script downloads it first:

```sh
python3 bin/prepare_firmware.py
```

An alternate input path can be supplied:

```sh
python3 bin/prepare_firmware.py /path/to/iPhone_5.5_12.1_16B92_Restore.ipsw
```

Firmware extraction is also performed by `bin/prepare-ios12-vm.sh` when required outputs are missing. It extracts the n66 kernelcache and device tree, decodes the ramdisk payload, copies the system DMG, and uses `qemu-img` to make a raw image for APFS-FUSE.

### Prepare a new VM

```sh
./bin/prepare-ios12-vm.sh
```

This prepares the iOS userland archive and TCP tunnel, checks or clones XNU tag `xnu-4903.221.2`, generates `symbols.nm`, builds the Aleph block driver, copies the iOS system into HFS+, creates the data disk, installs launchd jobs, removes the SEP-dependent keybag daemon job, and patches launchd. The output disks are `hfs.main` and `hfs.sec`.

The iOS userland archive is downloaded from a pinned Git commit and checked against a Git blob hash. The tunnel uses the iOS 12.1.2 SDK from a pinned repository commit. The generated tunnel and Dropbear host key are stored under `.cache/`, then copied into the guest disks. `prepare-tcp-tunnel.sh` also downloads and verifies `.tools/ldid` when run separately.

The driver build performed by the script is equivalent to:

```sh
llvm-nm firmware/kernelcache.release.n66.out > symbols.nm
XNU_SOURCES="$PWD/darwin-xnu" \
KERNEL_SYMBOLS_FILE="$PWD/symbols.nm" \
QEMU_DIR="$PWD/xnu-qemu-arm64-master" \
NUM_BLOCK_DEVS=2 \
make -C xnu-qemu-arm64-tools-master/aleph_bdev_drv
```

It produces `xnu-qemu-arm64-tools-master/aleph_bdev_drv/bin/aleph_bdev_drv.bin`.

### Patch existing disks

Only run this while QEMU is stopped:

```sh
./bin/patch-ios12-vm.sh
```

It preens and mounts existing HFS+ images, repairs launchd directories and symlinks, installs or updates the guest tools and launchd jobs, then verifies the disk layout. It refuses to replace the images.

### Run the VM

```sh
./bin/run-ios12.sh
```

The launcher checks both HFS+ images with `fsck.hfsplus -p` and starts QEMU with 6 GiB RAM, GTK display, and the serial monitor. It requires the QEMU binary, decoded kernel and device tree, block driver, and both HFS+ images.

In the QEMU terminal, press Ctrl+A and then C to switch between serial and monitor. At the monitor prompt, enter `quit` to stop QEMU. Ctrl+C at the guest serial shell goes to iOS and should not be used as the QEMU stop command.

## Guest verification

`bin/verify-ios12-guest.py` expects paths to mounted system and data disks plus an SSH-enabled flag:

```sh
python3 bin/verify-ios12-guest.py /mount/system /mount/data 1
```

Use `0` instead of `1` if the SSH/tunnel files were not installed. The verifier checks the disk layout, required directories, launchd jobs, and launchd patch backup. It also reports whether the SpringBoard and SEPProcessing binaries are present.

## Cleanup

```sh
./aio.sh cleanup          # preview only
./aio.sh cleanup-apply    # remove generated project files
```

Stop QEMU and ensure neither disk is mounted first. Cleanup preserves the IPSW, source trees and their local edits, all project scripts and documentation, and `.tools/ldid`. It removes generated firmware, VM disks, caches, QEMU build products, driver outputs, and project Python bytecode caches.

If Python bytecode was created by a privileged run and is not removable by the normal user, cleanup retries only those generated cache directories with `sudo`.
