# Milestone 0: XNU built on Linux and booted in QEMU

Status on 2026-11-30: **done.** xnu-hd2 builds for `debug arm armpba8` in WSL Ubuntu 24.04 with clang 18. In
QEMU `realview-pb-a8`, GenericBooter starts it; it mounts the darwin-on-arm debug ramdisk, runs `launchd` and
`/etc/rc`, and stops at a `login:` prompt on serial. Full log: `logs/qemu-realview-m0-boot.txt`.

## Sources (all in `src/`, cloned from GitHub)

| Repository | Commit | Use |
|---|---|---|
| Garysss123/xnu-hd2 | `8137aa25` | kernel; local branch `goya-build`, uncommitted changes = `patches/xnu-hd2-linux-build.patch` |
| tpoechtrager/cctools-port | `ef969083` | ld64, as, nm, otool, lipo… (`arm-apple-darwin11-*`) |
| b-man/xnu-deps-linux | `160882ea` | migcom (bootstrap_cmds-60), setsegname, kextsymboltool |
| swiftlang/swift-corelibs-libdispatch | HEAD of 2026-11-30 | needed by ld64 |
| mackyle/blocksruntime | HEAD of 2026-11-30 | needed by ld64 |
| fanf2/unifdef | `08d12cd3` | header export |
| darwin-on-arm/GenericBooter | `b2f0298c` | the loader used in QEMU |
| darwin-on-arm/DeviceTrees | `bef11090` | RealView PB-A8 `.dtsi` |
| darwin-on-arm/dtc-AppleDeviceTree | `719d75e9` | dtc that writes Apple device trees |
| darwin-on-arm/image3maker | `73bd4849` | Image3 wrapper |
| darwin-on-arm/ramdisk | `e7c27b7f` | 24 MB HFS+ debug ramdisk (launchd, sh, getty) |

Also `toolchain/bin/tcsh` (Ubuntu package, unpacked without root) and `toolchain/lib/armv7a-eabi/libgcc.a`
(from the Android NDK GCC 4.7 in WSL; see its `README.txt`).

## Rebuild from scratch

Run each from Git Bash as `MSYS_NO_PATHCONV=1 wsl -d Ubuntu -- bash /mnt/j/edk2-goyawifi/ios-port/scripts/<name>`.
None needs root. Output goes to `toolchain/` and `build/`.

1. `build-blocksruntime.sh`, `build-libdispatch.sh`, `build-cctools.sh`: the Mach-O toolchain.
2. `build-xnu-deps.sh`: migcom/mig, setsegname, kextsymboltool, unifdef, the `xcrun` shim and the
   `arm-darwin-clang`/`host-clang` wrappers. `get-tcsh.sh`: tcsh for `SETUP/config/doconf`.
3. `build-xnu.sh debug armpba8`: `build/xnu/obj/DEBUG_ARM_ARMPBA8/mach_kernel` (takes a few minutes on /mnt/j).
4. `build-boot-tools.sh`, `build-devicetree.sh`, `make-realview-images.sh`, `get-libgcc.sh`,
   `build-genericbooter.sh`: `build/genericbooter/uImage`.
5. `run-qemu-realview.sh [seconds] [boot-args]` (default args `rd=md0 -v serial=3 debug=0x14e`).

## What had to change, and why

The tree was last built with Xcode-era Apple clang. Everything below is about a 2026 Linux host and clang 18.

**Toolchain (in the scripts, no source changes):**
- **migcom on x86-64.** There is no 32-bit libc, so migcom is 64-bit, and three spots that used host sizes
  for target layout are pinned to armv7 (`mach_msg_descriptor_t` = 12, pointer = 4). `SkipVFPrintf` relied on
  i386 `va_list` semantics (each call restarts at the first vararg); on x86-64 it read past its arguments and
  crashed. It now uses `va_copy`.
- **Wrappers.** `arm-darwin-clang` = `clang -target armv7-apple-ios6.0` with cctools on `-B`. `.s` files get
  `-x assembler-with-cpp` (old Apple drivers ran cpp on `.s`) and go through cctools `as`. Relaxations for
  2013 code (implicit int/declarations, int-conversion, cast-align, C++ `register`, C++11 narrowing) come
  after the caller's flags so they win over per-file `-Werror`.
- **Apple dtc** built 64-bit, with the three `unsigned long` on-disk fields pinned to `uint32_t`.
- **GenericBooter** built with clang/lld for `arm-none-eabi`: divided-syntax assembly converted to UAL
  (`scripts/divided-to-ual.sh`), the linker script extended for `.text.*`/`.rodata.str*`, the images put on the
  link line (lld does not open files named in the script), and `__aeabi_mem*` as assembly tail calls (in C,
  clang turned the shim back into a call to itself).

**xnu-hd2 source (`patches/xnu-hd2-linux-build.patch`):**
- `iokit/IOKit/storage/Makefile` was missing (HD2 added the directory without one).
- The publication notice `# HTC HD2 integration…` sat on line 1 of five C/template/bison files, where `#` is a
  preprocessor directive. It is now a C comment. Scripts, Makefiles and man pages are unchanged.
- `osfmk/conf/Makefile.template`: genassym's marker now comes out as `@DEFINITION#` (clang rewrites the leading
  `#` to the ARM comment character), so the filter accepts both. Without that, `assym.s` was empty.
- `osfmk/arm/bcopyinout.s`: 28 divided-syntax mnemonics rewritten to UAL.
- `libkern/c++/OSRuntime.cpp`: a no-op `__cxa_atexit`. With `-fapple-kext`, modern clang registers static
  destructors through it, and the kernel never runs them.
- `nokextd/IOS7NoKextd035.h`: also allowed for `ARMPBA8` and (future) `PXA988`, not only `QSD8250_LEO`.
- Small fixes: `SETUP/config/doconf` shebang, `vm_pageout.c` K&R prototype, `kxld_object.h` attribute comma.

## Known issues, not yet looked at
- The first `fsck_hfs` run dies with SIGFPE (signal 8); the "safe fsck" retry passes. Worth checking before
  trusting HFS on hardware: it may be a divide helper or an ABI difference in the kernel/userland interface.
- ld64 marks the kernel `PIE` in its header. It boots, but `-no_pie` would be cleaner.
- The HD2 `IOS7LAB` tracing (`absolute_time`, `spawn trace`) is on in this build and noisy.
- `-F/System/Library/Frameworks/` warning from ld (harmless).

## Next (Milestone 1/2 in HANDOFF.md)
The toolchain and the build are the parts that carry over. For the tablet: a `PXA988` machine config and
`pe_pxa988.c` (GIC at `0xD1DFF000`/`0xD1DFE100`, MMP timer), and a UEFI loader that does what GenericBooter
does here: Mach-O load, Apple device tree, `boot_args`. GenericBooter's `init/bootx.c` is the reference for
the device-tree and memory-map nodes XNU expects (`/chosen`, `memory-map` with `RAMDisk`).
