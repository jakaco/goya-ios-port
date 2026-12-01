# Milestones 1 and 2: PXA988 kernel, device tree and EFI loader

Status on 2026-11-30: **boots to the ramdisk's `login:` prompt on the tablet (Milestone 2 done).** launchd,
launchctl, the rc script and fsck all run; the console ends at `Darwin/BSD (iPhone) (console)` / `login:`
about 12 s after the loader. The card was wiped (one FAT32 partition, `scripts/format-card.sh`);
GoyaDarwinBoot is `\EFI\BOOT\BOOTARM.EFI`, so the firmware starts it by itself.

## Hardware runs (logs in `logs/device/`)

Most problems were things QEMU hides: its RAM starts zeroed, it has no caches, and its TLB model flushes more
than the hardware does.

| Boot | Result | Cause and fix |
|---|---|---|
| 1 | Panic in `pmap_create_sharedpage` (commpage alias at 0xFFFF4000 already mapped) | `arm_vm_init` never zeroed its identity, managed and high-vector L2 tables. Zeroed now. |
| 2 | Same panic | Capping kernel VA at 0xFFFEFFFF (kept) was not the cause; see boot 1. Also: doubled RAM-log characters (`consdebug_putc` also called `PE_kputc`). |
| 3 | Screen stops after `/dev (devfs)`, no reset | `kprintf` only goes to the RAM log, and a long press of Power loses it (TWRP's Linux writes its own log at 0x08100000). |
| 4 | Watchdog reset after ~255 s, log saved; uptime stuck at 1 s | The PE now arms the WDT itself (firmware measured it before its clock was on). `pxa_save_after=<s>` added. |
| 5 | Hang in the first `copyout` to init, interrupts off | Exec trace points and line timestamps added. |
| 6 | Early translation fault with kernel walks set to `0x5b` | Experiment; reverted. |
| 7 | `copyout` passes; panic: vm_object lock reads 0xffffffff | All user and kernel table walks now use the same TTBR attributes (`0x18`); `arm_context_switch` used `0x5b` for user tables. |
| 8 | launchd/dyld in user mode, then 1.1 million permission faults at one address | Free RAM is zeroed at boot (`pxa_zero_ram`, default on). |
| 9 | Faults gone; launchd silent | Stale TLB: user PTEs are entered without nG (global), so the per-ASID flush missed them after copy-on-write. PXA988 now flushes the whole TLB. |
| 10 | A new pthread stuck at its first instruction, cpsr 0xc1020130 (ThumbEE) | PC sampler added. `bsdthread_create` only zeroed the thread state and set cpsr for ARMPBA8/LEO. |
| 11 | **launchd → rc → fsck → `login:`** | The shared ARMPBA8/LEO iOS 7 fixes now include PXA988: thread state and cpsr, workqueue threads, stack hints, commpage CPU bytes (cache line 32 on the A9), `-3` timebase trap. |

Kernel changes from these runs (all `BOARD_CONFIG_PXA988`, except the table zeroing in `arm_vm_init`, which is
correct everywhere): `arm_vm_init.c` (zero stolen tables; zero free RAM), `pmap.c` (VA cap, full TLB flush with
a DSB first), `cpufunc-v7.s` (user TTB attributes), `printf.c`, `serial_console.c` (log dedupe),
`pthread_synch.c`, `commpage.c`, `traps_lo.s` (shared iOS 7 fixes), `pe_pxa988.c` (watchdog arming,
`pxa_save_after`, line timestamps, PC sampler for the first 30 s), `trap.c` (first 16 aborts and every 4096th
logged), `kern_exec.c` (`exectrace:` lines). The last four are bring-up instrumentation and can go once things
are stable.

**Still open:** `fsck_hfs` exits with SIGFPE (signal 8) on the first pass, exactly as in QEMU; the safe pass
then succeeds. "GetMasterBlock: Error 16 opening /dev/md0" also appears. No input yet (no UART, and the touch
and key drivers aren't written), so the `login:` prompt can't be used. `pxa_zero_ram` hides whichever early
structures are used uninitialized; finding them would allow turning it off. User mappings should get nG so
per-ASID flushes can come back.

**Boot-args:** `pxa_wdt=0` (no watchdog), `pxa_panic_wait=<s>` (default 20, 0 = forever), `pxa_save_after=<s>`
(save the log and reset after that many seconds; off by default), `pxa_zero_ram=0` (don't zero free RAM).

## What there is

| Piece | Where | Output |
|---|---|---|
| XNU for `BOARD_CONFIG_PXA988` | `src/xnu-hd2` (uncommitted, = `patches/xnu-hd2-pxa988.patch` on top of `patches/xnu-hd2-linux-build.patch`) | `build/xnu/obj/DEBUG_ARM_PXA988/mach_kernel` |
| goyawifi device tree | `devicetree/goyawifi.dtsi` | `build/boot/goyawifi/DeviceTree.bin` |
| `GoyaDarwinBoot.efi` | wt-rebase branch `ios/goya-darwin-boot`, `Platform/Samsung/GoyaWifiPkg/Application/GoyaDarwinBoot/` (uncommitted) | `build/goyadarwinboot/GoyaDarwinBoot.efi` |
| Card files | `scripts/stage-card.sh` | `build/card/darwin/` |

Rebuild (Git Bash, `MSYS_NO_PATHCONV=1 wsl -d Ubuntu -- bash /mnt/j/edk2-goyawifi/ios-port/scripts/<name>`):
`build-xnu.sh debug pxa988`, `build-devicetree.sh /mnt/j/edk2-goyawifi/ios-port/devicetree/goyawifi.dtsi
/mnt/j/edk2-goyawifi/ios-port/build/boot/goyawifi`, `build-goyadarwinboot.sh` (builds the wt-rebase working
tree, uncommitted changes included, with `$HOME/goya-edk2`), `stage-card.sh ["boot-args"]`.
Checks: `inspect-kernel.sh [PXA988]` (symbols, segments), `check-devicetree.py DeviceTree.bin`.

## Trying it on the tablet

1. In TWRP: `MSYS_NO_PATHCONV=1 bash scripts/push-card.sh` copies `build/card/darwin` to `\darwin\` on the
   card's FAT32 partition (`/sdpe`) and checks the hashes. `--reboot` leaves TWRP afterwards.
2. Reboot (`cd /; sync; umount /sdpe; busybox reboot`). The firmware starts `\EFI\BOOT\BOOTARM.EFI` by itself.
3. Expected: the XNU text console (`-v`), then launchd and the rc script, ending at `login:` after about 12 s.
   `kprintf` lines (exec, aborts, PE) only go to the RAM log, not the screen.
4. To get the log of a boot that didn't crash, boot with `pxa_save_after=60` (`stage-card.sh "<args>"`).
   A long press of Power loses the log: TWRP's Linux writes its own log at 0x08100000.
5. If it hangs, the watchdog resets the tablet (see below), the firmware saves the RAM log to
   `\goya\logs\boot-NNNN-*.txt` and starts TWRP: `adb pull` it. A small red square at the bottom right after
   the loader exits is `WinKernelFixupDxe` saying "this is not Windows", and is expected.

Boot-args: `boot-args.txt` (default `-v debug=0x14e rd=md0 cpus=1`). PXA988 extras: `pxa_wdt=0` (no
watchdog), `pxa_panic_wait=<s>` (seconds a panic stays on screen before the reset, default 20, 0 = forever),
`pxa_save_after=<s>`, `pxa_zero_ram=0` (see Hardware runs).

## Kernel: `pexpert/arm/pe_pxa988.c` and the board config

- **Config:** `PXA988` in `SUPPORTED_ARM_MACHINE_CONFIGS` and `ARCH_FLAGS_ARM_PXA988` (MakeInc.def),
  Cortex-A9 class (PlatformConfigs.h), `pe_pxa988.c` in `files.arm`, `machine_configuration`. No MASTER changes
  were needed. The A9 "automatic clock gating" CP15 c15 write in `locore.s` is skipped on PXA988 because the
  firmware may leave the CPU non-secure, where it is undefined.
- **Shared behaviour = the ARMPBA8 build that booted in QEMU:** VM_MAX_ADDRESS 0x40000000, the `hw_lock.s`
  waiter fix, the iOS 7 commpage alias, `ios7_compat.h` (iOS 7 ABI only with `ios7lab_vmabi=1`). The IOS7LAB
  tracing and the HD2/lab drivers are not built in.
- **Interrupts:** GIC v1, distributor 0xD1DFF000, CPU interface 0xD1DFE100 (mapped at its page + 0x100).
  Everything is disabled and cleared, SPIs go to CPU0, and only the timer (45) is enabled. A line nobody owns
  is masked when it fires. The legacy ICU outputs are masked (0xD4282114/0x144 = 3).
- **Timer:** MMP timer 0 at 3.25 MHz, the register sequences from `WinRT/HalExtMmpTimer`. Counter 1 is the
  free-running timebase (latch, 12 reads, then until two agree, never backwards, extended to 64 bits). Counter
  0 match is a 100 Hz tick (stop and re-arm after each match, as the vendor kernel does). `rtclock.c` gained
  two PXA988 fixes: `clock_get_system_nanotime` converts ticks to ns, as on LEO, and the tick-to-ns
  conversion no longer overflows after ~95 minutes at 3.25 MHz.
- **Console:** no UART. `PE_early_puts`, `kprintf` and every console character (`_cnputc`) go to the goyalog
  RAM log at 0x08100000. Before the VM is up, text goes into a 16 KB buffer in the kernel and is copied in
  once the log is mapped. If the loader already started the log (State = running), the kernel appends to it.
  `printf` also goes to the video console on the GOP framebuffer (`initialize_screen`, physical address with
  bit 0 set, as LEO does).
- **Panic:** text goes into the log's crash area. `Debugger()` calls `pxa988_panic_finish`, which marks the
  log "crash" with stop code `DARW`, waits `pxa_panic_wait` s, then does a watchdog reset (the
  `Pxa988ResetSystemLib` sequence). `PE_halt_restart` handles restart (watchdog reset) and halt (log
  "shutdown", watchdog off).
- **Watchdog hang guard:** the firmware measures the WDT before its clock is on (0 ticks/s) and leaves it
  off, so the PE turns the WDT clock on (WDTPCR), sets APRR.WDTR and arms it with the longest window. It
  measures 1733-1804 ticks/s on the tablet. The PE keeps it armed and feeds it from the 1 Hz uptime tick. After measuring the
  tick rate it shortens the window to 30 s, so a hang ends in a reset with a saved log.
- **CP14:** nothing to do. The kernel never accesses CP14 (only defines in `proc_reg.h`).

## Device tree: `devicetree/goyawifi.dtsi`

Built on `Skeleton.dtsi` (the `/chosen` defaults and 16 `MemoryMapReserved-N` placeholders). Root
`compatible` includes `AppleARM`, so `AppleARMPE` matches. `cpu0` is a Cortex-A9. `arm-io` has the GIC,
MMP timer (45), ICU, UART1 (59, disabled), GPIO (81, key GPIOs), MFPR, SDH1 microSD and SDH3 eMMC (71,
shared), TWSI1 with the BT532 touchscreen, TWSI2 (PMIC, disabled), the WDT and the GOP framebuffer.
Interrupt numbers come from the Windows RT DSDT. No node matches a built-in RealView/HD2 driver.

## Loader: `GoyaDarwinBoot.efi`

- Reads `\darwin\{mach_kernel, DeviceTree.bin, ramdisk.dmg (optional), boot-args.txt (optional)}` from the
  volume it was started from.
- Layout from physBase 0x17300000 (above the framebuffer): kernel segments at
  `physBase + (vmaddr - 0x80000000)` (slide 0, so no relocation), then the ramdisk, device tree and
  `boot_args`. `topOfKernelData` is the next 1 MiB boundary (the kernel's first L1 table goes there and must
  be zero). `memSize` = 0x40000000 − physBase. The region is reserved with `AllocatePages(AllocateAddress)`
  and zeroed, so the load stops cleanly if the firmware is using it.
- The ramdisk is entered by renaming the first `/chosen/memory-map` placeholder to `RAMDisk` = {phys, size}
  in the flattened tree, as iBoot does. No re-flattening is needed.
- `boot_args` v2: Video = GOP (base, PixelsPerScanLine × 4, 1024×600, depth 32), deviceTreeP virtual.
- Starts the goyalog (next boot number, State = running) and logs its own lines. If it fails before the jump
  it marks the log "shutdown" and returns to the shell.
- ExitBootServices, then `DarwinJump.S`: mask IRQ/FIQ, turn the D-cache off, clean and invalidate every
  cache level by set/way (edk2 202508 no longer has these helpers), turn off MMU, I-cache and branch
  prediction, invalidate the TLB, then `bx` to the entry with r0 = boot_args. It doesn't touch the stack
  once the cache is off. The PL310 is already off (the firmware disables it).
- Built from the DSC only, not added to the FD: the flash image and the Windows boot path are unchanged.

## Open points
- See "Still open" under Hardware runs.
- The firmware's log save names it "Windows boot N"; the text says xnu.
- Before `PE_init_SocSupport` (MMU on, no I/O mappings yet) there is no screen output; a hang that early
  shows only the loader's lines in the saved log.
- The PIE flag from Milestone 0 is still open.
