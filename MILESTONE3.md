# Milestone 3: a root shell on the tablet's screen

**Status: done (2026-11-30).** The SM-T110 boots winocm's xnu-hd2 with the darwin-on-arm debug ramdisk. It
runs `/etc/rc.boot` plus our `/etc/rc.goya` report, and getty shows `login:` on the framebuffer console.
The volume keys and Home type `root`, and a `-sh-4.0#` prompt follows. `uname -a`, `ps ax` and
`sh /etc/rc.goya` then run from that shell (boots 21 and 22, `logs/device/run21`, `run22`).

## Console input: the keys

There is no UART, USB keyboard or touchscreen driver yet. With `serial=2`, the kernel polls `uart_getc`
every 16 ms (`serial_keyboard_poll`) and feeds the console tty, while output stays on video. On PXA988,
`uart_getc` is `PXA988_getc` in `pexpert/arm/pe_pxa988.c`, and it reads the three key GPIOs instead of a
UART:

| Key | GPIO (bank 0, GPLR 0xD4019000, active low) | Action |
|---|---|---|
| Volume Up | 1 | next preset: ^U (kill line), then its text |
| Volume Down | 2 | previous preset |
| Home | 13 | Enter |

The presets are `root`, `uname -a`, `ls -l /`, `ps ax`, `df`, `mount`, `uptime`, `sysctl hw`, `ioreg -w0`,
`sh /etc/rc.goya`, `clear` and `exit`. Logging in is: Volume Up once (`root`), then Home. The root account
has no password on the debug ramdisk. Power sits behind the 88PM822 PMIC over I2C and isn't used.

Keys held at boot are ignored, and a level must be seen on two polls in a row (debounce).

Boot-args:
- `pxa_keys=0` turns the key reader off.
- `pxa_autotype=<s>` (bring-up, for unattended runs): from uptime `<s>`, types `root`, `uname -a`, `ps ax`
  and `sh /etc/rc.goya`, each followed by Enter, 4 s apart, through the same queue the keys use. Combine it
  with `pxa_save_after=<s>` to get the whole session in the saved log.

## Scripted rc

- `ramdisk/overlay/etc/rc.goya` prints a report: uname, sw_vers, `sysctl hw.*`, uptime, mount, df, `ps ax`,
  `ioreg -w0` and the keys hint.
- `scripts/build-ramdisk.sh` copies `src/ramdisk/ramdisk.dmg`. It inserts
  `[ -f /etc/rc.goya ] && /bin/sh /etc/rc.goya` before `exit 0` in `/etc/rc.boot`, adds `rc.goya` and
  writes `build/ramdisk/ramdisk.dmg`. It uses planetbeing's `hfsplus` tool, built by
  `scripts/build-hfsplus.sh` into `toolchain/bin/hfsplus`, because WSL has no HFS+.
- `scripts/stage-card.sh` takes `build/ramdisk/ramdisk.dmg` when it exists. The default boot-args are
  `-v debug=0x14e rd=md0 cpus=1 serial=2`.

## The getty bug: CPU time read as uptime

Boot 11 reached `login:`. Once rc.goya made rc.boot ~6 s longer, getty instead exited with status 1 every
10 s (launchd's KeepAlive respawn), before it printed anything.

1. A per-syscall trace of getty showed the last calls were `setrlimit(RLIMIT_CPU, 60 s)`, then asl's
   gettimeofday/sysctl/getuid/getgid, then exit. That matches getty's `timeoverrun()` SIGXCPU handler:
   `syslog`, then `exit(1)`.
2. A log line in `dosetrlimit` showed getty's CPU time as 83 s at 18 s of uptime.
3. The cause is in `osfmk/arm/etimer.c`. On every board except LEO, `timer_grab()` returned
   `*(uint64_t *)timer`. On 32-bit ARM the first field of `struct timer` is `tstamp`, not the counter, so
   every thread CPU time read as "time of the last dispatch". That is roughly the uptime, so once a process
   started more than 60 s after the timebase began, `setrlimit(RLIMIT_CPU, 60)` raised SIGXCPU at once.
   (QEMU boots never got that late; boot 11 was just early enough.)
4. Fix: PXA988 uses the LEO split read and update (`low_bits`, `high_bits`, `high_bits_check` with
   barriers). getty now shows 0.7 s of CPU time.

A related cleanup: the MMP free-running counter has counted since power-on, through the firmware and the boot
menu. `PXA988_get_timebase` now subtracts the count at `PXA988_timebase_init`, so `mach_absolute_time`
starts at 0 as it does on QEMU.

## Other kernel changes made during this milestone

- `bsd/kern/kern_exit.c`: `procexit: pid N (name) status 0x...` for every exiting process (PXA988 only), so
  respawn loops show up in the saved log.
- `bsd/kern/kern_exec.c`: `exectrace:` checkpoints, from the hunt for an exec hang.
- The getty syscall trace and the `rlimcpu:` line were temporary and have been removed.

## Still open

- The first fsck_hfs pass dies with SIGFPE (status 0x800). It takes several thousand data aborts at
  pc 0x117cb8 first (`abort #12288`, and so on). The "safe fsck" pass that follows works.
- `mach_absolute_time` runs ahead of the 100 Hz log timestamps (getty's `now` was ~68 s at log time 18 s).
  One of the two clocks is mis-scaled. Check `rtc_configure(MMP_TIMER_HZ)` against the real counter rate
  (3.25 MHz assumed) and against whether ticks are lost.
- The key presets are a stopgap until the BT532 touchscreen (TWSI1) and an on-screen keyboard, or the
  Milestone 4+ drivers.

## Run it

```
scripts/build-xnu.sh debug pxa988
scripts/build-ramdisk.sh
scripts/stage-card.sh "-v debug=0x14e rd=md0 cpus=1 serial=2"
```

Copy `build/card/darwin/*` to `\darwin\` on the card and boot GoyaDarwinBoot.efi from the firmware's boot
menu. At `login:` press Volume Up, then Home. The patch against xnu-hd2 is
`patches/xnu-hd2-pxa988.patch` (25 files).
