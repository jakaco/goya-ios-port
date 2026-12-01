# Milestone 4: storage (microSD) and root from the card

**Status: microSD done (2026-12-01); eMMC not started on purpose.** XNU drives the SM-T110's microSD slot.
It sees the MBR partitions and mounts its root filesystem from the card's second partition with
`rd=disk0s2`. launchd's fsck and `mount -uw /` work, and files written from the shell survive a reboot
(boots 24–29, `logs/device/run24` … `run29`).

## The driver: `IOS7GoyaSDHC`

`iokit/Drivers/KernelBuiltIn/ARM/AppleARMPlatform/IOS7GoyaSDHC.cpp` (PXA988 only) is an
`IOBlockStorageDevice` for SDH1 (0xD4280000). `AppleARMPE::start` creates it through
`ios7goya_register_sd()`, which also loads the three in-kernel storage personalities that the QEMU PL181
driver uses: `IOBlockStorageDriver`, `IOFDiskPartitionScheme` and `IOMediaBSDClient`. The kernel's own
storage stack then publishes `disk0`, `disk0s1`, `disk0s2` and the `rdisk` nodes.

- **SD core:** `goya_sdcore.inc` is an unchanged copy of goyasdhc's `sdcore.c` (`WinRT/drivers/goyasdhc/`
  in edk2-goyawifi), the protocol and SDHCI code the Windows RT driver uses on this tablet. The XNU side
  only supplies the register macros (`OSSynchronizeIO` around each access), `IODelay` and `kprintf`. That
  brings in the quirks already found on hardware:
  - the GPIO 11 card detect forced through Host Control 1;
  - the firmware's 52 MHz base clock (26 MHz high speed, 4-bit);
  - CMD6 high-speed switching;
  - CMD23 before multi-block writes, for the lost transfer-complete interrupt;
  - retries with slow-down and card re-initialisation.
- **Transfers:** polled PIO, no IRQ and no DMA. Requests go through a 64 KiB bounce buffer, at most 128
  blocks per controller command, synchronously under a lock, and complete exactly once.
- **Firmware state it relies on:** S-Boot and UEFI's `Pxa988SdhciDxe` leave the SDH clocks, the MMC1 pads
  and the card supplies (LDO4/LDO5) on. The driver resets the controller and the card and starts again from
  400 kHz.
- **No hot plug.** The card found at boot is the medium; with no card (GPIO 11 high) there is no driver.
- **Boot-args:**
  - `goya_sd=0`: leave the slot alone.
  - `goya_sd_rw=1`: allow writes. The default is read-only (the medium reports write-protected), so a
    ramdisk boot never writes to the card.

Measured: the read test is 10 MiB in 3.9 s (2.7 MB/s, polled PIO). The kernel's clock is the right one;
the log timestamps used to run slow (see "Fixed since"). `CMD23 accepted` appears on the first
multi-block write.

## Card layout and root filesystem

`scripts/format-card.sh --yes-wipe-the-card` now makes two partitions (`--no-root` gives the old layout):

| | LBA | Type | Contents |
|---|---|---|---|
| p1 | 8192, 2 GiB | 0x0C FAT32 "DARWIN" | `\EFI\BOOT\BOOTARM.EFI`, `\EFI\Microsoft\Boot\BCD`, `\goya\logs`, `\darwin\...` (unchanged) |
| p2 | after p1, `ROOT_MB` (default 1024) | 0xAF Apple_HFS | root filesystem (`disk0s2`) |

p2 must be exactly the volume's size: HFS+ keeps its alternate volume header in the partition's
second-to-last sector, and fsck looks for it there.

- `scripts/build-rootfs.sh [MB]` (WSL) copies `build/ramdisk/ramdisk.dmg` (the debug ramdisk plus our
  overlay, a raw HFS+ volume) to `build/rootfs/root.hfs`. It grows the volume to 1024 MB with
  libdmg-hfsplus's `hfsplus <img> grow`.
- `scripts/push-root.sh` (Git Bash, tablet in TWRP) checks that mmcblk1 is the SD card and that MBR
  entry 2 is type 0xAF and big enough. If p2 is bigger than the image, it shrinks MBR entry 2's length to
  match; nothing else on the card changes. It pushes the image gzip-compressed (about 15 MB) through the
  FAT partition and runs `gzip -t`, then decompresses it onto `mmcblk1p2`, reads it back and checks the
  sha256. 1 GiB takes under 3 minutes, mostly the 1 GiB `dd` at about 18 MB/s.
- Boot-args for root on the card: `-v debug=0x14e rd=disk0s2 cpus=1 serial=2 goya_sd_rw=1`.
  `stage-card.sh` still defaults to `rd=md0` (the ramdisk), because a card without a written p2 would wait
  for its root device forever.

The boot goes like this:

1. `BSD root: disk0s2, major 14, minor 2`, then the root is mounted read-only.
2. `/etc/rc.boot` and `rc.goya` run.
3. launchd runs fsck. The quick check (`fsck -q`) exits with code 8, which fsck words as "EXITED WITH
   SIGNAL 8"; it is not a signal (status 0x800). The "safe fsck" pass (`fsck -fy`) then checks the volume,
   finds it OK and marks it clean. See "Still open".
4. `mount -uw /`, then `login:`.

After `grow`, and after any reset without a clean unmount, fsck reports "Volume header needs minor repair"
and fixes it. That is the normal state of a non-journaled HFS+ volume that wasn't unmounted.

Timings (run 37, log timestamps): BSD root at 5.8 s, `Welcome to Darwin` at 13.1 s, end of the report at
41.5 s, `login:` at 58.7 s.

## Writes and `sync`

The debug ramdisk's launchd has no periodic `update` job. Written data stays in the buffer cache until
something syncs. Boots 26–27 lost a file because the timed watchdog reset (`pxa_save_after`) came 18 s
after the write with no sync. With `sync` the data was on the card (boots 28–29). New key preset, also
used by autotype: `date >> /var/root/boots.txt; sync; cat /var/root/boots.txt`.

The ramdisk overlay now adds a launchd job,
`/System/Library/LaunchDaemons/com.goya.update.plist`. It runs `while :; do sleep 30; sync; done`, so at
most 30 s of writes are lost on a reset (run 37 shows it in `ps ax`). Run `sync` yourself before pulling the
power if the last 30 s matter.

`pxa_autotype=<s>` types `root`, `uname -a`, `ps ax` and the `boots.txt` preset, 4 s apart, starting at
<s> seconds. With the current boot, use 70 or later: `login:` appears at about 59 s.

## Not done

- **eMMC (SDH3, 0xD4281000).** It holds the tablet's own system: S-Boot, the UEFI firmware, Android and
  TWRP. A write there can brick the tablet. When it's needed, add it read-only first: the same core, 8-bit,
  `clk-delay 15` as in `Pxa988SdhciDxe`, and MMC instead of SD initialisation (CMD1 and EXT_CSD), which
  sdcore doesn't do yet.
- **DMA and interrupts.** SDMA through a bounce buffer is already in sdcore; it needs physically
  contiguous memory from IOKit and the GIC line for SDH1.
- **Hot plug and card-change detection.**

## Fixed since the first pass

- **Clock mismatch.** `mach_absolute_time` (the free-running 3.25 MHz MMP counter) was right all along.
  The log timestamps and the RAM log's `Uptime` counted 100 Hz tick interrupts, and each tick is re-armed
  after its interrupt, so they ran slow, up to about 8× during boot. Both now come from
  `PXA988_get_timebase`, and so do the once-a-second watchdog feed, `pxa_save_after` and `pxa_autotype`.
- **Watchdog rate.** The WDT counter's rate differs from boot to boot: 256, 320 and 750 ticks/s were seen.
  It is measured over the first feeds against the timebase, and the log prints the ticks and
  milliseconds, so each boot's 30 s window is right.
- **Slow console.** Each scroll of the 1024×600 console repaints the whole screen from the text buffer,
  which takes about 0.25 s. Once the screen was full, every output line cost that much. Two changes:
  - The framebuffer is mapped Normal non-cacheable (write-combined) instead of strongly ordered.
    `io_map` now honours `VM_WIMG_WCOMB`, because `pmap_map_bd` and `pmap_enter` ignore the cache flags.
    On its own this did not measurably help.
  - Jump scrolling: a line feed at the bottom of a full-screen scroll region scrolls half a screen
    (18 lines). `goya_jumpscroll=<n>` sets the jump; 1 restores one-line scrolling. Scroll regions set by
    full-screen programs keep one-line scrolling.

  BSD root went from 12.2 s to 5.8 s and the end of the report from 80 s to 41 s.
- **Missing periodic sync:** fixed by `com.goya.update`, above.
- **push-root speed:** 7 min to under 3 min, gzip through the FAT partition.

## Still open

- **The fsck quick check exits 8.** Its debug output (`fsck_hfs -d -q`) shows it reads the volume header,
  logs that `ioctl(_IOR,'d',80,8)` (DKIOCGETTHROTTLEMASK) is unsupported and that the
  `kern.progressmeter` sysctls are missing, and exits 8 without a message. It still did after p2 was
  sized to the volume. Not yet known which of these, or the volume never being unmounted cleanly,
  causes it. The safe fsck that follows always passes, so this costs about 3 s per boot. Next step:
  answer DKIOCGETTHROTTLEMASK in `IOMediaBSDClient`, or read fsck_hfs's quick-check code
  (diskdev_cmds-528).
- **General CPU speed.** A console repaint of about 2.4 MB taking 0.25 s is slow for this CPU. The kernel's
  linear map is set up write-through (`l2_map_linear_range`, `MMU_TEXCB_CA_WT_NWA`). Whether the Cortex-A9's L1
  data cache caches write-through memory at all is unverified; if it does not, kernel data accesses are
  effectively uncached. Worth checking before Milestone 5.

## Run it

```
scripts/build-xnu.sh debug pxa988
scripts/build-ramdisk.sh
scripts/build-rootfs.sh 1024                       # WSL
scripts/stage-card.sh "-v debug=0x14e rd=disk0s2 cpus=1 serial=2 goya_sd_rw=1"
scripts/format-card.sh --yes-wipe-the-card         # once; Git Bash, MSYS_NO_PATHCONV=1, TWRP
scripts/push-root.sh                               # Git Bash, MSYS_NO_PATHCONV=1, TWRP
```

The patch against xnu-hd2 is `patches/xnu-hd2-pxa988.patch` (31 files, the new driver included).
