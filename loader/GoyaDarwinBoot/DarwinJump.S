//
// GoyaDarwinJump (Entry, BootArgs): leave UEFI's MMU/cache state and enter XNU.
//
// XNU's locore builds its own page tables and must start with the MMU off. The
// edk2 ArmLib no longer has whole-cache set/way helpers, and nothing here may
// use the stack once the D-cache is off (dirty stack lines would be lost), so
// this runs in registers only:
//   1. mask IRQ/FIQ, turn the D-cache off (no new allocations),
//   2. clean+invalidate every data/unified cache level by set/way (ARMv7
//      CLIDR/CCSIDR walk), so no dirty UEFI line can be evicted later over
//      memory the kernel owns,
//   3. MMU and I-cache off, invalidate I-cache, branch predictor and TLB,
//   4. r0 = boot_args (physical), branch to the kernel entry (ARM state).
//
// The firmware leaves the PL310 outer cache disabled (Pxa988PlatformLib), so
// only the CPU caches matter. UEFI is identity mapped, so this code keeps
// running at the same address when the MMU goes off.
//
// SPDX-License-Identifier: BSD-2-Clause-Patent
//

  .syntax unified
  .arm
  .text
  .align 5

  .global GoyaDarwinJump
  .type   GoyaDarwinJump, %function
GoyaDarwinJump:
  cpsid   if
  mov     r11, r0                     // kernel entry (physical)
  mov     r12, r1                     // boot_args (physical)

  // 1. D-cache off
  mrc     p15, 0, r2, c1, c0, 0
  bic     r2, r2, #(1 << 2)           // C
  mcr     p15, 0, r2, c1, c0, 0
  dsb
  isb

  // 2. clean+invalidate all levels by set/way
  mrc     p15, 1, r0, c0, c0, 1       // CLIDR
  ands    r3, r0, #0x07000000         // LoC
  mov     r3, r3, lsr #23             // LoC * 2
  beq     5f
  mov     r10, #0                     // level * 2
1:
  add     r2, r10, r10, lsr #1        // level * 3
  mov     r1, r0, lsr r2
  and     r1, r1, #7                  // cache type at this level
  cmp     r1, #2
  blt     4f                          // no cache or I-cache only
  mcr     p15, 2, r10, c0, c0, 0      // CSSELR
  isb
  mrc     p15, 1, r1, c0, c0, 0       // CCSIDR
  and     r2, r1, #7
  add     r2, r2, #4                  // log2(line bytes)
  ldr     r4, =0x3FF
  ands    r4, r4, r1, lsr #3          // max way
  clz     r5, r4                      // way shift
  ldr     r7, =0x7FFF
  ands    r7, r7, r1, lsr #13         // max set
2:
  mov     r9, r4
3:
  orr     r6, r10, r9, lsl r5
  orr     r6, r6, r7, lsl r2
  mcr     p15, 0, r6, c7, c14, 2      // DCCISW
  subs    r9, r9, #1
  bge     3b
  subs    r7, r7, #1
  bge     2b
4:
  add     r10, r10, #2
  cmp     r3, r10
  bgt     1b
5:
  mov     r10, #0
  mcr     p15, 2, r10, c0, c0, 0      // CSSELR = L1
  dsb
  isb

  // 3. MMU, I-cache, branch prediction off; invalidate
  mrc     p15, 0, r2, c1, c0, 0
  bic     r2, r2, #(1 << 0)           // M
  bic     r2, r2, #(1 << 11)          // Z
  bic     r2, r2, #(1 << 12)          // I
  mcr     p15, 0, r2, c1, c0, 0
  dsb
  isb
  mov     r2, #0
  mcr     p15, 0, r2, c7, c5, 0       // ICIALLU
  mcr     p15, 0, r2, c7, c5, 6       // BPIALL
  mcr     p15, 0, r2, c8, c7, 0       // TLBIALL
  dsb
  isb

  // 4. enter the kernel
  mov     r0, r12
  mov     r1, #0
  mov     r2, #0
  bx      r11

  .ltorg
