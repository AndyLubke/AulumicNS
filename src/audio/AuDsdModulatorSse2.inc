{%MainUnit AuDsdModulator.pas}
{ ==============================================================================
  AulumicNS - AuDsdModulatorSse2.inc
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The modulator's loop for two channels at once (order 5 and order 7): the
  left channel in the low half of each SSE2 register, the right one in the
  high half. Every operation is the one TDsdModulator.Ramp does, in its
  order (additions and multiplications only swap their operands), so the
  bits are those of the Pascal loop.

  The block (ABlock, on a 16-byte boundary) holds pairs of doubles:
      0 ..  96   the states 0 .. 6
    112 .. 208   the weights 0 .. 6
    224 .. 256   the resonator feedbacks 0 .. 2
    272          the input (where the line stands), 288 its rise per sample
    304          1.0, 320 the sign bit
    336 ..       the registers Windows wants back unchanged (xmm6 and up)

  The bit of a channel: 0 <= sum, taken as a mask (no jump); what goes back
  into the first integrator is the input less the output, +1 or -1: 1.0 with
  the sign bit set where the mask is.
  The two bits of a sample come out of the mask as a number 0 .. 3; times
  129 and masked with 257 they stand at bit 0 (left) and bit 8 (right) and
  are shifted to the sample's place in the byte.
  =============================================================================}

procedure DsdRamp5Sse2(ABlock: Pointer; ABytes: PtrInt; ADstL, ADstR: PByte); assembler; nostackframe;
asm
  mov r10, rcx
  movapd [r10 + 336], xmm6
  movapd [r10 + 352], xmm7
  movapd [r10 + 368], xmm8
  movapd xmm0, [r10]
  movapd xmm1, [r10 + 16]
  movapd xmm2, [r10 + 32]
  movapd xmm3, [r10 + 48]
  movapd xmm4, [r10 + 64]
  movapd xmm5, [r10 + 272]
@nextbyte:
  xor r11d, r11d
  xor ecx, ecx
@nextbit:
  addpd xmm5, [r10 + 288]          // the input: one step up the line
  movapd xmm6, xmm0                // ((u + a0 x0) + (a1 x1 + a2 x2)) + (a3 x3 + a4 x4)
  mulpd xmm6, [r10 + 112]
  addpd xmm6, xmm5
  movapd xmm7, xmm1
  mulpd xmm7, [r10 + 128]
  movapd xmm8, xmm2
  mulpd xmm8, [r10 + 144]
  addpd xmm7, xmm8
  addpd xmm6, xmm7
  movapd xmm7, xmm3
  mulpd xmm7, [r10 + 160]
  movapd xmm8, xmm4
  mulpd xmm8, [r10 + 176]
  addpd xmm7, xmm8
  addpd xmm6, xmm7
  xorpd xmm7, xmm7                 // the bit: 0 <= sum
  cmppd xmm7, xmm6, 2
  movmskpd eax, xmm7
  andpd xmm7, [r10 + 320]          // +1 or -1 back
  xorpd xmm7, [r10 + 304]
  addpd xmm3, xmm2                 // x3 = (x3 + x2) - g1 x4
  movapd xmm8, xmm4
  mulpd xmm8, [r10 + 240]
  subpd xmm3, xmm8
  addpd xmm4, xmm3                 // x4 = x4 + x3
  addpd xmm1, xmm0                 // x1 = (x1 + x0) - g0 x2
  movapd xmm8, xmm2
  mulpd xmm8, [r10 + 224]
  subpd xmm1, xmm8
  addpd xmm2, xmm1                 // x2 = x2 + x1
  addpd xmm7, xmm5                 // x0 = x0 + (u + feedback)
  addpd xmm0, xmm7
  imul eax, eax, 129
  and eax, 257
  shl eax, cl
  or r11d, eax
  inc ecx
  cmp ecx, 8
  jne @nextbit
  mov byte ptr [r8], r11b
  shr r11d, 8
  mov byte ptr [r9], r11b
  inc r8
  inc r9
  dec rdx
  jnz @nextbyte
  movapd [r10], xmm0
  movapd [r10 + 16], xmm1
  movapd [r10 + 32], xmm2
  movapd [r10 + 48], xmm3
  movapd [r10 + 64], xmm4
  movapd [r10 + 272], xmm5
  movapd xmm6, [r10 + 336]
  movapd xmm7, [r10 + 352]
  movapd xmm8, [r10 + 368]
end;

procedure DsdRamp7Sse2(ABlock: Pointer; ABytes: PtrInt; ADstL, ADstR: PByte); assembler; nostackframe;
asm
  mov r10, rcx
  movapd [r10 + 336], xmm6
  movapd [r10 + 352], xmm7
  movapd [r10 + 368], xmm8
  movapd [r10 + 384], xmm9
  movapd [r10 + 400], xmm10
  movapd [r10 + 416], xmm11
  movapd xmm0, [r10]
  movapd xmm1, [r10 + 16]
  movapd xmm2, [r10 + 32]
  movapd xmm3, [r10 + 48]
  movapd xmm4, [r10 + 64]
  movapd xmm5, [r10 + 80]
  movapd xmm6, [r10 + 96]
  movapd xmm7, [r10 + 272]
@nextbyte:
  xor r11d, r11d
  xor ecx, ecx
@nextbit:
  addpd xmm7, [r10 + 288]          // the input: one step up the line
  movapd xmm8, xmm0                // ((u + a0 x0) + (a1 x1 + a2 x2)) +
  mulpd xmm8, [r10 + 112]          //   ((a3 x3 + a4 x4) + (a5 x5 + a6 x6))
  addpd xmm8, xmm7
  movapd xmm9, xmm1
  mulpd xmm9, [r10 + 128]
  movapd xmm10, xmm2
  mulpd xmm10, [r10 + 144]
  addpd xmm9, xmm10
  addpd xmm8, xmm9
  movapd xmm9, xmm3
  mulpd xmm9, [r10 + 160]
  movapd xmm10, xmm4
  mulpd xmm10, [r10 + 176]
  addpd xmm9, xmm10
  movapd xmm10, xmm5
  mulpd xmm10, [r10 + 192]
  movapd xmm11, xmm6
  mulpd xmm11, [r10 + 208]
  addpd xmm10, xmm11
  addpd xmm9, xmm10
  addpd xmm8, xmm9
  xorpd xmm9, xmm9                 // the bit: 0 <= sum
  cmppd xmm9, xmm8, 2
  movmskpd eax, xmm9
  andpd xmm9, [r10 + 320]          // +1 or -1 back
  xorpd xmm9, [r10 + 304]
  addpd xmm5, xmm4                 // x5 = (x5 + x4) - g2 x6
  movapd xmm10, xmm6
  mulpd xmm10, [r10 + 256]
  subpd xmm5, xmm10
  addpd xmm6, xmm5                 // x6 = x6 + x5
  addpd xmm3, xmm2                 // x3 = (x3 + x2) - g1 x4
  movapd xmm10, xmm4
  mulpd xmm10, [r10 + 240]
  subpd xmm3, xmm10
  addpd xmm4, xmm3                 // x4 = x4 + x3
  addpd xmm1, xmm0                 // x1 = (x1 + x0) - g0 x2
  movapd xmm10, xmm2
  mulpd xmm10, [r10 + 224]
  subpd xmm1, xmm10
  addpd xmm2, xmm1                 // x2 = x2 + x1
  addpd xmm9, xmm7                 // x0 = x0 + (u + feedback)
  addpd xmm0, xmm9
  imul eax, eax, 129
  and eax, 257
  shl eax, cl
  or r11d, eax
  inc ecx
  cmp ecx, 8
  jne @nextbit
  mov byte ptr [r8], r11b
  shr r11d, 8
  mov byte ptr [r9], r11b
  inc r8
  inc r9
  dec rdx
  jnz @nextbyte
  movapd [r10], xmm0
  movapd [r10 + 16], xmm1
  movapd [r10 + 32], xmm2
  movapd [r10 + 48], xmm3
  movapd [r10 + 64], xmm4
  movapd [r10 + 80], xmm5
  movapd [r10 + 96], xmm6
  movapd [r10 + 272], xmm7
  movapd xmm6, [r10 + 336]
  movapd xmm7, [r10 + 352]
  movapd xmm8, [r10 + 368]
  movapd xmm9, [r10 + 384]
  movapd xmm10, [r10 + 400]
  movapd xmm11, [r10 + 416]
end;
