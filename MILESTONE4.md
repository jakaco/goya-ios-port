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

Measured: the first read test was 10 MiB in 3.9 s by the kernel's clock (2.7 MB/s), or 2.2 s by the log
timestamps. Those two clocks disagree; see "Still open". `CMD23 accepted` appears on the first
multi-block write.

## Card layout and root filesystem

`scripts/format-card.sh --yes-wipe-the-card` now makes two partitions (`--no-root` gives the old layout):

| | LBA | Type | Contents |
|---|---|---|---|
| p1 | 8192, 2 GiB | 0x0C FAT32 "DARWIN" | `\EFI\BOOT\BOOTARM.EFI`, `\EFI\Microsoft\Boot\BCD`, `\goya\logs`, `\darwin\...` (unchanged) |
| p2 | rest of the card | 0xAF Apple_HFS | root filesystem (`disk0s2`) |

- `scripts/build-rootfs.sh [MB]` (WSL) copies `build/ramdisk/ramdisk.dmg` (the debug ramdisk plus our
  overlay, a raw HFS+ volume) to `build/rootfs/root.hfs`. It grows the volume to 1024 MB with
  libdmg-hfsplus's `hfsplus <img> grow`.
- `scripts/push-root.sh` (Git Bash, tablet in TWRP) checks that mmcblk1 is the SD card and that MBR
  entry 2 is type 0xAF and big enough. It pushes the image through the FAT partition and checks the sha256,
  writes it to `mmcblk1p2` with `dd`, reads it back and checks again. 1 GiB takes about 7 minutes,
  mostly the adb push.
- Boot-args for root on the card: `-v debug=0x14e rd=disk0s2 cpus=1 serial=2 goya_sd_rw=1`.
  `stage-card.sh` still defaults to `rd=md0` (the ramdisk), because a card without a written p2 would wait
  for its root device forever.

The boot goes like this:

1. `BSD root: disk0s2, major 14, minor 2`, then the root is mounted read-only.
2. `/etc/rc.boot` and `rc.goya` run.
3. launchd runs fsck. The first pass still dies with SIGFPE, as on the ramdisk, and the "safe fsck" pass
   checks or repairs the volume.
4. `mount -uw /`, then `login:`.

After `grow`, and after any reset without a clean unmount, fsck reports "Volume header needs minor repair"
and fixes it. That is the normal state of a non-journaled HFS+ volume that wasn't unmounted.

## Writes and `sync`

The debug ramdisk's launchd has no periodic `update` job. Written data stays in the buffer cache until
something syncs. Boots 26–27 lost a file because the timed watchdog reset (`pxa_save_after`) came 18 s
after the write with no sync. With `sync` the data was on the card (boots 28–29). New key preset, also
used by autotype: `date >> /var/root/boots.txt; sync; cat /var/root/boots.txt`. Until there is a
periodic sync, run `sync` before pulling the power.

`pxa_autotype` now types `root`, `uname -a`, the `boots.txt` preset and `mount`.

## Not done

- **eMMC (SDH3, 0xD4281000).** It holds the tablet's own system: S-Boot, the UEFI firmware, Android and
  TWRP. A write there can brick the tablet. When it's needed, add it read-only first: the same core, 8-bit,
  `clk-delay 15` as in `Pxa988SdhciDxe`, and MMC instead of SD initialisation (CMD1 and EXT_CSD), which
  sdcore doesn't do yet.
- **DMA and interrupts.** SDMA through a bounce buffer is already in sdcore; it needs physically
  contiguous memory from IOKit and the GIC line for SDH1.
- **Hot plug and card-change detection.**

## Still open

- **The clock mismatch** (from Milestone 3) shows up here too: kernel timings run about 1.8× the log
  timestamps. `IODelay` and the sdcore timeouts use the kernel clock, so if that clock is the fast one,
  every SD timeout is shorter than intended. Check this before relying on long timeouts.
- **The first fsck pass SIGFPE** is unchanged.

## Run it

```
scripts/build-xnu.sh debug pxa988
scripts/build-ramdisk.sh
scripts/build-rootfs.sh 1024                       # WSL
scripts/stage-card.sh "-v debug=0x14e rd=disk0s2 cpus=1 serial=2 goya_sd_rw=1"
scripts/format-card.sh --yes-wipe-the-card         # once; Git Bash, MSYS_NO_PATHCONV=1, TWRP
scripts/push-root.sh                               # Git Bash, MSYS_NO_PATHCONV=1, TWRP
```

The patch against xnu-hd2 is `patches/xnu-hd2-pxa988.patch` (29 files, the new driver included).
