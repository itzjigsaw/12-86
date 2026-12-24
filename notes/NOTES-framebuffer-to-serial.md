# Temporary notes: framebuffer console output → serial

> Working notes for the "send framebuffer output to serial" task.
> Created 2026-12-22. Delete (or fold into docs/) once the fix is finished.

## Goal

Most useful guest output (launchd messages, the root Bash shell, etc.) is drawn
to the RAM framebuffer (GTK window) instead of the serial console, so it has to
be transcribed by hand. Make that output appear on serial as plaintext.

## How console output works in this stack

Guest write path for the shell:

```
bash (launchd job, stdio = /dev/console)
  → /dev/console  (bsd/dev/arm/cons.c — indirect driver)
  → km driver     (bsd/dev/arm/km.c, km_tty[0], major 12)
  → kmputc/kmoutput → cnputcusr/cnputsusr
  → console ring → _cnputs
  → cons_ops[cons_ops_index].putc
       index 0 = _serial_putc → serial_putc → uart_putc (S3C/Exynos UART → QEMU -serial)
       index 1 = vcputc       → video console → RAM framebuffer (what GTK shows)
```

Key XNU facts (source: `darwin-xnu/` @ xnu-4903.221.2, close to the running
kernel's xnu-4903.222.5 per its build paths):

- `osfmk/console/serial_protos.h`: `SERIAL_CONS_OPS 0`, `VC_CONS_OPS 1`.
- `osfmk/console/serial_console.c`: `cons_ops_index` starts at `VC_CONS_OPS`;
  `switch_to_serial_console()` / `switch_to_video_console()` flip it.
- `osfmk/arm/arm_init.c` (boot path) parses the `serial` boot-arg:
  - `SERIALMODE_OUTPUT 0x1` → `switch_to_serial_console()` +
    `disableConsoleOutput = FALSE`
  - `SERIALMODE_INPUT 0x2` → starts the serial keyboard poll thread
    (`serial_keyboard_init()` in `osfmk/kern/startup.c`) feeding
    `cons_cinput()` into the console tty (this is how typing works).
  - `SERIALMODE_SYNCDRAIN 0x4` → synchronous UART draining (slow; avoid).
- `pexpert/arm/pe_kprintf.c`: `debug` boot-arg bit `DB_KPRT` (0x8) clears
  `disable_serial_output`, so `kprintf` writes straight to the UART via
  `PE_kputc = serial_putc`. That's the "some stuff" already on serial today.
- `osfmk/kern/printf.c` `consdebug_putc()`: when the console is *video*,
  kernel `printf` is mirrored to serial (`PE_kputc`) — but userspace writes to
  `/dev/console` (bash!) are NOT mirrored; they only go to the selected
  console ops. Hence: kernel messages on serial, shell output only on screen.

## Current boot-args (bin/run-ios12.sh)

```
kern-cmd-args=debug=0x8 kextlog=0xfff cpus=1 rd=disk0 serial=2
```

- `debug=0x8` = DB_KPRT → kprintf to UART (works today).
- `serial=2` = INPUT only → serial keyboard on, but console output stays on
  the **video** console → bash output lands in the framebuffer only. ← the bug

## Verification against the REAL kernel binary

`firmware/kernelcache.release.n66.out` (Mach-O arm64, XNU 4903.222.5):

- The `serial` boot-arg string lives at VA `0xfffffff007036838`
  (`__TEXT.__cstring`); exactly one code xref (adrp+add at `0xfffffff0071bad84`)
  feeding `PE_parse_boot_argn("serial", &serialmode, 4, 0)` at `0xfffffff0071bad94`.
- The same boot function does, right before: `PE_parse_boot_argn("debug",…)`
  → if bit 3 (DB_KPRT) → `disable_serial_output = 0`; then `serial_init()` →
  `PE_kputc = serial_putc` (fallback `cnputc` at `0xfffffff0071a0360`).
- When the parsed `serial` value has bit 0 set (`SERIALMODE_OUTPUT`), the
  kernel stores:
  - `0` → `0xfffffff007672d84`  (`cons_ops_index` := SERIAL_CONS_OPS)
  - `0` → `0xfffffff0075d6058`  (`disableConsoleOutput` := FALSE)
  (Confirmed: other kernel code stores `1` to `0xfffffff007672d84` to switch
  back to the video console, e.g. at `0xfffffff0071a5444`.)
- `serialmode` global: `0xfffffff00707d760` (`__DATA_CONST`).
- `PE_create_console()` runs after this and does NOT switch back to video in
  text mode (`initialize_screen(..., kPETextMode)` only touches
  `gc_graphics_boot`; the "no video → serial" path also stays serial).

So the running kernel honors `serial=3` exactly like the open-source code.

## The fix

`bin/run-ios12.sh`: change `serial=2` → `serial=3` (OUTPUT|INPUT) in
`kern-cmd-args`.

Expected result:

- ALL console output (kernel printf/panic messages, launchd, Bash shell,
  everything writing to /dev/console) goes out the emulated UART →
  `-serial mon:stdio` → host terminal, as plaintext.
- Typing still works (INPUT bit was already set; the Exynos UART model in QEMU
  (`exynos4210_uart_create` in n66_iphone6splus.c) is polled, no IRQ needed).
- Trade-off: the GTK framebuffer will stop updating with text (the video
  console is still initialized but no longer receives console output).
  Serial becomes the single source of truth — which is the point.
- Optional extras if ever needed: `drain_uart_sync` boot-arg / SYNCDRAIN bit
  0x4 forces synchronous UART output (slower; only for debugging early hangs).

## Test plan

1. Boot headless: same `-machine` args with `serial=3`, but
   `-display none -monitor none -serial file:/tmp/ios12-serial-test.log`.
2. Watch the log for kernel boot messages plus launchd/bash output (the part
   that used to be framebuffer-only).
3. Compare: previously serial only had kprintf-style kernel messages.

## Status

- [x] Root cause identified (serial=2 lacks the OUTPUT bit)
- [x] Verified parsing + console switch exist in the actual kernel binary
- [x] Apply fix to bin/run-ios12.sh (serial=2 → serial=3, with comment)
- [x] Added serial logging: `./aio.sh run --log[=PATH]` one-off, plus a
      persistent toggle in the aio Settings page (menu [13]) stored in
      `.aio.conf`; logs go to `logs/serial.log` (default) via QEMU
      `-chardev stdio,mux=on,signal=off,logfile=...` + `-serial chardev:...`
      + `-monitor chardev:...`, which keeps the interactive console and the
      Ctrl-A C monitor toggle. Verified live against the real QEMU 4.2.0
      binary (option parse, logfile creation, monitor output captured).
- [ ] Headless boot test with serial=3
- [ ] Update docs / delete these notes
