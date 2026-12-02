# Milestone 5: iOS 6.1.3 userland (towards SpringBoard)

**Status (2026-12-01, run 82): iOS 6.1.3 boots to a console `login:` in 23 s with the stock system
daemons running: syslogd, notifyd, configd, UserEventAgent, mDNSResponder, fseventsd, lockdownd, powerd
(securityd and keybagd run on demand and exit). backboardd starts and stops at its first real need:
`BKDisplayStartWindowServer()`: "No window server display found". The display service is next.**
The iPad 2 (iPad2,1) iOS 6.1.3 (10B329) root filesystem runs from the card's p2: iOS's own
launchd and dyld, the shared cache, the stock boot tasks (fsck, `mount -uw /`, FinishRestoreFromBackup,
cc_fips_test), the stock daemons above, then our report and a getty on the console.

Boot-args: `-v debug=0x14e rd=disk0s2 cpus=1 serial=2 goya_sd_rw=1 ios7lab_vmabi=1`.

## Boot overlay (fast iteration)

Rebuilding and pushing the 2 GiB root takes minutes. The card has a 64 MiB partition 3 (MBR type 0xDA
at the 8 GiB mark; `scripts/add-overlay-partition.sh`, run once) holding a boot overlay: sector 0
`GOYAOVL1 <bytes>`, then a shell script. `/etc/rc.goya.boot` runs it at every boot, before launchctl
looks at the launch jobs. `scripts/push-overlay.sh` builds it from `ios-overlay/` and writes it in
seconds (tablet in TWRP):
- `ios-overlay/files/...`: files copied into the root (hex-encoded in the script; the root has `xxd`
  but no `tar`, `tr` or `head`);
- `ios-overlay/daemons`: the stock jobs to enable; `/System/Library/LaunchDaemons` is reset to these;
- `ios-overlay/apply.sh`: extra commands. Now: a sleep test, the late diagnostics (at about 58 s: `ps ax`,
  `/var/log/syslog`, crash report directories) and the powerd workaround below.

`push-overlay.sh --clear` empties it.

## Root filesystem

- `scripts/extract-rootfs.sh <ipsw> <dmg> <key>` (WSL) unzips the root DMG from the IPSW and decrypts it
  with libdmg-hfsplus `dmg extract -k` into `build/ios/<build>/rootfs.hfs`. Each user supplies their own
  IPSW and key; nothing from it is committed (`ipsw/`, `build/`, `*.dmg`, `*.ipsw` are gitignored).
- `scripts/build-hfsplus.sh` now also builds `dmg`, with `patches/libdmg-hfsplus-openssl3.patch` (OpenSSL 3
  made `HMAC_CTX` opaque).
- `scripts/build-ios-root.sh [MB]` (WSL) makes `build/rootfs/root.hfs` (2048 MB) from it:
  - fstab `/dev/disk0s2 / hfs rw 0 1`; root's password cleared;
  - `/System/Library/LaunchDaemons` moved to `LaunchDaemons.stock`. Only jobs named in `LAUNCHD_STOCK`
    come back (none by default);
  - our jobs are started by `/etc/rc.goya.boot`, which `/etc/launchd.conf` runs (`bsexec`), see below;
  - the darwin-on-arm ramdisk's debug tools (bash, coreutils-style tools, getty, login, ioreg, fdisk, sysctl,
    dmesg) where iOS has no binary of that name, plus the dylibs they need that the shared cache lacks
    (libreadline 6.0, libhistory 6.0, libncurses 5, libgcc_s v6, libz 1.2.3).
- `scripts/push-root.sh` writes it to p2 and sizes MBR entry 2 to match (about 5 minutes for 2 GiB).

### Launch jobs on iOS 6

iOS 6's launchctl has the stock job plists built into its binary. At boot (`launchctl bootstrap -S
System`) it loads the embedded copy of each job whose plist *file* exists, and never parses a plist
file: neither a `load` line in launchd.conf nor a later `launchctl load` (that one says
`no plist was returned`) reads one. It does run `/etc/launchd.conf`, and its `bsexec .. <command>` runs a
command, which is what iOS 6 jailbreaks used. So `/etc/rc.goya.boot` starts, in the background: the
report (`/etc/rc.goya`), a `sync` every 30 s, and getty on the console (respawned).

launchctl's own error messages go to syslog. With no syslogd they are lost (its bootstrap lookups of
`com.apple.system.logger` fail with 1102).

## Kernel changes (all PXA988-only, in `patches/xnu-hd2-pxa988.patch`)

- **HFS+ compression** (`bsd/kern/decmpfs.c`): the iOS root's files are decmpfs types 3 (zlib in the
  xattr) and 4 (zlib in the resource fork, 64 KiB blocks). xnu-hd2 had no decompressors registered.
- **iOS 6 commpage alias** (`osfmk/arm/pmap.c`): iOS 6 dyld and libSystem read the commpage at
  0xFFFF1000 (iOS 7: 0xFFFF4000). The commpage is now also mapped there, user read-only.
- **64-bit wire ABI** (`ios7lab_vmabi=1`). Apple's armv7 userland uses 64-bit `mach_vm_address_t` and
  `mach_vm_size_t`; this kernel's are 32-bit. xnu-hd2's iOS 7 compatibility code already translates most
  of it when `ios7lab_vmabi=1` (MIG `mach_port_get/set_context`, `mach_vm_remap`, IOKit method calls, and
  so on). On PXA988:
  - the shared-region syscalls always use the 32-byte `shared_file_mapping_np` and a 64-bit
    `shared_region_check_np` result (the kernel's struct is 20 bytes, so dyld's cache mappings were
    rejected and every process fell back to loading dylibs one by one, which failed);
  - the VM traps `_kernelrpc_mach_vm_allocate/deallocate/protect` (-10, -12, -14) take address and size as
    low/high register words (dyld's "out of memory" for non-cache dylibs);
  - the iOS 7 *address layout* behind the same flag is off (`IOS7_COMPAT_IOS7_LAYOUT` in
    `ios7_compat.h`): it moves the shared region to 0x2C000000 and the user stack below 0x2BE00000, which
    collides with iOS 6's dyld at 0x2FE00000.
- **pmap wired accounting** (`osfmk/arm/pmap.c`): the wired bit is a physical-page attribute, not per
  mapping, so a page wired in one pmap looks wired when another pmap unmaps or replaces it.
  launchctl's `munmap` panicked (`pmap_remove_range: wired_count`) and so did a fault in bash
  (`pmap_enter_options` assertion). Those counts now saturate at 0 (they are accounting only), and the
  replace path tests the old page rather than the new one. A real per-mapping wired bit (the LEO board's
  pv-entry `mapping_wired`) would be the proper fix.
- **Write-back caching** (`arm_vm_init.c`, `pmap.c`, `machine_routines_asm.s`, `cpufunc-v7.s`). The
  Cortex-A9 L1 treats write-through memory as non-cacheable, so the write-through mappings ran all of RAM
  uncached. The linear map and user pages are now Normal write-back write-allocate shareable, and the
  translation-table walks use the same attributes (TTBR flags 0x6A, Linux's `TTB_FLAGS_SMP`; ACTLR.SMP is
  set by the firmware, so walks are coherent with L1). Executable user pages are cleaned to the point
  of unification and the I-cache invalidated when mapped. **Login now comes after 23 s instead of 102 s.**
- **Error returns through continuations** (`bsd/dev/arm/unix_syscalls.c`, `unix_syscall_return`): the
  carry flag was never set, so an error from a blocking call that finished through a continuation
  looked like success. `__semwait_signal`'s ETIMEDOUT came back as "returned 60" and `nanosleep()`
  started over: `sleep` never returned (the 30 s sync loop ran once).
- **Syscall argument buffer** (`bsd/sys/user.h`): `uu_arg` was 8 words on ARM, but up to 12 are fetched
  and the psynch condvar calls (cvwait, cvsignal, cvbroad) have 11. Words 8–10 landed in `uu_ap` and
  `uu_rval`, which are zeroed before the call: cvwait lost its timeout, cvsignal its flags, cvbroad its
  thread id. Now 16 words.
- **Guarded file descriptors** (syscalls 441, 442, 444; this kernel's table ends at 439):
  `guarded_open_np` and `guarded_close_np` are plain open and close, `change_fdguard_np` succeeds. securityd
  (its SQLite) died on SIGSYS without them.
- **No Sandbox policy**: `__mac_syscall("Sandbox", 0 or 1, ...)` (applying a profile) succeeds, so
  sandboxed daemons start unsandboxed (mDNSResponder exited: "sandbox_init() failed: Policy not
  found"). The check call (2) still fails with ENOPOLICY: launchctl loaded no jobs at all when it
  succeeded.
- `pmap_copy_part_page` wrote to the destination at the *source* offset.

### powerd workaround (overlay)

powerd trapped in `CFDictionaryAddValue` on an immutable dictionary: `IOPMCopyPowerProfiles` takes
the profiles from `powerd.bundle/com.apple.SystemPowerProfileDefaults.plist` (through SCPreferences),
makes shallow mutable copies and adds default settings into the nested "AC Power", "Battery Power" and
"UPS Power" dictionaries, which are still immutable. Why this path works on an iPad is not understood.
The overlay renames that plist (`.goya-off`), so the step is skipped and powerd runs.

### Debugging aids added

- `pxa_systrace=<pid>` (with `pxa_systrace_max=<n>`, default 3000) now also logs Mach traps
  (`machtrace:` trap name and result) and Mach messages (`machmsg:` sent id and ports; received id and the
  MIG return code). That is how the `mach_port_set_context` MIG_BAD_ARGUMENTS (-304) was found.
- `sr_trace=<0..3>`: the shared-region traces (`SHARED_REGION_TRACE_*`), which xnu-hd2 compiled out.
- A failed `shared_region_map_and_slide_np` logs the step that failed and the mappings it got.
- On a user crash, dyld's error message (`dyld_all_image_info.errorMessage`) is printed after the
  register dump.
- `pxa_systrace_name=<process name>`: the same trace by name (pids change from boot to boot). The BSD
  trace also logs each call on entry (`systrace>`), the paths of chmod/chown/mkdir/rename/rmdir/
  getattrlist/setattrlist, and what the process writes to fd 1 and 2 (launchd daemons' stderr goes
  nowhere: this is how "sandbox_init() failed" was seen). `semwait:` lines show `__semwait_signal`'s
  arguments and result.
- `machmsg: <pid> ool`: the start of a traced process's first out-of-line buffer. ASL log messages
  (id 118) carry their text this way, so NSLog/exception reasons show up even though syslogd writes
  nothing (backboardd's "No window server display found").
- `nosys:` an unimplemented syscall (SIGSYS): number, arguments, pc, lr.
- On a user crash: the user backtrace (pc, lr, r7 frame chain) after the register dump.
- `build/inspect/runboot.sh <run> "<boot-args>"`: stage, push to `\darwin\`, boot, wait for TWRP and pull
  the logs. `build/inspect/cache-sym.py` maps a slid address to a cache image and symbol (local symbols
  are redacted in this cache); `cache-dis.sh` (Thumb) and `cache-dis-arm.sh` (ARM) disassemble a range of
  the cache; `cache-addr.py` gives the unslid address of exported symbols; `cache-cfstr.py` prints the
  constant CFStrings at given addresses. Slide = the `IOS7LAB cache mapping 0 va=` value - 0x30000000.

## Timeline of a boot (run 64)

| s | |
|---|---|
| 6 | launchd exec'd; dyld maps the shared cache (slid) |
| 25 | launchd's libSystem is up (dyld binding takes about 15 s at this point) |
| 26–34 | `launchctl bootstrap`: fsck_hfs (clean), `mount -uw /`, FinishRestoreFromBackup |
| 34–57 | cc_fips_test (about 20 s of crypto self-tests) |
| 58 | launchd.conf → rc.goya.boot |
| 61–86 | report: uname, sw_vers (iPhone OS 6.1.3, 10B329), sysctl, mount, df, fdisk, a 10 MiB read (2.7 MB/s), ps, ioreg |
| 87 | `Darwin/BSD (localhost) (console)`, `login:` |

With the write-back caches (run 68 and later) the whole boot takes 23 s to `login:`.

## Open

- **Display (next):** backboardd needs a window-server display: an IOMobileFramebuffer service (AppleCLCD)
  on the 1024×600 panel. xnu-hd2's `IOS7LabDisplay.cpp` (ARMPBA8 only) implements
  IOMobileFramebuffer/AppleCLCD and IOSurfaceRoot user clients for the iOS 7 lab on QEMU's PL111; it
  needs the iOS 6 selectors and the real panel. Then graphics (GLES), touch (BT532) and keys (HANDOFF.md,
  Milestone 5).
- **Memory corruption, rare:** twice in about 15 boots a process read ASCII text where a pointer should
  be: `cp` in run 76 ("Laun"/"chDa" from its own argument path) and launchd itself in run 81 ("ain-"),
  which rebooted the tablet. The `uu_arg` overflow fixed in run 82 broke psynch condvars, a plausible
  cause; watch for it.
- **Reboot after launchd dies:** `vfs_unmountall` panicked in `vm_object_update_extent` ("Objects with
  slid pages not allowed"), msync of the shared cache's vnode.
- syslogd runs but writes nothing to `/var/log/syslog` or the console (iOS 6's `syslog.conf` output may
  not be built in); the `machmsg ool` trace is the workaround.
- `ios7lab_vmabi=1` also turns on iOS 7-specific diagnostics and fork's early-pid reservation; harmless
  so far.
- Not yet checked: Mach trap ABI for anything beyond the three VM traps and the MIG calls listed.

## Display, surfaces, entitlements, SpringBoard (runs 83-88)

### IOMobileFramebuffer (AppleCLCD)
`iokit/.../AppleARMPlatform/IOS7GoyaDisplay.cpp` (PXA988 only, `goya_display=0` disables) publishes
`AppleCLCD : IOMobileFramebuffer` over the GOP framebuffer (0x17000000, 1024x600, rowbytes 4096, BGRA)
and logs every call (`goyafb: method N in a/b out c/d ...`, then the result).

iOS 6 selector map, from the function table IOMobileFramebufferOpen fills in (object +0x13c...) and
the IOConnectCall in each helper (`build/inspect/iomfb-map.sh`):
1 SwapSurface, 2 WaitSurface, 3 GetLayerDefaultSurface, 4 SwapBegin, 5 SwapEnd (struct 0xd8, iOS 7
is 0x138), 6 SwapWait, 7 GetID, 8 GetDisplaySize, 9 vsync on/off, 10 TVOutMode, 11 TVOutSignalType,
12 RequestPowerChange, 13 EnableStatistics, 14 SetFlags, 15 SetDebugFlags, 16 SetTVOutMode?,
17 SetGammaTable, 18 main display, 19 SetWhiteOnBlackMode, 20 SwapSignal, 21 hot plug notify,
22 SetDisplayDevice, 23 DigitalOutMode, 24 HDCP state, 25 DigitalOutState, 26 printDisplayRegs,
27 GetGammaTable (3072 bytes), 28 GetDotPitch, 29 GetDisplayArea, 30 dithering, 31 underrun colour,
32 CRC notify, 33 video power savings, 34-40 DAC gain / line21 / debug traces / log level.
Implemented: 3 (surface 1), 4, 7, 8, 9, 15, 18, 27 (identity ramp), 28 (170), SwapEnd logs its first
4 records; the setters 1 2 6 12 14 17 19 20 22 30 31 33 return success.
backboardd at startup: 7, 15, 22, 8, 33, 27, 17, 19, 3, then IOSurface lookup of surface 1. No swaps yet.

### IOSurface (IOCoreSurfaceRoot)
Same file. iOS 6 IOSurfaceClient selectors (`build/inspect/cache-selectors.sh IOSurface.framework
IOSurfaceClient`): 0 Create (XML property dict), 1 Release, 2/3 Lock/Unlock, 4/5 plane lock, 6 Lookup,
7 SetYCbCrMatrix, 8 WrapClientImage, 9 WrapClientMemory, 10 GetYCbCrMatrix, 11 SetValue, 12 CopyValue,
13 RemoveValue, 15 BindAccel, 16 limits (20 bytes), 17/18 use count, 20/21 notify, 23 purgeable,
24 SetTiled, 25 IsTiled. Lookup/Create return the same 0x548-byte block as iOS 7 (checked against the
iOS 6 getters: [0] pixels, [2] control page, [4] id, [5] alloc, [6] w, [7] h, [8] row, [10] format,
[14] bpe|ew|eh, [16] seed). Surface 1 is the framebuffer, mapped write-combined into the client;
Create allocates shared kernel buffers (96 MB cap). Logs as `goyasurf:`.

### AppleMobileFileIntegrity (entitlements)
iOS 6 SecTaskCopyValueForEntitlement does not use csops: it opens the IOService
"AppleMobileFileIntegrity" and calls selector 1 (32-byte audit token, pid in word 5) or 0 (scalar pid),
struct out <= 0x1000, parsed with IOCFUnserialize. Without it backboardd logged "Unable to get
entitlements for client task ... (iokit/common) no such device" and "Entitlement
com.apple.backboard.client required", and SpringBoard sat in BKSSystemAppCheckIn forever.
`IOS7GoyaAMFI.cpp` returns the entitlements XML from the code signature (cs_entitlements_blob_get),
whitespace between tags dropped (SpringBoard: 3908-byte blob -> 3622 bytes). Logs as `goyaamfi:`.

### SpringBoard (overlay batch 4, run 85-)
Run 88: the check-in works ("Telling the system app that it can start immediately"), then SpringBoard
dies with SIGABRT about 0.2 s later and launchd restarts it every 5 s (ThrottleInterval). Next: trace
SpringBoard (`pxa_systrace_name=SpringBoard`) and read its ASL text for the abort reason.
Known gap: MobileGestalt finds no device class ("Could not open .../SpringBoard.app/samsung,goyawifi.plist"),
since the model is samsung,goyawifi, not an iPad.

### False "Data/Stack execution not permitted" (fixed)
The user prefetch-abort handler prefaulted the next page with EXECUTE whenever pc & 0xfff >= 0xff0. A
symbol stub at the end of __TEXT (Backlight HID plugin, stub at 0x2ff8, __DATA at 0x3000) made it fault
__DATA for execute and log an NX failure (harmless, result ignored). PXA988 now prefaults that page
with READ only (osfmk/arm/trap.c).

### New debugging aids
- `pxa_threads_name=<name>`: about 4 s before pxa_save_after, every thread of that process: state,
  wait event, continuation, user pc/lr/sp/r12 (trap number) and the r7 frame chain (read through that
  task's map). Symbolize with cache-sym.py and the run's slide. (osfmk/arm/model_dep.c)
- NX failures print the user backtrace (bsd/vm/vm_unix.c).
- build/inspect: iomfb-map.sh, cache-selectors.sh, cache-syms-image.py, hidplugins-segs.sh, bbd-ent.sh.

### SpringBoard comes up (runs 89-90)
Run 89: SpringBoard logged "Couldn't determine configuration for samsung,goyawifi" and aborted with
NSInternalInconsistencyException 'Unable to load configuration' (-[SBPlatformController
discoverCurrentConfiguration], SBPlatformController.m:594). It (and MobileGestalt) loads
SpringBoard.app/<model>.plist; only K93AP.plist (iPad 2) exists. ios-overlay/apply.sh now copies
K93AP.plist to samsung,goyawifi.plist on the device (no Apple file in the repo).

Run 90: SpringBoard stays up ("Unknown Device Type. Using UIUserInterfaceIdiomPad based on screen size",
"lockdown says the device is: [Unactivated]", push store migration, GSCapabilities opengles-1/-2,
CAWindowServer.DisplayChanged). At 57 s backboardd sends its first SwapEnd records (selector 5, 216 bytes):
word 0 = swap/transaction number (1, 2, 3...), 1 = surface id (1), 6/7 = source size 0x400 x 0x258,
18/19 and 36/37 = destination sizes, 28 = 1, 46/47 = masks (0x80000007 on the first swap, then 1),
48 = 0xff000000 (background). Surface 1 is the live framebuffer, so nothing needs copying for it.

### SpringBoard stays up: iPad 2 identity (runs 91-95)
Runs 91-94: SpringBoard aborted every few seconds after ~60 s (timing-dependent; heavy tracing hid
it), and each time backboardd then crashed in CoreAnimation's CPU path (CGBlt_fillBytes writing to
0x1). Run 94 (`pxa_asl_name=*`): uncaught NSInvalidArgumentException "setObjectForKey: object cannot
be nil (key: 1936224119)" = 'show'. SpringBoard is PIE (slide = exec mach_header - 0x1000, here
0xea000); the frame is -[SBAwayLockBar ...] after _unselectedImageForButtonTag:interfaceOrientation:,
which does [UIImage imageNamed:@"SlideshowPortrait.png"]. Only SlideshowPortrait~ipad.png exists, and
UIKit picks ~ipad only when MobileGestalt knows the device class; MobileGestalt takes the hardware
model from the root compatible[0] and logged "Could not get device class" / "unknown hardware
samsung,goyawifi".
Fix: devicetree/goyawifi.dtsi root now has compatible = "K93AP", "iPad2,1", "samsung,goyawifi",
"marvell,pxa988", "AppleARM" and model = "iPad2,1" (nothing in the kernel or loader matches on them).
runboot.sh pushes DeviceTree.bin too. Run 95: no device-class errors, SpringBoard and backboardd both
alive at 120 s, backboardd presenting frames on surface 1 with vsync. Remaining MobileGestalt notes:
"screen parameters are unexpected: MGScreenClass600x1024x1x170", "invalid product id '(null)'",
"camera-rear property of IODeviceTree:/arm-io/isp is invalid".
The overlay's samsung,goyawifi.plist copy is now unused (K93AP.plist is found directly).

Debugging aids: `pxa_asl_name=<name>|*` logs only ASL message text (mach_msg id 118, first OOL
buffer, up to 2 KB) without the syscall trace, so the 448 KB RAM log does not fill. Tools:
build/inspect/sb-dis.sh, sb-methods.sh, macho-ptr.py, hfs-name.sh (UTF-16 catalog search).

### First picture: the lock screen (runs 96-103)
Run 96: SpringBoard and backboardd up for 180 s, backboardd swapping surface 1, but the screen kept the
kernel console. Runs 97-98 (`pxa_io_name`, pixel sampling at each SwapEnd): backboardd never looks up a
GPU or loads a GL driver; CA presents surface 1 directly and draws on the CPU. The framebuffer did not
change between swaps because SpringBoard's main thread was blocked:
-[UIApplication _run] -> _reportAppLaunchFinished -> CA commit -> -[UIKBKeyplaneView displayLayer:] ->
UIKeyboardCache -> beginBackgroundTaskWithExpirationHandler: -> SBSProcessAssertionCreateForPID, which
waits forever on [BKSProcessAssertion initWithPID:flags:reason:name:withHandler:] (XPC to backboardd's
com.apple.backboard.processassertionconnection). "create_cesm_context" is lockdownd's activation code.
Every XPC user logged "Bug: 10B329: libxpc.dylib + 8339 ... 0x4": libxpc calls
mach_port_set_attributes(task, port, 4 = MACH_PORT_TEMPOWNER, 0, 0), which this kernel rejected with
KERN_INVALID_ARGUMENT. Fix: osfmk/ipc/mach_port.c accepts flavours 4 and 5 (importance donation) as
no-ops on PXA988. Run 101: SpringBoard runs on (assertions, BulletinBoard, app deactivation).
Run 101 then: backboardd crashed in CA's software span writer (str to 0x00000001) right after creating a
1024x600 PurpleGfxMem surface and locking it. iOS 6 IOSurface reads the lock reply (selectors 2-5, struct
out 0x548) as the whole info block, word 0 = base address; the driver returned only the 4-byte seed, so
the base address became 1. Fix: lock/unlock return the full info block (describe) when asked for 0x548.
Run 102: pixels from 68.8 s, stable to 150 s. Run 103 (photo): the iPad 2 iOS 6 lock screen at 1024x600,
"iPad", clock "4:01 Wednesday, December 31", 1% battery, "Enter Passcode" with the full keyboard (the
passcode prompt is because AppleKeyStore is missing). The kernel console stops drawing at the first swap
(`goya_console_off=0` keeps it). No touch yet.

Debugging aids: `pxa_io_name=<name>|*` and `pxa_io_max` (IOKit lookups/opens/methods, file paths, XPC
messages with their text); `pxa_systrace_name2`, `pxa_systrace_after=<s>`; build/inspect/cache-objc.py
(cache address -> Objective-C method), objc-find.sh, image-base.py, which-image.py.

Next: touch (BT532 on TWSI1 as an IOHID digitizer service), AppleKeyStore (passcode prompt).

## Touch and no passcode (runs 104-108)

Touch: IOS7GoyaTouch.cpp drives the Zinitix BT532 over TWSI1 (polled I2C and init sequence from
goyatouch; INT is GPIO94) and publishes it as an `IOHIDEventService` that IOHIDLib's
IOHIDEventServiceClass can use: an IODataQueue of serialized iOS 6 IOHIDEvents (a hand digitizer event
with one finger child), notification port type 0, method 0 open. Screen x = raw y, screen y = 599 - raw
x; `goya_touch_map` (1 swap, 2 mirror x, 4 mirror y) adjusts it, `goya_touch=0` turns it off.
Runs 105 and 108: backboardd opens it, and taps and drags are queued as down/move/up events.
backboardd's method 2 (s0 = 3, 56-byte struct) still returns Unsupported.

Passcode: MobileKeyBag talks to an "AppleKeyStore" IOService (type 0, selectors 0-23). IOS7GoyaKeyStore.cpp
is a stand-in. Selector 17 (lock state) returns 3 = no passcode (`goya_lockstate=<n>` overrides);
everything else succeeds with empty outputs and is logged. Runs 107-108: keybagd calls selector 14 and
SpringBoard calls selector 17. The AppleKeyStore and keybag errors are gone.
Runs 106 and 107 lost the UI to the rare crash (launchctl at 14 s; a forked launchd at 57 s); run 108
was clean apart from a syslogd crash.

## The "rare launchd crash" was unsaved NEON registers (runs 99, 106-116)

launchd (pid 1) died in its log queue pack (launchd vm 0x18314: mig_allocate(logmsg_queue_sz), then
memcpy each queued message): the 5.9 MB buffer (fault-map dump, run 111) was overrun by one page, with
124k pages free. The queue was megabytes of "Bug: 10B329: launchd + 16783: 0x2/0x3/0x4" (run 114, logged
from launchd's big OOL replies): launchd's kqueue helper thread loops on select(kq + 1, &rfds, 0, 0, 0)
and asserts the result is 1. The kernel saw rfds = 0xffffffff, nd 4 (run 115). launchd builds rfds from
d8/d9, zeroed once before the loop, and those came back from the blocking syscall holding another
thread's data. Cause: VFP context switching is lazy (load on the first VFP/NEON instruction trap,
save on switch-out), but the UEFI loader leaves FPEXC.EN set (0x40000000) and init_vfp never cleared it,
so no thread ever trapped and all threads shared the live registers. Fix: arm_init.c clears FPEXC.EN
after init_vfp on PXA988. Run 116: no select errors, no launchd Bug lines, no crashes.

Debugging aids added: on a failed user data fault the kernel prints the map entries around the
address and the page counts (vm_map.c pxa_vm_map_describe); "launchdool:" logs launchd's out-of-line
sends of 16 KB or more; "pxaselect:" logs launchd select() calls that do not return 1.

Run 117 (watched): stable for 300 s, no crashes. No passcode prompt, and touch works on the lock
screen (confirmed on the device).

## Speed (runs 118-121)

Boot check (pe_pxa988.c pxa_perf_report): core 1204 MHz, L1 I/D caches and branch prediction on,
memset 1.7 GB/s, about 120 ns per L1 miss: the PL310 L2 cache controller (0xD1DFB000, id 410000c9)
is present but disabled (ctrl 0). One core only (cpus=1).
The big cost was the framebuffer: it is outside managed RAM, so pmap gave every mapping of it,
including backboardd's renderer mapping, no cache bits (strongly ordered), and iOS 6's software
Core Animation ran at DRAM speed. pmap now honours the caller's cache mode for the framebuffer's
pages (registered by the display driver; other unmanaged memory unchanged): the renderer's mapping is
write-back cached and SwapEnd cleans the L1 data cache (goya_fb_cache=0: write-combined instead).
Run 120: 26.9 swaps per second while the lock screen animates (3.3 before the UI was up); the display
driver logs the swap rate every 5 s.
The "freeze" after that was iOS putting the idle lock screen to sleep: the driver ignores display
power, so the last frame stays, and touch does not wake an iPad (no button driver yet). The overlay now
installs /Library/Managed Preferences/mobile/com.apple.springboard.plist with SBDisableIdleSleep,
SBDontLockEver and SBDontDimOrLockOnAC. Run 121 (watched): usable for a CPU-rendered iOS.
Next for speed: enable the L2 (needs L2 maintenance for SD DMA and page tables), then SMP.
