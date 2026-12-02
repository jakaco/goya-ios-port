# Handoff: an older iOS on the Samsung SM-T110 (goyawifi)

What this tablet already runs, what is known about its hardware, what the two reference projects actually
contain, and a recommended plan for booting an iOS userland on it. Written 2026-11-30 from the edk2-goyawifi
project (UEFI + Windows RT port). Claims about outside projects are marked **verified** (read in their source)
or **claimed** (README only).

---

## 0. Ground rules for whoever picks this up

- **Work on the J: drive.** Everything for this project lives on J:, and new work belongs there too:
  - repository: `J:\edk2-goyawifi`;
  - active worktree (branch `smp`): `J:\edk2-goyawifi\wt-rebase`;
  - this handoff and the iOS port work: `J:\edk2-goyawifi\ios-port`;
  - downloads, IPSWs, decrypted root filesystems, toolchains and build output: subfolders of
    `J:\edk2-goyawifi\ios-port` (for example `ipsw\`, `rootfs\`, `toolchain\`, `build\`).

  Don't put clones, IPSWs (1–2 GB each) or build trees on C:. Temporary scratch files are the only
  exception.
- **There is no UART JIG cable.** The serial console on micro-USB (619 kΩ JIG) is **not available**, so
  don't plan any step around a serial log or serial input. The debug channels that do work:
  1. **The screen.** Draw text straight into the framebuffer at `0x17000000` (1024×600, 32 bpp) from the
     first instruction on. The UEFI DEBUG build already does this (8×19 font, see `PxaUartSerialPortLib`).
     XNU needs the same in its earliest `kprintf` path (an "early framebuffer console"). Take a photo of the
     screen when it hangs.
  2. **The RAM log at `0x08100000`.** This RAM survives a warm reset. After a watchdog reset, the firmware
     saves it to `\goya\logs\boot-NNNN-*.txt` on the card's FAT32 partition and reboots into TWRP, where
     `adb pull` gets it. Make XNU's `kprintf`/panic path write into this ring (format: `WinRT/drivers/goyalog`)
     and arm the PXA WDT, so a hang turns into a saved log.
  3. **adb in TWRP** to swap kernels, device trees, ramdisks and flags on the card without taking it out.
     The tablet's adb serial is `47900ae3dafbd000`. From Git Bash, use `MSYS_NO_PATHCONV=1`. To leave TWRP:
     `cd /; sync; umount /sdpe; busybox reboot`.
  4. **QEMU** (Milestone 0) for everything that can be tested off the device; there, a serial console is fine.

  There is no USB host (so no USB keyboard either). The volume keys and Home are the only input until touch
  works.

---

## 1. Recommendation in one paragraph

Use **winocm's darwin-on-arm XNU** (the base of xnu-hd2, Darwin 13, uniprocessor ARMv7) as the kernel, add a
**PXA988 platform expert** modelled on its APQ8060 (GIC) and RealView (SP804-style timer) files, and load it
from the **existing UEFI firmware** with a small EFI loader that builds `boot_args` and an Apple device tree.
First goal: verbose boot to `launchd` and a shell from a ramdisk. For the UI, take the userland from the
**iPad 2 (iPad2,1, Wi-Fi) IPSW**, which is the closest Apple device (dual Cortex-A9, 1024×768). Target
**iOS 6.1.3** first because its kernel is Darwin 13, the same as this XNU. Move to **iOS 7.1.2** once
xnu-hd2's iOS 7 compatibility work is understood. The hardest part is graphics, not the kernel: no Apple GPU
driver exists for the PXA986's Vivante GC1000, so SpringBoard needs a software OpenGL ES path at first.
Later, the GC1000 can be driven the way the owner's mainline Linux port drives it with etnaviv (§5.5).
**Read §5.5 before writing any driver.** The owner's Linux 7.3 port and LineageOS 14.1 port already have
working, tested drivers for almost every part of this tablet.

---

## 2. The tablet

| | |
|---|---|
| Device | Samsung Galaxy Tab 3 Lite 7.0 Wi-Fi, SM-T110, codename `goyawifi` |
| SoC | Marvell PXA986 (PXA988 family), 2× Cortex-A9 r0p?, MIDR `0x410fc09x`, 1.2 GHz class |
| RAM | 1 GiB LPDDR2, physical base 0 (see reserved regions below) |
| Display | 1024×600, LCD + DSI + VX5B3D bridge set up by S-Boot; framebuffer `0x17000000`, a8r8g8b8 (BGRA), 32 bpp |
| GPU | Vivante GC1000. Open driver: etnaviv GLES2 in the owner's mainline Linux port (§5.5). Closed: the stock Android 4.2 blobs used by the LineageOS 14.1 port |
| Storage | eMMC 7456 MB on SDH3; microSD on SDH1 |
| Wi-Fi | Marvell 88W8777 on SDIO (SDH2) |
| Touch | Zinitix BT532, I²C address 0x20 on TWSI1, INT = GPIO94 (pull-up) |
| PMIC | Marvell 88PM822 on TWSI2 (pages 0x30 base / 0x31 power) |
| Charger | SMB328; no fuel gauge (battery % from voltage via 88PM822 GPADC) |
| Keys | Vol Up, Vol Down, Home (GPIO / keypad), Power (88PM822 ONKEY) |
| Debug UART | UART1 `0xD4017000` (115200 8N1 over micro-USB with a 619 kΩ JIG). **Not usable: no JIG cable.** Debug through the screen and the RAM log (§0) |

### Register map (from `Silicon/Marvell/Pxa988Pkg/Include/Pxa988.h`)

| Block | Address | Notes |
|---|---|---|
| GIC distributor | `0xD1DFF000` | A9 MPCore GIC (v1) |
| GIC CPU interface | `0xD1DFE100` | **not page aligned**; map the page `0xD1DFE000` and add 0x100 |
| SCU | `0xD1DFE000` | |
| L2 (PL310) | `0xD1DFB000` | the firmware leaves it **off**; keep it off at first |
| MMP timer 0 | `0xD4014000` | 3.25 MHz APB timer, IRQ SPI 13 (GIC ID 45) |
| APBC / APBC-P | `0xD4015000` / `0xD403B000` | peripheral clocks |
| GPIO / MFPR | `0xD4019000` / `0xD401E000` | |
| TWSI2 (PMIC) | `0xD4037000` | |
| WDT | `0xD4080000` | used for reset |
| SDH1 / SDH2 / SDH3 | `0xD4280000` / `0xD4280800` / `0xD4281000` | microSD / SDIO Wi-Fi / eMMC, SDHCI with PXAv3 quirks, base clock 52 MHz |
| ICU | `0xD4282000` | legacy interrupt unit: global IRQ/FIQ outputs must stay masked (`0xD4282114/144`) |
| APMU / CIU / MPMU | `0xD4282800` / `0xD4282C00` / `0xD4050000` | power, CPU1 release (`CIU_WARM_RESET_VECTOR`, `APMU_CC2_AP`) |
| USB | `0xD4208000` (EHCI `+0x100`), PHY `0xD4207000` | ChipIdea; host mode does **not** work in UEFI. **Device mode works in the owner's Linux port** (configfs gadget, RNDIS networking to Windows); see `pxa98x-usb.c` (§5.5) |

### Reserved physical memory

| Range | Use |
|---|---|
| `0x00000000-0x000FFFFF` | OBM / BootROM |
| `0x06000000-0x080FFFFF` | modem (CP) carve-out, hardware protected by S-Boot. **Touching it faults.** |
| `0x08100000-0x0817FFFF` | ramoops; the firmware and Windows use it as a persistent boot log |
| `0x10008000-0x10207FFF` | UEFI firmware image |
| `0x17000000-0x17257FFF` | framebuffer |

XNU's ARM `boot_args` describes **one** contiguous range (`physBase`, `memSize`). Either start XNU's range
above the framebuffer (`0x17300000`…`0x3FFFFFFF`, about 670 MB, simplest), or add reserved-range support to
`arm_vm_init.c`.

---

## 3. What already works on this tablet (reuse it)

- **UEFI firmware** (this repo). It boots from the KERNEL partition through Samsung's S-Boot, which stays in
  place, and can also be started with `fastboot boot` from the goyawifi U-Boot port. It provides a GOP on
  S-Boot's framebuffer, GIC, timer, eMMC and microSD (FAT/NTFS readable), keys, an on-screen DEBUG log, a
  diagnostics app, ACPI and a DT for Linux. **This is the place to load XNU from.**
- **Windows RT 8.0 (8520)** boots from microSD with touch, keys, battery, SD storage, both cores and **Wi-Fi**.
  Every driver in `WinRT/drivers/` is a working, commented reference for how the hardware behaves:
  - `goyatouch`: TWSI1 + Zinitix BT532 init, interrupt clearing, bus recovery.
  - `goyasdhc`: SDHCI on SDH1, including the CMD23 fix for stalled multi-block writes and the clock steps.
  - `goyabatt`: SMB328 charging, the watchdog poll, battery voltage → percentage.
  - `goyakeys`: key GPIOs.
  - `goyasdio`: the SDIO bus for the 88W8777, plus the 8777 RxPD/TxPD layouts.
  - `HalExtMmpTimer`: how to read the MMP timer safely.
- **Linux**: the owner's mainline 7.3 port (`jakaco/linux-samsung-goyawifi`, §5.5) is the best register-level
  reference. The older goyawifi 4.19 kernel (`samsung-goya/android_kernel_samsung_goyawifi`) is the fallback. The DT it uses is `WinRT/Dtb/pxa986-samsung-goyawifi.dtb`.
- **Debug path without UART.** The firmware keeps a RAM log at `0x08100000`. After a watchdog reset it writes
  that log to `\goya\logs` on the card and reboots into TWRP, where `adb` can pull it. An XNU port can write its
  `kprintf` output into the same ring and get this for free (format in `WinRT/drivers/goyalog`).
- **Booting the second core** (`Pxa988SmpDxe`) through a parking protocol. Not needed at first, since this XNU
  is uniprocessor.

---

## 4. Hardware pitfalls found during the Windows port (they will bite XNU too)

1. **CP14 debug registers are fused off.** Any read of `DBGDSCR` or other CP14 debug registers takes an
   undefined-instruction exception. Windows needed patches (`WinKernelFixupDxe`). Look in XNU's
   `osfmk/arm` for debug, watchpoint or `kdp` code that touches CP14, and stub it out.
2. **MMP timer reads can tear.** The counter must be latched and read in a way that stays monotonic (see
   `WinRT/HalExtMmpTimer`). The old three-read sequence caused random crashes. XNU's `etimer` needs a
   monotonic `timer_value`.
3. **The GIC CPU interface is not page aligned** (`0xD1DFE100`).
4. **Legacy ICU outputs must stay masked**, or interrupts reach the core outside the GIC.
5. **An asynchronous abort may be pending** at handoff. The firmware takes it at ExitBootServices; keep
   `CPSR.A` handling in mind.
6. **L2 PL310 is off.** Turning it on needs the full PL310 sequence and errata, so leave it off until
   everything else works.
7. **NEON in kernel code** crashed Windows 8.0. That was a Windows quirk, but save and restore VFP correctly
   if the kernel uses it.
8. **SDHCI quirks**: PXAv3 clock delay (eMMC `clk-delay 15`), and lost transfer-complete interrupts on
   multi-block writes without CMD23.
9. **No VBUS switching and no USB host**, so no USB keyboard. There is no JIG UART either: debug with the on-screen log and the RAM log (§0).
10. **The modem carve-out is hardware protected.** Never map it cacheable or touch it.

---

## 5. The reference projects (what is in them)

### 5.1 Garysss123/xnu-hd2 — HTC HD2 (Qualcomm QSD8250, Scorpion ARMv7)
- **Kernel base (verified).** `xnu/config/MasterVersion` = `13.0.0` (Darwin 13). The layout is **winocm's
  darwin-on-arm XNU**: `osfmk/arm/mp.c` is © winocm 2013, and the `xnu/README` is winocm's "build XNU on
  Linux" text. Its platforms: OMAP3530/3430, OMAP335x, ARM RealView PB-A8, S5L8720/8900/8930 (Apple),
  BCM2835/2836, i.MX53, sun4i, **APQ8060 (HP TouchPad, uses a GIC)**, plus the new `pe_qsd8250_leo.c`.
  The README names `HTC-Leo-Revival-Project/xnu` @ `d5c85d9b` as its base. That repository is now
  404 / private.
- **Uniprocessor (verified).** `osfmk/arm/mp.c`: `real_ncpus = 1`, and `cause_ast_check` is empty.
- **Boot contract (verified).** `pexpert/pexpert/arm/boot.h`, `boot_args` Revision 1 / Version 1–2:
  `virtBase, physBase, memSize, topOfKernelData, Boot_Video{base, display, rowBytes, width, height, depth},
  machineType, deviceTreeP, deviceTreeLength, CommandLine[256]`. The HD2 port adds a 128-byte
  `ios7lab_leo_handoff` (`leo_handoff.h`) passed as a device-tree property. The HD2 is entered from Linux-style
  ATAGs. Its framebuffer is RGB565.
- **HD2 IOKit drivers** in `iokit/Drivers/KernelBuiltIn/ARM/AppleARMPlatform/` (verified file list): display
  (`IOS7LeoDisplay`, an MDP scanout with a software "present"), SD storage (`IOS7LeoSDCC2`, `leo_sdcc.c`),
  touch (`IOS7LeoHIDTouch`, `leo_touch_transport.c`), HFS file access, logging. The `IOS7Lab*` files
  (PL181 MMC, PS/2, pointer) are QEMU-lab drivers. The names point to an **iOS 7 userland** (`ios7_compat.h`,
  `nokextd/IOS7NoKextd035.h`).
- **State (from its own SOURCE-AUDIT.md).** This is a source export. Generated MIG and syscall files (279
  `mach/` headers and 39 generated sources) are missing, some values were "neutralized", and the audit **does
  not** claim it compiles or boots. Expect to regenerate those files and fill gaps.
- **Build.** Needs a Darwin ARM Mach-O toolchain: clang plus cctools/ld64 (`cctools-port`) and generated XNU
  headers. Linux hosts work per winocm's README.

### 5.2 nfzerox/iOSOniPodNano — iPod nano 7G (Apple S5L8740, 64 MB RAM)
- A **fork of xnu-hd2**. It uses one rebuilt kernel, `xnu_ios.bin`, for every iOS release and **Apple's stock
  userland** from iPod touch / iPhone IPSWs. Its `start` script lists 1.1.5 … 10.3.4, recommends 3.x, and calls
  7–10 "extremely slow". (Claimed.)
- **Boot.** A homebrew app on the stock iPod OS chain-loads a small XNU bundle loader from HFS+/FAT32, or uses
  U-Boot over DFU. Boot args: `rd=disk0 serial=3 debug=0x144 ios4=… ios_ver=…`. The README never mentions a
  device tree.
- **Ideas to reuse:**
  - A **GLES 2.0 shim over the GLES 1.1 driver** (`n31/tools/n31_gles2_mbx.c`), which shows that "fake the GPU
    API Apple's frameworks expect" is workable.
  - A **SecureTransport/TLS shim** (`n31_tlsfix.c`) so old iOS can reach modern HTTPS.
  - **LaunchDaemon trimming.**
  - A UI tweak for an unusual screen size.
  - An LZ4 in-kernel memory compressor (not needed with 1 GB).
  - A QEMU fork ("NanoEmu") for testing before hardware.
- **Toolchain:** macOS only (Command Line Tools clang, cctools-port `ld64`, arm-none-eabi-gcc). Linux and
  Windows hosts are listed as "help wanted". Direct downloads are currently withdrawn.

### 5.3 Other sources worth reading
- `darwin-on-arm/GenericBooter` and `darwin-on-arm/DeviceTrees` (forked by HTC-Leo-Revival-Project). These are
  the original loader and device-tree format: `mach_kernel` in Image3 `krnl`, ramdisk in Image3 `rdsk`, device
  tree as XML or `DeviceTree.img3`. The EFI loader in §6 does the same job.
- HTC-Leo-Revival-Project's **HtcHd2Pkg** (EDK2 for the HD2) credits winocm's `iPhone4Pkg`. That is the same
  approach as this project: UEFI first, then the OS.
- The iPhone Wiki (theiphonewiki.com) has IPSW firmware keys for the iPad 2 on iOS 6.x/7.x (the root filesystem
  is decryptable), device-tree dumps and kernelcache notes.

### 5.4 Projects with drivers worth borrowing from

None of these is a drop-in XNU driver for this SoC. They are where the register sequences, or the IOKit shape,
already exist. Watch the licenses: XNU is APSL, Linux is GPL-2.0 (port the logic, don't paste the code), and
FreeBSD/OpenBSD are BSD (safe to adapt).

| Need | Hardware logic (what to program) | IOKit shape (how to write it for XNU) |
|---|---|---|
| Interrupts (A9 GIC v1) | this repo `Pxa988Pkg` A9GicDxe; FreeBSD `sys/arm/arm/gic.c` | xnu-hd2 `pexpert/arm/pe_apq8060.c` (QGIC on the HP TouchPad) |
| Timer (MMP APB timer) | this repo `MmpTimerLib` and `WinRT/HalExtMmpTimer` (latch-safe read); Linux `arch/arm/mach-mmp/time.c` | xnu-hd2 `pe_realview.c` (decrementer on an SP804-style timer) |
| SD/eMMC (SDHCI, PXAv3 quirks) | this repo `Pxa988SdhciDxe` and `WinRT/drivers/goyasdhc` (tested CMD23 and clock fixes); Linux `drivers/mmc/host/sdhci-pxav3.c`; FreeBSD `sys/dev/sdhci/` | xnu-hd2 `IOS7LeoSDCC2.cpp` / `leo_sdcc.c` (SD block device on ARM XNU); **VoodooSDHCI** (coolstar, IOKit SDHCI + IOBlockStorageDevice, x86/PCI) |
| Touch (Zinitix BT532 on I²C) | `WinRT/drivers/goyatouch`; Linux mainline `drivers/input/touchscreen/zinitix.c` (has the `zinitix,bt532` compatible) | xnu-hd2 `IOS7LeoHIDTouch.cpp`; iPod nano `n31_touch_transport.c`; **VoodooI2C** (IOKit I²C controller + HID touchscreen driver for macOS) |
| I²C controller (PXA TWSI) | `goyatouch` (drives TWSI1 itself, with bus recovery); Linux `drivers/i2c/busses/i2c-pxa.c` | xnu-hd2 `AppleARMSoftIICController.cpp` |
| PMIC 88PM822, battery, charger SMB328 | this repo `Pm822Lib`, `GoyaWifiChargerDxe`, `WinRT/drivers/goyabatt` (tested, with a simulator in `tools/battsim`); Linux `drivers/mfd/88pm800.c`; the goyawifi vendor kernel for the SMB328 | iPod nano `N31PMU.cpp` (PMU, backlight, RTC, buttons as IOKit services) |
| Wi-Fi 88W8777 (SDIO) | Linux mainline **mwifiex** (`drivers/net/wireless/marvell/mwifiex/`, `sdio.c` lists SD8777 and `sd8777_uapsta.bin`); this repo `WinRT/drivers/goyasdio` (8777 RxPD/TxPD layout, quirks) | none known for IO80211 on ARM; keep Wi-Fi for last |
| GPU (Vivante GC1000) | **etnaviv** (Linux `drivers/gpu/drm/etnaviv` + Mesa `etnaviv` Gallium driver) supports GC1000 cores; **on this exact tablet** it runs GLES2 in the owner's Linux port, with board glue in `etnaviv_t110.c` and `pxa98x-gpu-power.c` (§5.5) | none. Short term: software rendering (below) |
| Software rendering for SpringBoard | iPod nano `n31_gles2_mbx.c` (GLES shim); **ChefKiss QEMUAppleSilicon** and eShard's iOS 14 QEMU write-up (QuartzCore patched to fall back to software rendering); **devos50/qemu-ios** (iPod touch 1G/2G, 32-bit, reaches the home screen on iOS 1–3 without a GPU driver) | xnu-hd2 `IOS7LeoDisplay.cpp` + `IOS7LeoRenderMode.h` |
| Generic ARM board support for this XNU | darwin-on-arm USB armory port (i.MX53) write-up on embeddedideation.com: building winocm XNU for a new SoC, and known issues (file corruption, hangs in multi-user boot) | darwin-on-arm `GenericBooter`, `DeviceTrees` |
| Mainline Linux for a close relative | PXA1908 (arm64 successor, same Marvell MMP lineage) is being mainlined by postmarketOS people (clocks, GPIO, eMMC, PMIC 88PM886). The device trees and clock drivers help decode PXA988 registers | n/a |

Links:
- VoodooSDHCI: <https://github.com/chuckhacker/VoodooSDHCI> (fork of coolstar's).
- VoodooI2C: <https://github.com/VoodooI2C/VoodooI2C>.
- etnaviv history: <https://github.com/laanwj/etna_viv>; Mesa etnaviv: <https://gitlab.freedesktop.org/mesa/mesa>.
- QEMUAppleSilicon: <https://github.com/ChefKissInc/QEMUAppleSilicon>.
- eShard: <https://eshard.com/blog/emulating-ios-14-with-qemu>.
- qemu-ios: <https://github.com/devos50/qemu-ios> and the fork <https://github.com/samhenrigold/qemu-ios>.
- Darwin on ARMory: <https://embeddedideation.com/page5>.
- PXA1908 mainline series: <https://lore.kernel.org/all/5723818.DvuYhMxLoT@radijator/T/>.

### 5.5 The owner's own ports for this tablet (read these first)

Both are by the same owner, for the same SM-T110, and tested on hardware. They are the best register-level
reference available: better than the Samsung vendor kernel, because the hardware quirks are already found and
fixed. Both are GPL-2.0 (kernel) or Apache-2.0 (Android), so port the logic into XNU rather than copying code.

**<https://github.com/jakaco/linux-samsung-goyawifi>.** This is a mainline Linux **7.3-rc7** port, kept as 4
patches plus a postmarketOS overlay. It boots Phosh. Working: both CPU cores, cpufreq, DDR devfreq, thermal,
DRM/KMS, **etnaviv GC1000 GLES2**, backlight, touch, buttons, eMMC, microSD, battery and charger, RTC, ALSA
audio, the accelerometer, the camera, **Wi-Fi (mwifiex SD8777)**, Bluetooth, and USB gadget (RNDIS). Known
blockers: intermittent Wi-Fi/Bluetooth firmware stalls on the shared SDIO bus, unreliable suspend, and a stall
on the shared I²C bus whose cause is still unknown. Files to read, by XNU task:

| XNU task | Files in the Linux port |
|---|---|
| Platform expert (board init, memory, clocks) | `arch/arm/mach-mmp/pxa98x-board.c`, `arch/arm/boot/dts/marvell/pxa986-samsung-goyawifi.dts` (all addresses, IRQs and GPIOs) |
| Timer | `arch/arm/kernel/smp_twd.c` (patched): the Cortex-A9 **private per-core timer (TWD)** works. It is an alternative to the MMP APB timer for XNU's decrementer, and it is per CPU, which helps SMP later |
| CP14 / debug registers | `arch/arm/kernel/hw_breakpoint.c` (patched): probing the debug registers **traps** on the PXA986 A0, so it is skipped. That confirms §4.1 |
| Second core | `arch/arm/mach-mmp/pxa98x-smp.c` |
| Display | `drivers/gpu/drm/tiny/t110-drm.c`, `t110-host.h`, `arch/arm/mach-mmp/pxa98x-display.c`, `drivers/video/backlight/t110-vx5b3d.c` (LCD/DSI and the VX5B3D bridge from cold, plus backlight). For XNU, keep S-Boot's framebuffer first; these are for backlight and blanking, and for a real display driver later |
| GPU | `drivers/gpu/drm/etnaviv/etnaviv_t110.c`, `etnaviv_gpu.c`, `arch/arm/mach-mmp/pxa98x-gpu-power.c` (power and clocks for the GC1000). Together with Mesa's etnaviv, this is the documented path to GPU-backed GLES for SpringBoard, after software rendering works |
| Touch and the shared I²C bus | `drivers/input/touchscreen/zinitix.c` (patched), `drivers/i2c/busses/i2c-pxa.c` (patched: shared-bus recovery), `arch/arm/mach-mmp/pxa98x-pm822-touch.c` |
| PMIC, battery, charger, RTC | `arch/arm/mach-mmp/pxa98x-pm822-monitor.c`, `drivers/power/supply/t110-smb328.c`, `t110-ocv.h`, `t110-fg-tables.h`, `t110-fuel-model.h`, `t110-ntc.h`, `t110-pm822-rtc.h` |
| CPU frequency and thermal | `arch/arm/mach-mmp/pxa98x-cpufreq.c`, `pxa98x-thermal.c` |
| Sleep | `arch/arm/mach-mmp/t110-sleep.h` |
| USB device mode | `arch/arm/mach-mmp/pxa98x-usb.c`. With this, an XNU USB device driver could carry a debug console or usbmux, the iPod nano port's approach (its `n31_usbmux.c`), with no JIG needed |
| Wi-Fi / Bluetooth (SD8777) | `drivers/net/wireless/marvell/mwifiex/*` (sdio.c, sta_rx.c, sta_tx.c, 11n_aggr.c, patched), `drivers/bluetooth/btmrvl_*`, plus `docs/RADIO.md` (stress tests, rejected fixes) |
| Audio, camera, video decoding | `sound/arm/t110-audio.c`; `drivers/media/i2c/sr200pc20m-t110.c` and `drivers/media/platform/marvell/mcam-*`; `arch/arm/mach-mmp/t110-vpu-probe.c` |
| Boot-image packing (if XNU is ever booted straight from S-Boot rather than UEFI) | `goyawifi-mkbootimg.py`, `docs/RECOVERY.md` (KERNEL is 16 MiB; S-Boot needs the board packer) |

**<https://github.com/jakaco/lineageos-14.1-goyawifi>.** This is Android 7.1.2 on the Samsung/Marvell 3.4
kernel (updated to 3.4.113), with deep sleep, Wi-Fi, Bluetooth, GPS, 720p hardware video decoding and the
stock Vivante blobs. It is useful for:
- the vendor-kernel behaviour behind each Android HAL: audio routing (`device/samsung/goyawifi/audio/`), the
  CODA video OMX glue (`omx/`), lights, camera and GPS;
- `kernel/patches/` (panel power sequencing and resume, powering the PMIC off over polled I²C, SD8xxx country
  codes);
- deep sleep, which works there and not yet in mainline Linux. It shows what a working suspend looks like on
  this SoC.

One CPU note from it: a Google library failed because the CPU lacks one of its instructions (see the
README). Apple's armv7 iOS binaries were built for the A5's Cortex-A9, so they should not hit this. If an iOS
binary dies with an undefined-instruction exception, check what it needs before suspecting the kernel.

---

## 6. Plan

### Milestone 0: toolchain and emulator (no hardware)
**Done 2026-11-30:** builds in WSL with clang 18 and boots in QEMU `realview-pb-a8` to `launchd` and a
`login:` prompt. See `MILESTONE0.md` for the scripts, the fixes and the known issues.

- Build winocm/xnu-hd2 XNU for **`ARMPBA8`** or another RealView config. Regenerate MIG and syscall outputs
  (`bsd/kern/makesyscalls.sh`, `osfmk/mach/Makefile`, `SETUP/config/mkioconf.c`).
- Boot it in **QEMU `realview-pbx-a9`** (Cortex-A9 MPCore + GIC, like this SoC) or `realview-pb-a8` with
  GenericBooter and a ramdisk. Goal: a kernel banner on serial. This tests the toolchain apart from the board.

### Milestone 1: EFI loader (`GoyaDarwinBoot.efi`, new, in this repo)
**Built 2026-11-30, not yet run on the tablet** (together with Milestone 2): see `MILESTONE1-2.md`.
- An EDK2 app that reads `mach_kernel` (Mach-O; or Image3 like GenericBooter), a ramdisk and a device tree from
  the microSD FAT partition (`\darwin\`).
- It places the kernel at `physBase` (for example `0x17300000`) and fills `boot_args`: `Boot_Video` = GOP
  framebuffer `0x17000000`, 1024×600, rowBytes 4096, depth 32. It adds a command line such as
  `-v debug=0x14e rd=md0 cpus=1`. Leave `serial=` out: there is nothing connected to the UART.
- It flattens an Apple-format device tree. Start from the `DeviceTrees` RealView/OMAP XML and add nodes for
  the GIC, timer, UART, SDH1/3, TWSI1/2 and the framebuffer.
- It calls ExitBootServices, turns caches/MMU off, and jumps with `r0 = boot_args`.
- Keep CPU1 parked; the firmware already does that.

### Milestone 2: PXA988 platform expert (`pexpert/arm/pe_pxa988.c`)
- **Interrupts:** the GIC code from `pe_apq8060.c` (distributor at `0xD1DFF000`, CPU interface at
  `0xD1DFE100`); mask the ICU outputs.
- **Timer:** the MMP timer, ported the way `pe_realview.c` drives the SP804 (decrementer plus a free-running
  counter), using the latch-safe read from `HalExtMmpTimer`.
- **Console:** there is no UART cable, so `kprintf` goes to the **screen**, using an early framebuffer text
  console that runs before IOKit, and to the **RAM log** at `0x08100000` (§0). The UART code (PXA 16550 + UUE
  at `0xD4017000`) can stay as a no-op backend. Also write `kprintf` output to the
  `0x08100000` RAM log.
- **Framebuffer:** the console on the GOP framebuffer.
- Add a `PXA988` machine config (`MASTER.arm`, `files.arm`, `PlatformConfigs.h`).
- Disable CP14 accesses (§4.1).
- **Exit criterion:** `-v` boot reaches "waiting for root device" with a ramdisk.

### Milestone 3: launchd and a shell from a ramdisk
- Build a small HFS+ ramdisk: `launchd`, `dyld`, `libSystem` and `/bin/sh` from the chosen IPSW (armv7), or an
  open-source Darwin userland if one fits.
- **Exit criterion:** a shell prompt on the framebuffer console, with input from the volume keys and
  Home. There is no UART or USB keyboard, so a scripted `/etc/rc` that logs to the card is often easier than
  typing.
- **Status: done**, see `MILESTONE3.md` (root shell via the volume keys and Home, plus `/etc/rc.goya`).

### Milestone 4: storage
- An IOKit SDHCI driver for SDH1 (microSD) and SDH3 (eMMC), ported from `goyasdhc` (PIO first, CMD23).
  `IOS7LeoSDCC2` is the IOKit shape to copy. Then boot the root filesystem from a microSD partition
  (`rd=disk0s2`) instead of the ramdisk.
- **Status: microSD done**, see `MILESTONE4.md` (`IOS7GoyaSDHC` on goyasdhc's sdcore, root from p2 with
  `rd=disk0s2`, writes persist). The eMMC is deliberately not touched yet (it holds the tablet's own system).
  Follow-up fixes:
  - log clock from the timebase;
  - a periodic sync job;
  - jump-scrolling console (boot to `login:` in about 59 s);
  - p2 sized to the root volume;
  - faster push-root.

  Open: the fsck quick check exits 8, and the kernel's linear map may be effectively uncached.

### Milestone 5: SpringBoard
- **Status: iOS 6.1.3 (iPad2,1, 10B329) boots to a console `login:` in 23 s** from the card's p2 with its
  own launchd, dyld and shared cache, and the stock system daemons running (syslogd, notifyd, configd,
  UserEventAgent, mDNSResponder, fseventsd, lockdownd, powerd); see `MILESTONE5.md`. Needs
  `ios7lab_vmabi=1`. backboardd stops at "No window server display found": the display service is next,
  then graphics, touch and keys. Daemons and files are changed through the boot overlay on card p3
  (`scripts/push-overlay.sh`), not by rebuilding the root.
- **Root filesystem:** decrypt the iPad 2 (iPad2,1) IPSW for the chosen iOS version and copy it to a microSD
  HFS+ partition. Trim LaunchDaemons to what the hardware supports; no baseband, Bluetooth or camera.
- **Display:** an `IOMobileFramebuffer`-compatible IOKit service on the 1024×600 framebuffer. The iPad 2
  userland expects 1024×768, so either letterbox or patch the screen size. See xnu-hd2 `IOS7LeoDisplay` and the
  iPod nano UI tweak.
- **Graphics:** the main risk.
  - QuartzCore and backboardd expect a GLES driver and IOSurface.
  - Options:
    - (a) a software GLES 1.1/2.0 implementation (Mesa softpipe/llvmpipe built for armv7 Darwin) loaded in
      place of Apple's GPU bundle;
    - (b) the approach xnu-hd2 uses on the HD2, which has the same problem with the Adreno 200 (read
      `IOS7LeoRenderMode.h` and `IOS7LeoDisplayBackend.h` first);
    - (c) a shim like the iPod nano's.
  - iOS 6 is lighter than iOS 7 here: no blur and fewer GL effects.
- **Touch:** an IOHIDFamily multitouch digitizer service for the BT532, ported from `goyatouch` (see
  `IOS7LeoHIDTouch` for the IOKit shape).
- **Keys:** Home → menu button, Power → lock.

### Milestone 6 and later: power, battery, Wi-Fi, second core
- **Battery:** `goyabatt` logic as an IOPMPowerSource.
- **Wi-Fi:** the 88W8777 needs an IO80211Family driver. That is a large job. The 8777 MLAN details are in
  `goyasdio` and Linux `mwifiex`.
- **SMP:** this XNU is uniprocessor. Adding the second core would mean porting MP code into `osfmk/arm` and
  using the parking stub in `Pxa988SmpDxe`. Do it last.

---

## 7. Which iOS version, and why

| Option | For | Against |
|---|---|---|
| **iOS 6.1.3, iPad2,1** (recommended first) | Darwin 13 kernel = same version as this XNU, so syscalls and Mach traps match. Lighter UI than iOS 7. iPad 2 = dual Cortex-A9 like this SoC. Public firmware keys. | Still needs GLES. 1024×768 UI on a 1024×600 panel. |
| **iOS 7.1.2, iPad2,1** | xnu-hd2 already carries iOS 7 compatibility layers (`ios7_compat.h`, `nokextd`). Largest app compatibility for 32-bit. | Darwin 14 userland on a Darwin 13 kernel: needs those compat patches. Heavier GL (blur), slower. |
| **iOS 4.3.x / 5.1.1** | Smaller, faster; CoreAnimation renders in SpringBoard (no backboardd); the iPod nano port runs these. | Older userland, so the kernel ABI is further from Darwin 13. Few apps. |
| **iOS 3.1.3 (iPhone/iPod touch)** | The iPod nano port's recommended speed/compatibility choice. Good for checking that the userland works at all. | iPhone-sized UI. No iPad build of 3.1.3 for the iPad 2 (the iPad 1 only got 3.2). |
| iOS 8–9.3.5 (iPad 2 maximum) | Newest 32-bit. | Much heavier (the iPod nano port calls 7–10 "extremely slow"). Darwin 14/15 kernels; sandbox and code-signing changes. Not worth it. |

Everything here is armv7 and 32-bit only, so iOS 11 and later are out.

---

## 8. Legal and practical notes

- Apple's userland (IPSW contents) must not be redistributed. Each user decrypts their own IPSW; ship only
  scripts. The same rule applies to the Surface RT driver used in the Windows port.
- XNU is under the APSL. winocm's files carry a "let me know if you don't release source" clause (see
  `osfmk/arm/mp.c`), so keep the port open source.
- Keep the Windows RT card layout alone. Use a separate microSD card for the iOS work, or add new FAT/HFS+
  partitions. The firmware's boot menu can choose the EFI loader.

---

## 9. Where things are in this repo (edk2-goyawifi, branch `smp`)

- `README.md`: firmware layout, hardware status, memory map, debugging tips.
- `BRINGUP-LOG.md`: how Windows RT was brought up, step by step, with every crash and fix.
- `Silicon/Marvell/Pxa988Pkg/`: SoC register map and drivers (timer, UART, SDHCI, GIC, SMP, USB, DVFS).
- `Platform/Samsung/GoyaWifiPkg/`: board packages (keys, ACPI, charger, kernel fixups, diagnostics).
- `WinRT/drivers/`: working Windows drivers for touch, SD, battery, keys, SDIO/Wi-Fi, logging.
- `WinRT/Dtb/pxa986-samsung-goyawifi.dtb`: the Linux device tree. Use it to look up IRQ numbers and pins.
- `tools/emu/`: Unicorn-based tests (the firmware boot smoke test, the CPU1 stub test).
