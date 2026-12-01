/** @file
  GoyaDarwinBoot: start an ARM XNU kernel (xnu-hd2, BOARD_CONFIG_PXA988) on the
  Galaxy Tab 3 7.0 WiFi (goyawifi, PXA986).

  Files, all in \darwin\ on the volume this application was started from:
    mach_kernel      the kernel, a plain Mach-O (build/xnu/obj/DEBUG_ARM_PXA988/mach_kernel)
    DeviceTree.bin   the Apple flattened device tree (ios-port/devicetree/goyawifi.dtsi,
                     built by scripts/build-devicetree.sh)
    ramdisk.dmg      optional HFS+ root ramdisk, entered as /chosen/memory-map/RAMDisk
    boot-args.txt    optional kernel command line (one line); default below

  What it does, as GenericBooter's init/bootx.c does in QEMU:
    - places the kernel at PhysBase + (vmaddr - 0x80000000), virtBase 0x80000000,
      followed by the ramdisk, the device tree and boot_args;
    - names the first /chosen/memory-map placeholder (MemoryMapReserved-N, from
      Skeleton.dtsi) "RAMDisk" = { physical base, size }, in place, so the tree
      does not have to be re-flattened;
    - boot_args->Video = the GOP framebuffer (0x17000000, 1024x600, 32 bpp);
    - starts the goyalog RAM log at 0x08100000 (State = running) with its own
      lines; the kernel appends to it. If the kernel hangs and the tablet is
      reset, the firmware saves it to \goya\logs and starts TWRP;
    - ExitBootServices, MMU and caches off (DarwinJump.S), r0 = boot_args.

  Memory: XNU gets PhysBase..0x3FFFFFFF. Below it: the CP carve-out
  0x06000000-0x080FFFFF (never touched), the RAM log, CPU1's parking pages and the
  framebuffer at 0x17000000. The kernel calls no UEFI runtime service.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/

#include <Uefi.h>
#include <Guid/FileInfo.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>

#include <Library/MemoryAllocationLib.h>
#include <Library/PrintLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiLib.h>
#include <Protocol/GraphicsOutput.h>
#include <Protocol/LoadedImage.h>
#include <Protocol/SimpleFileSystem.h>

VOID
GoyaDarwinJump (
  IN UINT32  Entry,
  IN UINT32  BootArgs
  );

//
// Memory layout
//
#define DARWIN_PHYS_BASE      0x17300000U        // above the framebuffer (0x17000000 + 3 MiB)
#define DARWIN_MEM_END        0x40000000U        // 1 GiB LPDDR2
#define DARWIN_VIRT_BASE      0x80000000U
#define DARWIN_DEFAULT_ARGS   "-v debug=0x14e rd=md0 cpus=1"

//
// boot_args (GenericBooter include/boot_args.h, xnu pexpert/arm/boot.h), version 2
//
#define BOOT_LINE_LENGTH      256

#pragma pack(1)
typedef struct {
  UINT32    v_baseAddr;
  UINT32    v_display;
  UINT32    v_rowBytes;
  UINT32    v_width;
  UINT32    v_height;
  UINT32    v_depth;
} DARWIN_BOOT_VIDEO;

typedef struct {
  UINT16               Revision;
  UINT16               Version;
  UINT32               virtBase;
  UINT32               physBase;
  UINT32               memSize;
  UINT32               topOfKernelData;
  DARWIN_BOOT_VIDEO    Video;
  UINT32               machineType;
  UINT32               deviceTreeP;        // virtual
  UINT32               deviceTreeLength;
  CHAR8                commandLine[BOOT_LINE_LENGTH];
} DARWIN_BOOT_ARGS;
#pragma pack()

//
// Mach-O (32-bit)
//
#define MH_MAGIC              0xFEEDFACEU
#define CPU_TYPE_ARM          12
#define MH_EXECUTE            2
#define LC_SEGMENT            0x1
#define LC_UNIXTHREAD         0x5
#define ARM_THREAD_STATE      1

typedef struct {
  UINT32    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags;
} MACH_HEADER;

typedef struct {
  UINT32    cmd, cmdsize;
  CHAR8     segname[16];
  UINT32    vmaddr, vmsize, fileoff, filesize, maxprot, initprot, nsects, flags;
} SEGMENT_COMMAND;

typedef struct {
  UINT32    cmd, cmdsize, flavor, count;
  UINT32    r[13], sp, lr, pc, cpsr;
} ARM_THREAD_COMMAND;

//
// goyalog (WinRT/drivers/common/goyalog.h, Platform/Samsung/GoyaWifiPkg/Include/GoyaLog.h)
//
#define GOYALOG_PHYS          0x08100000U
#define GOYALOG_MAGIC0        0x41594F47U     // "GOYA"
#define GOYALOG_MAGIC1        0x31474F4CU     // "LOG1"
#define GOYALOG_TEXT_OFF      0x00000100U
#define GOYALOG_CRASH_OFF     0x00070000U
#define GOYALOG_TEXT_MAX      (GOYALOG_CRASH_OFF - GOYALOG_TEXT_OFF)
#define GOYALOG_RUNNING       1
#define GOYALOG_SHUTDOWN      3

typedef struct {
  UINT32    Magic0, Magic1, State, Boot, Used, Uptime, CrashUsed, StopCode;
  UINT32    Slot[8][4];
} GOYALOG_HDR;

STATIC volatile GOYALOG_HDR  *mLog = (volatile GOYALOG_HDR *)(UINTN)GOYALOG_PHYS;

STATIC
VOID
LogStart (
  VOID
  )
{
  UINT32  Boot;

  Boot = ((mLog->Magic0 == GOYALOG_MAGIC0) && (mLog->Magic1 == GOYALOG_MAGIC1)) ? mLog->Boot + 1 : 1;
  mLog->Magic0 = 0;
  ZeroMem ((VOID *)mLog, sizeof (GOYALOG_HDR));
  mLog->State  = GOYALOG_RUNNING;
  mLog->Boot   = Boot;
  mLog->Magic1 = GOYALOG_MAGIC1;
  mLog->Magic0 = GOYALOG_MAGIC0;
}

/** Print to the console and append to the RAM log. */
STATIC
VOID
EFIAPI
Say (
  IN CONST CHAR8  *Format,
  ...
  )
{
  CHAR8    Buf[256];
  VA_LIST  Args;
  UINTN    Len;
  UINTN    Index;

  VA_START (Args, Format);
  Len = AsciiVSPrint (Buf, sizeof (Buf), Format, Args);
  VA_END (Args);

  AsciiPrint ("%a", Buf);
  for (Index = 0; Index < Len; Index++) {
    if ((Buf[Index] != '\r') && (mLog->Used < GOYALOG_TEXT_MAX)) {
      ((volatile CHAR8 *)mLog)[GOYALOG_TEXT_OFF + mLog->Used++] = Buf[Index];
    }
  }
}

/** Stop without entering the kernel: the log is kept as a clean "shutdown" one. */
STATIC
EFI_STATUS
Fail (
  IN EFI_STATUS   Status,
  IN CONST CHAR8  *What
  )
{
  Say ("GoyaDarwinBoot: %a: %r - not starting the kernel\n", What, Status);
  mLog->State = GOYALOG_SHUTDOWN;
  return Status;
}

STATIC
EFI_STATUS
ReadWholeFile (
  IN  EFI_FILE_PROTOCOL  *Dir,
  IN  CHAR16             *Name,
  OUT VOID               **Data,
  OUT UINTN              *Size
  )
{
  EFI_STATUS         Status;
  EFI_FILE_PROTOCOL  *File;
  EFI_FILE_INFO      *Info;
  UINTN              InfoSize;
  UINTN              Read;

  *Data = NULL;
  *Size = 0;
  Status = Dir->Open (Dir, &File, Name, EFI_FILE_MODE_READ, 0);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  InfoSize = SIZE_OF_EFI_FILE_INFO + 512;
  Info     = AllocatePool (InfoSize);
  if (Info == NULL) {
    File->Close (File);
    return EFI_OUT_OF_RESOURCES;
  }

  Status = File->GetInfo (File, &gEfiFileInfoGuid, &InfoSize, Info);
  if (!EFI_ERROR (Status)) {
    Read  = (UINTN)Info->FileSize;
    *Data = AllocatePool (Read + 1);
    if (*Data == NULL) {
      Status = EFI_OUT_OF_RESOURCES;
    } else {
      Status = File->Read (File, &Read, *Data);
      if (!EFI_ERROR (Status) && (Read != Info->FileSize)) {
        Status = EFI_END_OF_FILE;
      }

      ((CHAR8 *)*Data)[Read] = 0;
      *Size                  = Read;
    }
  }

  FreePool (Info);
  File->Close (File);
  if (EFI_ERROR (Status) && (*Data != NULL)) {
    FreePool (*Data);
    *Data = NULL;
  }

  return Status;
}

//
// Mach-O
//

typedef struct {
  UINT32    VmLow;
  UINT32    VmHigh;
  UINT32    Entry;      // virtual
} KERNEL_INFO;

STATIC
EFI_STATUS
MachOScan (
  IN  UINT8        *Image,
  IN  UINTN        Size,
  OUT KERNEL_INFO  *Info
  )
{
  MACH_HEADER  *Hdr = (MACH_HEADER *)Image;
  UINT8        *Cmd;
  UINT32       Index;

  if ((Size < sizeof (MACH_HEADER)) || (Hdr->magic != MH_MAGIC) ||
      (Hdr->cputype != CPU_TYPE_ARM) || (Hdr->filetype != MH_EXECUTE) ||
      (sizeof (MACH_HEADER) + Hdr->sizeofcmds > Size))
  {
    return EFI_UNSUPPORTED;
  }

  Info->VmLow  = MAX_UINT32;
  Info->VmHigh = 0;
  Info->Entry  = 0;
  Cmd          = Image + sizeof (MACH_HEADER);
  for (Index = 0; Index < Hdr->ncmds; Index++) {
    UINT32  CmdType = ((UINT32 *)Cmd)[0];
    UINT32  CmdSize = ((UINT32 *)Cmd)[1];

    if ((CmdSize < 8) || (Cmd + CmdSize > Image + sizeof (MACH_HEADER) + Hdr->sizeofcmds)) {
      return EFI_VOLUME_CORRUPTED;
    }

    if (CmdType == LC_SEGMENT) {
      SEGMENT_COMMAND  *Seg = (SEGMENT_COMMAND *)Cmd;

      if (Seg->vmsize != 0) {
        if ((Seg->vmaddr < DARWIN_VIRT_BASE) || ((UINT64)Seg->fileoff + Seg->filesize > Size) ||
            (Seg->filesize > Seg->vmsize))
        {
          return EFI_VOLUME_CORRUPTED;
        }

        Info->VmLow  = MIN (Info->VmLow, Seg->vmaddr);
        Info->VmHigh = MAX (Info->VmHigh, Seg->vmaddr + Seg->vmsize);
      }
    } else if (CmdType == LC_UNIXTHREAD) {
      ARM_THREAD_COMMAND  *Thread = (ARM_THREAD_COMMAND *)Cmd;

      if ((Thread->flavor == ARM_THREAD_STATE) && (CmdSize >= sizeof (ARM_THREAD_COMMAND))) {
        Info->Entry = Thread->pc;
      }
    }

    Cmd += CmdSize;
  }

  if ((Info->VmHigh == 0) || (Info->Entry < Info->VmLow) || (Info->Entry >= Info->VmHigh)) {
    return EFI_VOLUME_CORRUPTED;
  }

  return EFI_SUCCESS;
}

/** Copy every segment to PhysBase + (vmaddr - virtBase). The region is already zero (BSS). */
STATIC
VOID
MachOLoad (
  IN UINT8   *Image,
  IN UINT32  PhysBase
  )
{
  MACH_HEADER  *Hdr = (MACH_HEADER *)Image;
  UINT8        *Cmd = Image + sizeof (MACH_HEADER);
  UINT32       Index;

  for (Index = 0; Index < Hdr->ncmds; Index++) {
    if (((UINT32 *)Cmd)[0] == LC_SEGMENT) {
      SEGMENT_COMMAND  *Seg = (SEGMENT_COMMAND *)Cmd;

      if ((Seg->vmsize != 0) && (Seg->filesize != 0)) {
        CopyMem (
          (VOID *)(UINTN)(PhysBase + (Seg->vmaddr - DARWIN_VIRT_BASE)),
          Image + Seg->fileoff,
          Seg->filesize
          );
      }
    }

    Cmd += ((UINT32 *)Cmd)[1];
  }
}

//
// Apple flattened device tree: node = { nProperties, nChildren, properties, children },
// property = { name[32], length (bit 31: placeholder), value padded to 4 bytes }.
//
#define DT_PROP_NAME_LEN   32
#define DT_LEN_MASK        0x7FFFFFFFU

/** Size of the node at P (with its children), or 0 if it runs past End. */
STATIC
UINTN
DtNodeSize (
  IN UINT8  *P,
  IN UINT8  *End
  )
{
  UINT8   *Start = P;
  UINT32  Props;
  UINT32  Kids;
  UINT32  Index;
  UINTN   Kid;

  if (P + 8 > End) {
    return 0;
  }

  Props = ((UINT32 *)P)[0];
  Kids  = ((UINT32 *)P)[1];
  P    += 8;
  for (Index = 0; Index < Props; Index++) {
    if (P + DT_PROP_NAME_LEN + 4 > End) {
      return 0;
    }

    P += DT_PROP_NAME_LEN + 4 + ALIGN_VALUE (*(UINT32 *)(P + DT_PROP_NAME_LEN) & DT_LEN_MASK, 4);
  }

  for (Index = 0; Index < Kids; Index++) {
    Kid = DtNodeSize (P, End);
    if (Kid == 0) {
      return 0;
    }

    P += Kid;
  }

  return (P <= End) ? (UINTN)(P - Start) : 0;
}

/** Property Name of the node at Node, or NULL. */
STATIC
UINT8 *
DtFindProp (
  IN  UINT8        *Node,
  IN  CONST CHAR8  *Name
  )
{
  UINT32  Props = ((UINT32 *)Node)[0];
  UINT8   *P    = Node + 8;
  UINT32  Index;

  for (Index = 0; Index < Props; Index++) {
    if (AsciiStrnCmp ((CHAR8 *)P, Name, DT_PROP_NAME_LEN) == 0) {
      return P;
    }

    P += DT_PROP_NAME_LEN + 4 + ALIGN_VALUE (*(UINT32 *)(P + DT_PROP_NAME_LEN) & DT_LEN_MASK, 4);
  }

  return NULL;
}

/** Child of Node whose "name" property is Name, or NULL. The tree was checked by DtNodeSize. */
STATIC
UINT8 *
DtFindChild (
  IN UINT8        *Node,
  IN UINT8        *End,
  IN CONST CHAR8  *Name
  )
{
  UINT32  Props = ((UINT32 *)Node)[0];
  UINT32  Kids  = ((UINT32 *)Node)[1];
  UINT8   *P    = Node + 8;
  UINT8   *NameProp;
  UINT32  Index;

  for (Index = 0; Index < Props; Index++) {
    P += DT_PROP_NAME_LEN + 4 + ALIGN_VALUE (*(UINT32 *)(P + DT_PROP_NAME_LEN) & DT_LEN_MASK, 4);
  }

  for (Index = 0; Index < Kids; Index++) {
    NameProp = DtFindProp (P, "name");
    if ((NameProp != NULL) &&
        (AsciiStrnCmp ((CHAR8 *)NameProp + DT_PROP_NAME_LEN + 4, Name, *(UINT32 *)(NameProp + DT_PROP_NAME_LEN) & DT_LEN_MASK) == 0))
    {
      return P;
    }

    P += DtNodeSize (P, End);
  }

  return NULL;
}

/** Rename the first free /chosen/memory-map placeholder to RangeName = { Base, Size }. */
STATIC
EFI_STATUS
DtAddMemoryRange (
  IN UINT8        *Tree,
  IN UINTN        TreeSize,
  IN CONST CHAR8  *RangeName,
  IN UINT32       Base,
  IN UINT32       Size
  )
{
  UINT8   *End = Tree + TreeSize;
  UINT8   *Chosen;
  UINT8   *Map;
  UINT8   *Prop;
  CHAR8   Slot[DT_PROP_NAME_LEN];
  UINTN   Index;

  if (DtNodeSize (Tree, End) == 0) {
    return EFI_VOLUME_CORRUPTED;
  }

  Chosen = DtFindChild (Tree, End, "chosen");
  Map    = (Chosen != NULL) ? DtFindChild (Chosen, End, "memory-map") : NULL;
  if (Map == NULL) {
    return EFI_NOT_FOUND;
  }

  for (Index = 0; Index < 16; Index++) {
    AsciiSPrint (Slot, sizeof (Slot), "MemoryMapReserved-%d", Index);
    Prop = DtFindProp (Map, Slot);
    if ((Prop != NULL) && ((*(UINT32 *)(Prop + DT_PROP_NAME_LEN) & DT_LEN_MASK) == 8)) {
      ZeroMem (Prop, DT_PROP_NAME_LEN);
      AsciiStrCpyS ((CHAR8 *)Prop, DT_PROP_NAME_LEN, RangeName);
      *(UINT32 *)(Prop + DT_PROP_NAME_LEN)     = 8;
      *(UINT32 *)(Prop + DT_PROP_NAME_LEN + 4) = Base;
      *(UINT32 *)(Prop + DT_PROP_NAME_LEN + 8) = Size;
      return EFI_SUCCESS;
    }
  }

  return EFI_OUT_OF_RESOURCES;
}

//
// Entry point
//

EFI_STATUS
EFIAPI
GoyaDarwinBootMain (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_STATUS                       Status;
  EFI_LOADED_IMAGE_PROTOCOL        *Loaded;
  EFI_SIMPLE_FILE_SYSTEM_PROTOCOL  *Fs;
  EFI_FILE_PROTOCOL                *Root;
  EFI_FILE_PROTOCOL                *Dir;
  EFI_GRAPHICS_OUTPUT_PROTOCOL     *Gop;
  VOID                             *Kernel;
  VOID                             *Ramdisk;
  VOID                             *Tree;
  VOID                             *ArgsFile;
  UINTN                            KernelSize;
  UINTN                            RamdiskSize;
  UINTN                            TreeSize;
  UINTN                            ArgsSize;
  KERNEL_INFO                      Info;
  UINT32                           PhysBase;
  UINT32                           Pos;
  UINT32                           RamdiskPhys;
  UINT32                           TreePhys;
  UINT32                           ArgsPhys;
  UINT32                           Top;
  UINT32                           EntryPhys;
  EFI_PHYSICAL_ADDRESS             Region;
  UINTN                            RegionSize;
  DARWIN_BOOT_ARGS                 *Args;
  CHAR8                            *Line;
  UINTN                            Index;
  UINTN                            MapSize;
  UINTN                            MapKey;
  UINTN                            DescSize;
  UINT32                           DescVer;
  EFI_MEMORY_DESCRIPTOR            *Map;

  LogStart ();
  Say ("GoyaDarwinBoot 0.1 (PXA988 / goyawifi)\n");

  //
  // Files
  //
  Status = gBS->HandleProtocol (ImageHandle, &gEfiLoadedImageProtocolGuid, (VOID **)&Loaded);
  if (!EFI_ERROR (Status)) {
    Status = gBS->HandleProtocol (Loaded->DeviceHandle, &gEfiSimpleFileSystemProtocolGuid, (VOID **)&Fs);
  }

  if (!EFI_ERROR (Status)) {
    Status = Fs->OpenVolume (Fs, &Root);
  }

  if (!EFI_ERROR (Status)) {
    Status = Root->Open (Root, &Dir, L"\\darwin", EFI_FILE_MODE_READ, 0);
  }

  if (EFI_ERROR (Status)) {
    return Fail (Status, "opening \\darwin on the boot volume");
  }

  Status = ReadWholeFile (Dir, L"mach_kernel", &Kernel, &KernelSize);
  if (EFI_ERROR (Status)) {
    return Fail (Status, "reading \\darwin\\mach_kernel");
  }

  Status = ReadWholeFile (Dir, L"DeviceTree.bin", &Tree, &TreeSize);
  if (EFI_ERROR (Status)) {
    return Fail (Status, "reading \\darwin\\DeviceTree.bin");
  }

  if (EFI_ERROR (ReadWholeFile (Dir, L"ramdisk.dmg", &Ramdisk, &RamdiskSize))) {
    Ramdisk     = NULL;
    RamdiskSize = 0;
  }

  Line = DARWIN_DEFAULT_ARGS;
  if (!EFI_ERROR (ReadWholeFile (Dir, L"boot-args.txt", &ArgsFile, &ArgsSize))) {
    Line = ArgsFile;
    for (Index = 0; Index < ArgsSize; Index++) {
      if ((Line[Index] == '\r') || (Line[Index] == '\n')) {
        Line[Index] = 0;
        break;
      }
    }
  }

  Say ("  mach_kernel %u bytes, DeviceTree.bin %u, ramdisk.dmg %u\n", KernelSize, TreeSize, RamdiskSize);

  Status = MachOScan (Kernel, KernelSize, &Info);
  if (EFI_ERROR (Status)) {
    return Fail (Status, "mach_kernel is not an ARM Mach-O kernel");
  }

  //
  // Layout: [kernel][ramdisk][device tree][boot_args] ... topOfKernelData (1 MiB aligned,
  // the kernel's first L1 table goes there and must start zeroed).
  //
  PhysBase = DARWIN_PHYS_BASE;
  if (Info.VmLow < DARWIN_VIRT_BASE + EFI_PAGE_SIZE) {
    return Fail (EFI_UNSUPPORTED, "kernel below virtBase + 4 KiB");
  }

  Pos         = ALIGN_VALUE (PhysBase + (Info.VmHigh - DARWIN_VIRT_BASE), EFI_PAGE_SIZE);
  RamdiskPhys = Pos;
  Pos         = ALIGN_VALUE (Pos + (UINT32)RamdiskSize, EFI_PAGE_SIZE);
  TreePhys    = Pos;
  Pos         = ALIGN_VALUE (Pos + (UINT32)TreeSize, 1024);
  ArgsPhys    = Pos;
  Pos        += sizeof (DARWIN_BOOT_ARGS);
  Top         = ALIGN_VALUE (Pos, SIZE_1MB);
  EntryPhys   = PhysBase + (Info.Entry - DARWIN_VIRT_BASE);

  Region     = PhysBase;
  RegionSize = (Top + SIZE_1MB) - PhysBase;      // + the first L1 table
  Status     = gBS->AllocatePages (AllocateAddress, EfiLoaderData, EFI_SIZE_TO_PAGES (RegionSize), &Region);
  if (EFI_ERROR (Status)) {
    return Fail (Status, "reserving the kernel region (in use by the firmware?)");
  }

  ZeroMem ((VOID *)(UINTN)PhysBase, RegionSize);

  MachOLoad (Kernel, PhysBase);
  if (RamdiskSize != 0) {
    CopyMem ((VOID *)(UINTN)RamdiskPhys, Ramdisk, RamdiskSize);
    Status = DtAddMemoryRange (Tree, TreeSize, "RAMDisk", RamdiskPhys, (UINT32)RamdiskSize);
    if (EFI_ERROR (Status)) {
      return Fail (Status, "adding RAMDisk to /chosen/memory-map in DeviceTree.bin");
    }
  }

  CopyMem ((VOID *)(UINTN)TreePhys, Tree, TreeSize);

  //
  // boot_args
  //
  Args = (DARWIN_BOOT_ARGS *)(UINTN)ArgsPhys;
  ZeroMem (Args, sizeof (*Args));
  Args->Revision         = 1;
  Args->Version          = 2;
  Args->virtBase         = DARWIN_VIRT_BASE;
  Args->physBase         = PhysBase;
  Args->memSize          = DARWIN_MEM_END - PhysBase;   // a multiple of 1 MiB
  Args->topOfKernelData  = Top;
  Args->machineType      = 0;
  Args->deviceTreeP      = TreePhys - PhysBase + DARWIN_VIRT_BASE;
  Args->deviceTreeLength = (UINT32)TreeSize;
  AsciiStrCpyS (Args->commandLine, BOOT_LINE_LENGTH, Line);

  Status = gBS->LocateProtocol (&gEfiGraphicsOutputProtocolGuid, NULL, (VOID **)&Gop);
  if (!EFI_ERROR (Status)) {
    Args->Video.v_baseAddr = (UINT32)Gop->Mode->FrameBufferBase;
    Args->Video.v_display  = 1;
    Args->Video.v_rowBytes = Gop->Mode->Info->PixelsPerScanLine * 4;
    Args->Video.v_width    = Gop->Mode->Info->HorizontalResolution;
    Args->Video.v_height   = Gop->Mode->Info->VerticalResolution;
    Args->Video.v_depth    = 32;
  }

  Say (
    "  kernel 0x%08x-0x%08x (entry 0x%08x), ramdisk 0x%08x, devicetree 0x%08x, boot_args 0x%08x\n",
    PhysBase + (Info.VmLow - DARWIN_VIRT_BASE),
    PhysBase + (Info.VmHigh - DARWIN_VIRT_BASE),
    EntryPhys,
    RamdiskPhys,
    TreePhys,
    ArgsPhys
    );
  Say (
    "  memory 0x%08x+0x%08x, top of kernel data 0x%08x, video 0x%08x %ux%u rowbytes %u\n",
    Args->physBase,
    Args->memSize,
    Args->topOfKernelData,
    Args->Video.v_baseAddr,
    Args->Video.v_width,
    Args->Video.v_height,
    Args->Video.v_rowBytes
    );
  Say ("  boot-args \"%a\"\n", Args->commandLine);
  Say ("GoyaDarwinBoot: ExitBootServices, entering the kernel\n");

  //
  // ExitBootServices. Nothing may print or allocate after the final GetMemoryMap.
  //
  Map     = NULL;
  MapSize = 0;
  for (Index = 0; Index < 8; Index++) {
    Status = gBS->GetMemoryMap (&MapSize, Map, &MapKey, &DescSize, &DescVer);
    if (Status == EFI_BUFFER_TOO_SMALL) {
      if (Map != NULL) {
        FreePool (Map);
      }

      MapSize += 8 * DescSize;
      Map      = AllocatePool (MapSize);
      if (Map == NULL) {
        return Fail (EFI_OUT_OF_RESOURCES, "memory map buffer");
      }

      continue;
    }

    if (EFI_ERROR (Status)) {
      return Fail (Status, "GetMemoryMap");
    }

    Status = gBS->ExitBootServices (ImageHandle, MapKey);
    if (!EFI_ERROR (Status)) {
      break;
    }
  }

  if (EFI_ERROR (Status)) {
    return Fail (Status, "ExitBootServices");
  }

  // Firmware services are gone; RAM log and kernel image reach DRAM in GoyaDarwinJump.
  GoyaDarwinJump (EntryPhys, ArgsPhys);

  // Not reached.
  CpuDeadLoop ();
  return EFI_ABORTED;
}
