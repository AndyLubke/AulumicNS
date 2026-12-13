unit ALDecSilk;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALDecSilk
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The speech codec of Opus (SILK; RFC 6716, section 4.2): one frame of 10 or
  20 ms per call, out at 48 kHz.

  The codec works at 8, 12 or 16 kHz. A frame holds, per channel: what kind
  of sound it is (voiced or not), a gain for each of its two or four parts,
  the shape of the vocal tract as a set of line frequencies, for voiced
  sound the pitch and a five-tap filter that repeats the sound one pitch
  period back, and the excitation as signed pulses. The decoder builds the
  excitation, runs it through the pitch filter and the vocal tract filter,
  and scales it. Two channels are stored as a mid and a side signal with two
  predictors. A resampler brings the result to 48 kHz.

  Everything is calculated in whole numbers, exactly as the format says: the
  encoder runs the same filters to know what the decoder will have, so a
  result that is off by one step would drift further with every frame. The
  routines that do this arithmetic - it wraps and saturates on purpose - run
  without range and overflow checks; the routines that read the frame and
  index tables by what they read run with them.

  A packet may carry a second, coarser copy of the frames before it; that
  copy is read past, not used.

  The decoder follows the reference decoder of RFC 6716 (libopus, BSD
  licence); see THIRD-PARTY-NOTICES.
  ============================================================================== }

interface

uses
  SysUtils, Math, AuAudioTypes, ALOpusRange;

const
  SILK_MAX_FRAME = 320;                // 20 ms at 16 kHz
  SILK_MAX_OUT = 960;                  // 20 ms at 48 kHz

type
  { A frame whose values the decoder cannot work with }
  ESilkError = class(Exception);

  TSilkResampler = record
    IIR: array[0..5] of Integer;
    FIR: array[0..7] of SmallInt;
    DelayBuf: array[0..47] of SmallInt;
    InputDelay, FsIn, FsOut, BatchSize, InvRatioQ16: Integer;
  end;

  TSilkIndices = record
    Gains: array[0..3] of Integer;
    LTP: array[0..3] of Integer;
    NLSF: array[0..16] of Integer;
    LagIndex: Integer;
    ContourIndex, SignalType, QuantOffsetType, NLSFInterpCoefQ2, PERIndex, LTPScaleIndex, Seed: Integer;
  end;

  TSilkChannel = record
    PrevGainQ16: Integer;
    ExcQ14: array[0..SILK_MAX_FRAME - 1] of Integer;
    Guard0: QWord;
    SLPCQ14: array[0..15] of Integer;
    Guard1: QWord;
    OutBuf: array[0..SILK_MAX_FRAME + 2 * 80 - 1] of SmallInt;
    Guard2: QWord;
    LagPrev, LastGainIndex: Integer;
    FsKHz, NbSubfr, FrameLength, SubfrLength, LtpMemLength, LpcOrder: Integer;
    PrevNLSF: array[0..15] of SmallInt;
    FirstFrameAfterReset: Boolean;
    FramesDecoded, FramesPerPacket: Integer;
    EcPrevSignalType, EcPrevLagIndex: Integer;
    VAD: array[0..2] of Integer;
    LBRRFlag: Integer;
    LBRRFlags: array[0..2] of Integer;
    Resampler: TSilkResampler;
    Guard3: QWord;
    Ind: TSilkIndices;
    PrevSignalType: Integer;
  end;

  TSilkControl = record
    PredCoefQ12: array[0..1, 0..15] of SmallInt;
    GainsQ16: array[0..3] of Integer;
    PitchL: array[0..3] of Integer;
    LTPCoefQ14: array[0..19] of SmallInt;
    LTPScaleQ14: Integer;
  end;

  TSilkPulses = array[0..SILK_MAX_FRAME - 1] of SmallInt;
  TSilkFrame = array[0..SILK_MAX_FRAME + 1] of SmallInt;

  { TSilkDecoder }

  TSilkDecoder = class
  private
    FApiChannels: Integer;
    FPrevApi, FPrevInternal: Integer;
    FPrevOnlyMiddle: Boolean;
    FCh: array[0..1] of TSilkChannel;
    FPredPrevQ13: array[0..1] of Integer;
    FMid, FSide: array[0..1] of SmallInt;
    FRd: POpusRange;

    FPulses: TSilkPulses;
    FGuard0: QWord;
    FTmp: array[0..1] of TSilkFrame;
    FGuard1: QWord;
    FRsOut: array[0..SILK_MAX_OUT - 1] of SmallInt;
    FGuard2: QWord;
    FRsBuf: array[0..2 * 160 + 8 - 1] of SmallInt;
    FGuard3: QWord;
    FSLTP: array[0..SILK_MAX_FRAME - 1] of SmallInt;
    FGuard4: QWord;
    FSLTPQ15: array[0..2 * SILK_MAX_FRAME - 1] of Integer;
    FGuard5: QWord;
    FResQ14: array[0..79] of Integer;
    FGuard6: QWord;
    FWorkLPC: array[0..80 + 16 - 1] of Integer;
    FGuard7: QWord;

    procedure SetGuards;
    procedure ResetChannel(var C: TSilkChannel);
    procedure SetFs(var C: TSilkChannel; AFsKHz: Integer);
    procedure DecodeIndices(var C: TSilkChannel; AFrameIndex: Integer; ALBRR: Boolean; ACond: Integer);
    procedure DecodePulses(ASignalType, AQuantOffsetType, AFrameLength: Integer);
    procedure ShellDecode(AAt, ATotal: Integer);
    procedure DecodeParameters(var C: TSilkChannel; var Ctl: TSilkControl; ACond: Integer);
    procedure DecodeCore(var C: TSilkChannel; var Ctl: TSilkControl; AOut: PSmallInt);
    procedure DecodeFrame(var C: TSilkChannel; AOut: PSmallInt; ACond: Integer);
    procedure StereoPred(out APred: array of Integer);
    procedure MSToLR(const APred: array of Integer; AFsKHz, AFrameLength: Integer);
    procedure Resample(var S: TSilkResampler; AOut: PSmallInt; AIn: PSmallInt; AInLen: Integer);
    procedure ResampleIIRFIR(var S: TSilkResampler; var AOut: PSmallInt; AIn: PSmallInt; AInLen: Integer);
  public
    { AChannels: the channels handed out, 1 or 2 }
    constructor Create(AChannels: Integer);
    { The decoder as it is before its first frame }
    procedure Reset;
    { Decodes the next frame of a packet from the range decoder into AOut:
      ASamples samples per channel at 48 kHz, interleaved (room for
      SILK_MAX_OUT times the channels). AStreamChannels: what the packet
      holds; ARateHz: 8000, 12000 or 16000; APacketMs: 10, 20, 40 or 60;
      AFirst: the first frame of its packet. False: values the format does
      not allow. }
    function Decode(var ARd: TOpusRange; AStreamChannels, ARateHz, APacketMs: Integer; AFirst: Boolean;
      AOut: PSmallInt; out ASamples: Integer): Boolean;
    procedure CheckGuards;
    property Channels: Integer read FApiChannels;
  end;

implementation

{$I ALDecSilkTables.inc}

const
  TYPE_VOICED = 2;
  CODE_INDEPENDENTLY = 0;
  CODE_INDEPENDENTLY_NO_LTP_SCALING = 1;
  CODE_CONDITIONALLY = 2;
  LTP_ORDER = 5;
  MAX_LPC_ORDER = 16;
  SHELL_FRAME = 16;
  MAX_PULSES = 16;
  N_RATE_LEVELS = 10;
  NLSF_MAX_AMP = 4;
  QUANT_OFFSETS_Q10: array[0..1, 0..1] of Integer = ((100, 240), (32, 100));
  QUANT_LEVEL_ADJUST_Q10 = 80;
  NLSF_LEVEL_ADJ_Q10 = 102;
  GAIN_OFFSET = 2090;
  GAIN_INV_SCALE_Q16 = 1907825;
  N_LEVELS_QGAIN = 64;
  MAX_DELTA_GAIN_QUANT = 36;
  MIN_DELTA_GAIN_QUANT = -4;
  STEREO_INTERP_MS = 8;
  RESAMPLER_FIR_ORDER = 8;
  FRAC_FIR_12: array[0..11, 0..3] of SmallInt = (
    (189, -600, 617, 30567), (117, -159, -1070, 29704), (52, 221, -2392, 28276),
    (-4, 529, -3350, 26341), (-48, 758, -3956, 23973), (-80, 905, -4235, 21254),
    (-99, 972, -4222, 18278), (-107, 967, -3957, 15143), (-103, 896, -3487, 11950),
    (-91, 773, -2865, 8798), (-71, 611, -2143, 5784), (-46, 425, -1375, 2996));

type
  TNlsfBook = record
    Order: Integer;
    QuantStepQ16: Integer;
    CB1: PByte;
    Wght: PSmallInt;
    CB1Icdf, Pred, EcSel, EcIcdf: PByte;
    DeltaMin: PSmallInt;
  end;

function BookOf(const C: TSilkChannel): TNlsfBook;
begin
  if C.LpcOrder = 16 then
  begin
    Result.Order := 16;
    Result.QuantStepQ16 := 9830;
    Result.CB1 := @SK_NLSF_CB1_WB_Q8[0];
    Result.Wght := @SK_NLSF_CB1_WB_WGHT_Q9[0];
    Result.CB1Icdf := @SK_NLSF_CB1_ICDF_WB[0];
    Result.Pred := @SK_NLSF_PRED_WB_Q8[0];
    Result.EcSel := @SK_NLSF_CB2_SELECT_WB[0];
    Result.EcIcdf := @SK_NLSF_CB2_ICDF_WB[0];
    Result.DeltaMin := @SK_NLSF_DELTA_MIN_WB_Q15[0];
  end
  else
  begin
    Result.Order := 10;
    Result.QuantStepQ16 := 11796;
    Result.CB1 := @SK_NLSF_CB1_NB_MB_Q8[0];
    Result.Wght := @SK_NLSF_CB1_WGHT_Q9[0];
    Result.CB1Icdf := @SK_NLSF_CB1_ICDF_NB_MB[0];
    Result.Pred := @SK_NLSF_PRED_NB_MB_Q8[0];
    Result.EcSel := @SK_NLSF_CB2_SELECT_NB_MB[0];
    Result.EcIcdf := @SK_NLSF_CB2_ICDF_NB_MB[0];
    Result.DeltaMin := @SK_NLSF_DELTA_MIN_NB_MB_Q15[0];
  end;
end;

{ ---------------------------------------------------------------- the arithmetic }

{$push}{$R-}{$Q-}

function Sar32(A, S: Integer): Integer; inline;
begin
  Result := SarLongint(A, S);
end;

function SMULWB(A, B: Integer): Integer; inline;
begin
  Result := Integer(SarInt64(Int64(A) * SmallInt(B), 16));
end;

function SMLAWB(A, B, C: Integer): Integer; inline;
begin
  Result := Integer(A + SarInt64(Int64(B) * SmallInt(C), 16));
end;

function SMULWW(A, B: Integer): Integer; inline;
begin
  Result := Integer(SarInt64(Int64(A) * B, 16));
end;

function SMLAWW(A, B, C: Integer): Integer; inline;
begin
  Result := Integer(A + SarInt64(Int64(B) * C, 16));
end;

function SMULBB(A, B: Integer): Integer; inline;
begin
  Result := Integer(SmallInt(A)) * Integer(SmallInt(B));
end;

function SMMUL(A, B: Integer): Integer; inline;
begin
  Result := Integer(SarInt64(Int64(A) * B, 32));
end;

function RShiftRound(A, S: Integer): Integer; inline;
begin
  if S = 1 then
    Result := SarLongint(A, 1) + (A and 1)
  else
    Result := SarLongint(SarLongint(A, S - 1) + 1, 1);
end;

function RShiftRound64(A: Int64; S: Integer): Int64; inline;
begin
  if S = 1 then
    Result := SarInt64(A, 1) + (A and 1)
  else
    Result := SarInt64(SarInt64(A, S - 1) + 1, 1);
end;

function Sat16(A: Integer): Integer; inline;
begin
  if A > 32767 then
    Result := 32767
  else if A < -32768 then
    Result := -32768
  else
    Result := A;
end;

function Clz32(A: Integer): Integer; inline;
begin
  if A = 0 then
    Result := 32
  else
    Result := 31 - BsrDWord(Cardinal(A));
end;

function Limit32(A, ALow, AHigh: Integer): Integer; inline;
begin
  if ALow > AHigh then
  begin
    if A > ALow then Result := ALow
    else if A < AHigh then Result := AHigh
    else Result := A;
  end
  else if A > AHigh then Result := AHigh
  else if A < ALow then Result := ALow
  else Result := A;
end;

function LShiftSat32(A, S: Integer): Integer; inline;
begin
  Result := Limit32(A, SarLongint(Low(Integer), S), SarLongint(High(Integer), S)) shl S;
end;

function AddSat32(A, B: Integer): Integer; inline;
var
  R: Int64;
begin
  R := Int64(A) + B;
  if R > High(Integer) then
    Result := High(Integer)
  else if R < Low(Integer) then
    Result := Low(Integer)
  else
    Result := Integer(R);
end;

function SubSat32(A, B: Integer): Integer; inline;
var
  R: Int64;
begin
  R := Int64(A) - B;
  if R > High(Integer) then
    Result := High(Integer)
  else if R < Low(Integer) then
    Result := Low(Integer)
  else
    Result := Integer(R);
end;

function Div32VarQ(A32, B32, AQres: Integer): Integer;
var
  AHeadrm, BHeadrm, LShift: Integer;
  B32Inv, A32Nrm, B32Nrm: Integer;
begin
  AHeadrm := Clz32(Abs(A32)) - 1;
  A32Nrm := A32 shl AHeadrm;
  BHeadrm := Clz32(Abs(B32)) - 1;
  B32Nrm := B32 shl BHeadrm;
  B32Inv := (High(Integer) shr 2) div SarLongint(B32Nrm, 16);
  Result := SMULWB(A32Nrm, B32Inv);
  A32Nrm := A32Nrm - (SMMUL(B32Nrm, Result) shl 3);
  Result := SMLAWB(Result, A32Nrm, B32Inv);
  LShift := 29 + AHeadrm - BHeadrm - AQres;
  if LShift < 0 then
    Result := LShiftSat32(Result, -LShift)
  else if LShift < 32 then
    Result := SarLongint(Result, LShift)
  else
    Result := 0;
end;

function Inverse32VarQ(B32, AQres: Integer): Integer;
var
  BHeadrm, LShift: Integer;
  B32Inv, B32Nrm, ErrQ32: Integer;
begin
  BHeadrm := Clz32(Abs(B32)) - 1;
  B32Nrm := B32 shl BHeadrm;
  B32Inv := (High(Integer) shr 2) div SarLongint(B32Nrm, 16);
  Result := B32Inv shl 16;
  ErrQ32 := ((1 shl 29) - SMULWB(B32Nrm, B32Inv)) shl 3;
  Result := SMLAWW(Result, ErrQ32, B32Inv);
  LShift := 61 - BHeadrm - AQres;
  if LShift <= 0 then
    Result := LShiftSat32(Result, -LShift)
  else if LShift < 32 then
    Result := SarLongint(Result, LShift)
  else
    Result := 0;
end;

function Log2Lin(AInLogQ7: Integer): Integer;
var
  FracQ7: Integer;
begin
  if AInLogQ7 < 0 then
    Exit(0);
  if AInLogQ7 >= 3967 then
    Exit(High(Integer));
  Result := 1 shl SarLongint(AInLogQ7, 7);
  FracQ7 := AInLogQ7 and $7F;
  if AInLogQ7 < 2048 then
    Result := Result + SarLongint(Result * SMLAWB(FracQ7, SMULBB(FracQ7, 128 - FracQ7), -174), 7)
  else
    Result := Result + SarLongint(Result, 7) * SMLAWB(FracQ7, SMULBB(FracQ7, 128 - FracQ7), -174);
end;

procedure BwExpander32(AAr: PInteger; D, AChirpQ16: Integer);
var
  I, ChirpMinusOne: Integer;
begin
  ChirpMinusOne := AChirpQ16 - 65536;
  for I := 0 to D - 2 do
  begin
    AAr[I] := SMULWW(AChirpQ16, AAr[I]);
    AChirpQ16 := AChirpQ16 + RShiftRound(AChirpQ16 * ChirpMinusOne, 16);
  end;
  AAr[D - 1] := SMULWW(AChirpQ16, AAr[D - 1]);
end;

{ 0 when the filter of these coefficients is not stable }
function LpcInversePredGain(A: PSmallInt; AOrder: Integer): Integer;
const
  QA = 24;
  A_LIMIT = 16773022;
  ONE_Q30 = 1 shl 30;
  MIN_INV_GAIN_Q30 = 107374;
var
  Atmp: array[0..MAX_LPC_ORDER - 1] of Integer;
  K, N, Mult2Q, DC: Integer;
  InvGainQ30, RcQ31, RcMult1Q30, RcMult2, Tmp1, Tmp2: Integer;
  T64: Int64;
begin
  DC := 0;
  FillChar(Atmp, SizeOf(Atmp), 0);
  for K := 0 to AOrder - 1 do
  begin
    DC := DC + A[K];
    Atmp[K] := Integer(A[K]) shl (QA - 12);
  end;
  if DC >= 4096 then
    Exit(0);
  InvGainQ30 := ONE_Q30;
  for K := AOrder - 1 downto 1 do
  begin
    if (Atmp[K] > A_LIMIT) or (Atmp[K] < -A_LIMIT) then
      Exit(0);
    RcQ31 := -(Atmp[K] shl (31 - QA));
    RcMult1Q30 := ONE_Q30 - SMMUL(RcQ31, RcQ31);
    InvGainQ30 := SMMUL(InvGainQ30, RcMult1Q30) shl 2;
    if InvGainQ30 < MIN_INV_GAIN_Q30 then
      Exit(0);
    Mult2Q := 32 - Clz32(Abs(RcMult1Q30));
    RcMult2 := Inverse32VarQ(RcMult1Q30, Mult2Q + 30);
    for N := 0 to ((K + 1) shr 1) - 1 do
    begin
      Tmp1 := Atmp[N];
      Tmp2 := Atmp[K - N - 1];
      T64 := RShiftRound64(Int64(SubSat32(Tmp1, Integer(RShiftRound64(Int64(Tmp2) * RcQ31, 31)))) * RcMult2,
        Mult2Q);
      if (T64 > High(Integer)) or (T64 < Low(Integer)) then
        Exit(0);
      Atmp[N] := Integer(T64);
      T64 := RShiftRound64(Int64(SubSat32(Tmp2, Integer(RShiftRound64(Int64(Tmp1) * RcQ31, 31)))) * RcMult2,
        Mult2Q);
      if (T64 > High(Integer)) or (T64 < Low(Integer)) then
        Exit(0);
      Atmp[K - N - 1] := Integer(T64);
    end;
  end;
  if (Atmp[0] > A_LIMIT) or (Atmp[0] < -A_LIMIT) then
    Exit(0);
  RcQ31 := -(Atmp[0] shl (31 - QA));
  RcMult1Q30 := ONE_Q30 - SMMUL(RcQ31, RcQ31);
  InvGainQ30 := SMMUL(InvGainQ30, RcMult1Q30) shl 2;
  if InvGainQ30 < MIN_INV_GAIN_Q30 then
    Exit(0);
  Result := InvGainQ30;
end;

procedure LpcFit(AOut: PSmallInt; AIn: PInteger; AQOut, AQIn, D: Integer);
var
  I, K, Idx: Integer;
  MaxAbs, AbsVal, ChirpQ16: Integer;
begin
  Idx := 0;
  I := 0;
  while I < 10 do
  begin
    MaxAbs := 0;
    for K := 0 to D - 1 do
    begin
      AbsVal := Abs(AIn[K]);
      if AbsVal > MaxAbs then
      begin
        MaxAbs := AbsVal;
        Idx := K;
      end;
    end;
    MaxAbs := RShiftRound(MaxAbs, AQIn - AQOut);
    if MaxAbs > 32767 then
    begin
      MaxAbs := Min(MaxAbs, 163838);
      ChirpQ16 := 65470 - ((MaxAbs - 32767) shl 14) div SarLongint(MaxAbs * (Idx + 1), 2);
      BwExpander32(AIn, D, ChirpQ16);
    end
    else
      Break;
    Inc(I);
  end;
  if I = 10 then
    for K := 0 to D - 1 do
    begin
      AOut[K] := SmallInt(Sat16(RShiftRound(AIn[K], AQIn - AQOut)));
      AIn[K] := Integer(AOut[K]) shl (AQIn - AQOut);
    end
  else
    for K := 0 to D - 1 do
      AOut[K] := SmallInt(RShiftRound(AIn[K], AQIn - AQOut));
end;

procedure NLSF2AFindPoly(AOut: PInteger; ACLSF: PInteger; DD: Integer);
var
  K, N, FTmp: Integer;
begin
  AOut[0] := 1 shl 16;
  AOut[1] := -ACLSF[0];
  for K := 1 to DD - 1 do
  begin
    FTmp := ACLSF[2 * K];
    AOut[K + 1] := (AOut[K - 1] shl 1) - Integer(RShiftRound64(Int64(FTmp) * AOut[K], 16));
    for N := K downto 2 do
      AOut[N] := AOut[N] + AOut[N - 2] - Integer(RShiftRound64(Int64(FTmp) * AOut[N - 1], 16));
    AOut[1] := AOut[1] - FTmp;
  end;
end;

{ The filter coefficients of a set of line frequencies; D is 10 or 16 and
  every frequency lies in 0 .. 32767 }
procedure NLSF2A(AOut: PSmallInt; ANLSF: PSmallInt; D: Integer);
const
  ORDERING16: array[0..15] of Byte = (0, 15, 8, 7, 4, 11, 12, 3, 2, 13, 10, 5, 6, 9, 14, 1);
  ORDERING10: array[0..9] of Byte = (0, 9, 6, 3, 4, 5, 8, 1, 2, 7);
var
  K, I, DD, FInt, FFrac, CosVal, Delta, PTmp, QTmp, At: Integer;
  CosLSF: array[0..MAX_LPC_ORDER - 1] of Integer;
  P, Q: array[0..MAX_LPC_ORDER div 2] of Integer;
  A32: array[0..MAX_LPC_ORDER - 1] of Integer;
begin
  for K := 0 to D - 1 do
  begin
    FInt := SarLongint(ANLSF[K], 8) and 127;
    FFrac := ANLSF[K] - (FInt shl 8);
    CosVal := SK_LSFCOSTAB_FIX_Q12[FInt];
    Delta := SK_LSFCOSTAB_FIX_Q12[FInt + 1] - CosVal;
    if D = 16 then
      At := ORDERING16[K]
    else
      At := ORDERING10[K];
    CosLSF[At] := RShiftRound((CosVal shl 8) + Delta * FFrac, 4);
  end;
  DD := D shr 1;
  NLSF2AFindPoly(@P[0], @CosLSF[0], DD);
  NLSF2AFindPoly(@Q[0], @CosLSF[1], DD);
  for K := 0 to DD - 1 do
  begin
    PTmp := P[K + 1] + P[K];
    QTmp := Q[K + 1] - Q[K];
    A32[K] := -QTmp - PTmp;
    A32[D - K - 1] := QTmp - PTmp;
  end;
  LpcFit(AOut, @A32[0], 12, 17, D);
  I := 0;
  while (LpcInversePredGain(AOut, D) = 0) and (I < 16) do
  begin
    BwExpander32(@A32[0], D, 65536 - (2 shl I));
    for K := 0 to D - 1 do
      AOut[K] := SmallInt(RShiftRound(A32[K], 5));
    Inc(I);
  end;
end;

procedure NLSFStabilize(ANLSF: PSmallInt; ADeltaMin: PSmallInt; L: Integer);
var
  I, At, K, Loops, Value, J: Integer;
  Diff, MinDiff, MinCenter, MaxCenter, Center: Integer;
begin
  for Loops := 0 to 19 do
  begin
    MinDiff := ANLSF[0] - ADeltaMin[0];
    At := 0;
    for I := 1 to L - 1 do
    begin
      Diff := ANLSF[I] - (ANLSF[I - 1] + ADeltaMin[I]);
      if Diff < MinDiff then
      begin
        MinDiff := Diff;
        At := I;
      end;
    end;
    Diff := (1 shl 15) - (ANLSF[L - 1] + ADeltaMin[L]);
    if Diff < MinDiff then
    begin
      MinDiff := Diff;
      At := L;
    end;
    if MinDiff >= 0 then
      Exit;
    if At = 0 then
      ANLSF[0] := ADeltaMin[0]
    else if At = L then
      ANLSF[L - 1] := SmallInt((1 shl 15) - ADeltaMin[L])
    else
    begin
      MinCenter := 0;
      for K := 0 to At - 1 do
        MinCenter := MinCenter + ADeltaMin[K];
      MinCenter := MinCenter + SarLongint(ADeltaMin[At], 1);
      MaxCenter := 1 shl 15;
      for K := L downto At + 1 do
        MaxCenter := MaxCenter - ADeltaMin[K];
      MaxCenter := MaxCenter - SarLongint(ADeltaMin[At], 1);
      Center := SmallInt(Limit32(RShiftRound(Integer(ANLSF[At - 1]) + ANLSF[At], 1), MinCenter, MaxCenter));
      ANLSF[At - 1] := SmallInt(Center - SarLongint(ADeltaMin[At], 1));
      ANLSF[At] := SmallInt(ANLSF[At - 1] + ADeltaMin[At]);
    end;
  end;
  { no rest after twenty rounds: sorted and pushed apart }
  for I := 1 to L - 1 do
  begin
    Value := ANLSF[I];
    J := I - 1;
    while (J >= 0) and (Value < ANLSF[J]) do
    begin
      ANLSF[J + 1] := ANLSF[J];
      Dec(J);
    end;
    ANLSF[J + 1] := SmallInt(Value);
  end;
  ANLSF[0] := SmallInt(Max(ANLSF[0], ADeltaMin[0]));
  for I := 1 to L - 1 do
    ANLSF[I] := SmallInt(Max(ANLSF[I], Sat16(Integer(ANLSF[I - 1]) + ADeltaMin[I])));
  ANLSF[L - 1] := SmallInt(Min(ANLSF[L - 1], (1 shl 15) - ADeltaMin[L]));
  for I := L - 2 downto 0 do
    ANLSF[I] := SmallInt(Min(ANLSF[I], ANLSF[I + 1] - ADeltaMin[I + 1]));
end;

{ The sound without what the filter B predicts: ALen values, the first D of
  the result zero }
procedure LpcAnalysisFilter(AOut, AIn, B: PSmallInt; ALen, D: Integer);
var
  Ix, J, Out32Q12: Integer;
  P: PSmallInt;
begin
  for Ix := D to ALen - 1 do
  begin
    P := AIn + Ix - 1;
    Out32Q12 := 0;
    for J := 0 to D - 1 do
      Out32Q12 := Out32Q12 + Integer((P - J)^) * B[J];
    Out32Q12 := (Integer(P[1]) shl 12) - Out32Q12;
    AOut[Ix] := SmallInt(Sat16(RShiftRound(Out32Q12, 12)));
  end;
  for J := 0 to D - 1 do
    AOut[J] := 0;
end;

procedure Up2HQ(S: PInteger; AOut: PSmallInt; AIn: PSmallInt; ALen: Integer);
var
  K, In32, Out1, Out2, Y, X: Integer;
begin
  for K := 0 to ALen - 1 do
  begin
    In32 := Integer(AIn[K]) shl 10;
    Y := In32 - S[0];
    X := SMULWB(Y, SK_RESAMPLER_UP2_HQ_0[0]);
    Out1 := S[0] + X;
    S[0] := In32 + X;
    Y := Out1 - S[1];
    X := SMULWB(Y, SK_RESAMPLER_UP2_HQ_0[1]);
    Out2 := S[1] + X;
    S[1] := Out1 + X;
    Y := Out2 - S[2];
    X := SMLAWB(Y, Y, SK_RESAMPLER_UP2_HQ_0[2]);
    Out1 := S[2] + X;
    S[2] := Out2 + X;
    AOut[2 * K] := SmallInt(Sat16(RShiftRound(Out1, 10)));
    Y := In32 - S[3];
    X := SMULWB(Y, SK_RESAMPLER_UP2_HQ_1[0]);
    Out1 := S[3] + X;
    S[3] := In32 + X;
    Y := Out1 - S[4];
    X := SMULWB(Y, SK_RESAMPLER_UP2_HQ_1[1]);
    Out2 := S[4] + X;
    S[4] := Out1 + X;
    Y := Out2 - S[5];
    X := SMLAWB(Y, Y, SK_RESAMPLER_UP2_HQ_1[2]);
    Out1 := S[5] + X;
    S[5] := Out2 + X;
    AOut[2 * K + 1] := SmallInt(Sat16(RShiftRound(Out1, 10)));
  end;
end;

procedure ResamplerInit(out S: TSilkResampler; AFsInHz: Integer);
const
  DELAY_TO_48: array[0..2] of Integer = (0, 4, 7);
begin
  S := Default(TSilkResampler);
  S.FsIn := AFsInHz div 1000;
  S.FsOut := 48;
  S.InputDelay := DELAY_TO_48[(S.FsIn - 8) div 4];
  S.BatchSize := S.FsIn * 10;
  S.InvRatioQ16 := ((AFsInHz shl 15) div 48000) shl 2;
  while SMULWW(S.InvRatioQ16, 48000) < (AFsInHz shl 1) do
    Inc(S.InvRatioQ16);
end;

procedure TSilkDecoder.ResampleIIRFIR(var S: TSilkResampler; var AOut: PSmallInt; AIn: PSmallInt;
  AInLen: Integer);
var
  NIn, MaxIndex, Index, Res, T: Integer;
  P: PSmallInt;
begin
  if (AInLen <= 0) or (S.BatchSize <= 0) or (S.BatchSize > 160) then
    Exit;
  Move(S.FIR[0], FRsBuf[0], RESAMPLER_FIR_ORDER * SizeOf(SmallInt));
  repeat
    NIn := Min(AInLen, S.BatchSize);
    Up2HQ(@S.IIR[0], @FRsBuf[RESAMPLER_FIR_ORDER], AIn, NIn);
    MaxIndex := NIn shl 17;
    Index := 0;
    while Index < MaxIndex do
    begin
      T := SMULWB(Index and $FFFF, 12);
      P := @FRsBuf[Index shr 16];
      Res := Integer(P[0]) * FRAC_FIR_12[T][0];
      Res := Res + Integer(P[1]) * FRAC_FIR_12[T][1];
      Res := Res + Integer(P[2]) * FRAC_FIR_12[T][2];
      Res := Res + Integer(P[3]) * FRAC_FIR_12[T][3];
      Res := Res + Integer(P[4]) * FRAC_FIR_12[11 - T][3];
      Res := Res + Integer(P[5]) * FRAC_FIR_12[11 - T][2];
      Res := Res + Integer(P[6]) * FRAC_FIR_12[11 - T][1];
      Res := Res + Integer(P[7]) * FRAC_FIR_12[11 - T][0];
      AOut^ := SmallInt(Sat16(RShiftRound(Res, 15)));
      Inc(AOut);
      Index := Index + S.InvRatioQ16;
    end;
    Inc(AIn, NIn);
    Dec(AInLen, NIn);
    if AInLen > 0 then
      Move(FRsBuf[NIn shl 1], FRsBuf[0], RESAMPLER_FIR_ORDER * SizeOf(SmallInt));
  until AInLen <= 0;
  Move(FRsBuf[NIn shl 1], S.FIR[0], RESAMPLER_FIR_ORDER * SizeOf(SmallInt));
end;

{ AInLen samples at the codec's rate to 48 kHz; AInLen is at least 1 ms }
procedure TSilkDecoder.Resample(var S: TSilkResampler; AOut: PSmallInt; AIn: PSmallInt; AInLen: Integer);
var
  N: Integer;
  O: PSmallInt;
begin
  N := S.FsIn - S.InputDelay;
  Move(AIn^, S.DelayBuf[S.InputDelay], N * SizeOf(SmallInt));
  O := AOut;
  ResampleIIRFIR(S, O, @S.DelayBuf[0], S.FsIn);
  O := AOut + S.FsOut;
  ResampleIIRFIR(S, O, AIn + N, AInLen - S.FsIn);
  if S.InputDelay > 0 then
    Move((AIn + AInLen - S.InputDelay)^, S.DelayBuf[0], S.InputDelay * SizeOf(SmallInt));
end;

{ Mid and side in FTmp, with two samples of the frame before in front, to
  left and right }
procedure TSilkDecoder.MSToLR(const APred: array of Integer; AFsKHz, AFrameLength: Integer);
var
  N, DenomQ16, Delta0, Delta1, Sum, Diff, Pred0, Pred1: Integer;
  X1, X2: PSmallInt;
begin
  X1 := @FTmp[0][0];
  X2 := @FTmp[1][0];
  X1[0] := FMid[0];
  X1[1] := FMid[1];
  X2[0] := FSide[0];
  X2[1] := FSide[1];
  FMid[0] := X1[AFrameLength];
  FMid[1] := X1[AFrameLength + 1];
  FSide[0] := X2[AFrameLength];
  FSide[1] := X2[AFrameLength + 1];
  Pred0 := FPredPrevQ13[0];
  Pred1 := FPredPrevQ13[1];
  DenomQ16 := (1 shl 16) div (STEREO_INTERP_MS * AFsKHz);
  Delta0 := RShiftRound(SMULBB(APred[0] - FPredPrevQ13[0], DenomQ16), 16);
  Delta1 := RShiftRound(SMULBB(APred[1] - FPredPrevQ13[1], DenomQ16), 16);
  for N := 0 to AFrameLength - 1 do
  begin
    if N < STEREO_INTERP_MS * AFsKHz then
    begin
      Pred0 := Pred0 + Delta0;
      Pred1 := Pred1 + Delta1;
    end
    else
    begin
      Pred0 := APred[0];
      Pred1 := APred[1];
    end;
    Sum := (Integer(X1[N]) + X1[N + 2] + (Integer(X1[N + 1]) shl 1)) shl 9;
    Sum := SMLAWB(Integer(X2[N + 1]) shl 8, Sum, Pred0);
    Sum := SMLAWB(Sum, Integer(X1[N + 1]) shl 11, Pred1);
    X2[N + 1] := SmallInt(Sat16(RShiftRound(Sum, 8)));
  end;
  FPredPrevQ13[0] := APred[0];
  FPredPrevQ13[1] := APred[1];
  for N := 0 to AFrameLength - 1 do
  begin
    Sum := Integer(X1[N + 1]) + X2[N + 1];
    Diff := Integer(X1[N + 1]) - X2[N + 1];
    X1[N + 1] := SmallInt(Sat16(Sum));
    X2[N + 1] := SmallInt(Sat16(Diff));
  end;
end;

{ Excitation, pitch filter, vocal tract filter and gain: one frame of
  C.FrameLength samples into AOut. The pitch lags lie inside the kept sound
  (DecodeParameters limits them), which is looked at first. }
procedure TSilkDecoder.DecodeCore(var C: TSilkChannel; var Ctl: TSilkControl; AOut: PSmallInt);
var
  I, K, J, Lag, StartIdx, BufIdx, SignalType: Integer;
  A: PSmallInt;
  B: PSmallInt;
  LTPPred, LPCPred, GainQ10, InvGainQ31, GainAdjQ16, RandSeed, OffsetQ10, At: Integer;
  Exc, Res: PInteger;
  Interp: Boolean;
  Out_: PSmallInt;
begin
  if (C.FrameLength > SILK_MAX_FRAME) or (C.SubfrLength > 80) or (C.LtpMemLength > SILK_MAX_FRAME) or
    (C.NbSubfr * C.SubfrLength <> C.FrameLength) or ((C.LpcOrder <> 10) and (C.LpcOrder <> 16)) then
    raise ESilkError.Create('Opus (speech): a frame the decoder is not set up for');
  for K := 0 to C.NbSubfr - 1 do
    if (C.Ind.SignalType = TYPE_VOICED) and
      ((Ctl.PitchL[K] < 2 * C.FsKHz) or (C.LtpMemLength - Ctl.PitchL[K] - C.LpcOrder - LTP_ORDER div 2 < 0)) then
      raise ESilkError.Create('Opus (speech): a pitch outside the kept sound');

  OffsetQ10 := QUANT_OFFSETS_Q10[C.Ind.SignalType shr 1][C.Ind.QuantOffsetType];
  Interp := C.Ind.NLSFInterpCoefQ2 < 4;
  RandSeed := C.Ind.Seed;
  for I := 0 to C.FrameLength - 1 do
  begin
    RandSeed := Integer(907633515 + Cardinal(RandSeed) * Cardinal(196314165));
    C.ExcQ14[I] := Integer(FPulses[I]) shl 14;
    if C.ExcQ14[I] > 0 then
      C.ExcQ14[I] := C.ExcQ14[I] - (QUANT_LEVEL_ADJUST_Q10 shl 4)
    else if C.ExcQ14[I] < 0 then
      C.ExcQ14[I] := C.ExcQ14[I] + (QUANT_LEVEL_ADJUST_Q10 shl 4);
    C.ExcQ14[I] := C.ExcQ14[I] + (OffsetQ10 shl 4);
    if RandSeed < 0 then
      C.ExcQ14[I] := -C.ExcQ14[I];
    RandSeed := RandSeed + FPulses[I];
  end;

  Move(C.SLPCQ14[0], FWorkLPC[0], MAX_LPC_ORDER * SizeOf(Integer));
  Exc := @C.ExcQ14[0];
  Out_ := AOut;
  BufIdx := C.LtpMemLength;
  Lag := 0;
  for K := 0 to C.NbSubfr - 1 do
  begin
    Res := @FResQ14[0];
    A := @Ctl.PredCoefQ12[K shr 1][0];
    B := @Ctl.LTPCoefQ14[K * LTP_ORDER];
    SignalType := C.Ind.SignalType;
    GainQ10 := SarLongint(Ctl.GainsQ16[K], 6);
    InvGainQ31 := Inverse32VarQ(Ctl.GainsQ16[K], 47);
    if Ctl.GainsQ16[K] <> C.PrevGainQ16 then
    begin
      GainAdjQ16 := Div32VarQ(C.PrevGainQ16, Ctl.GainsQ16[K], 16);
      for I := 0 to MAX_LPC_ORDER - 1 do
        FWorkLPC[I] := SMULWW(GainAdjQ16, FWorkLPC[I]);
    end
    else
      GainAdjQ16 := 1 shl 16;
    C.PrevGainQ16 := Ctl.GainsQ16[K];

    if SignalType = TYPE_VOICED then
    begin
      Lag := Ctl.PitchL[K];
      if (K = 0) or ((K = 2) and Interp) then
      begin
        { the kept sound, turned back into what excited the filter }
        StartIdx := C.LtpMemLength - Lag - C.LpcOrder - LTP_ORDER div 2;
        if K = 2 then
          Move(AOut^, C.OutBuf[C.LtpMemLength], 2 * C.SubfrLength * SizeOf(SmallInt));
        LpcAnalysisFilter(@FSLTP[StartIdx], @C.OutBuf[StartIdx + K * C.SubfrLength], A,
          C.LtpMemLength - StartIdx, C.LpcOrder);
        if K = 0 then
          InvGainQ31 := SMULWB(InvGainQ31, Ctl.LTPScaleQ14) shl 2;
        for I := 0 to Lag + LTP_ORDER div 2 - 1 do
          FSLTPQ15[BufIdx - I - 1] := SMULWB(InvGainQ31, FSLTP[C.LtpMemLength - I - 1]);
      end
      else if GainAdjQ16 <> 1 shl 16 then
        for I := 0 to Lag + LTP_ORDER div 2 - 1 do
          FSLTPQ15[BufIdx - I - 1] := SMULWW(GainAdjQ16, FSLTPQ15[BufIdx - I - 1]);
    end;

    if SignalType = TYPE_VOICED then
    begin
      At := BufIdx - Lag + LTP_ORDER div 2;
      for I := 0 to C.SubfrLength - 1 do
      begin
        LTPPred := 2;
        LTPPred := SMLAWB(LTPPred, FSLTPQ15[At], B[0]);
        LTPPred := SMLAWB(LTPPred, FSLTPQ15[At - 1], B[1]);
        LTPPred := SMLAWB(LTPPred, FSLTPQ15[At - 2], B[2]);
        LTPPred := SMLAWB(LTPPred, FSLTPQ15[At - 3], B[3]);
        LTPPred := SMLAWB(LTPPred, FSLTPQ15[At - 4], B[4]);
        Inc(At);
        Res[I] := Exc[I] + (LTPPred shl 1);
        FSLTPQ15[BufIdx] := Res[I] shl 1;
        Inc(BufIdx);
      end;
    end
    else
      Res := Exc;

    for I := 0 to C.SubfrLength - 1 do
    begin
      LPCPred := SarLongint(C.LpcOrder, 1);
      for J := 0 to C.LpcOrder - 1 do
        LPCPred := SMLAWB(LPCPred, FWorkLPC[MAX_LPC_ORDER + I - 1 - J], A[J]);
      FWorkLPC[MAX_LPC_ORDER + I] := AddSat32(Res[I], LShiftSat32(LPCPred, 4));
      Out_[I] := SmallInt(Sat16(RShiftRound(SMULWW(FWorkLPC[MAX_LPC_ORDER + I], GainQ10), 8)));
    end;
    Move(FWorkLPC[C.SubfrLength], FWorkLPC[0], MAX_LPC_ORDER * SizeOf(Integer));
    Inc(Exc, C.SubfrLength);
    Inc(Out_, C.SubfrLength);
  end;
  Move(FWorkLPC[0], C.SLPCQ14[0], MAX_LPC_ORDER * SizeOf(Integer));
end;

{$pop}

{ ---------------------------------------------------------------- TSilkDecoder }

constructor TSilkDecoder.Create(AChannels: Integer);
begin
  inherited Create;
  if AChannels < 1 then AChannels := 1;
  if AChannels > 2 then AChannels := 2;
  FApiChannels := AChannels;
  FPrevApi := 0;
  FPrevInternal := 0;
  Reset;
end;

procedure TSilkDecoder.SetGuards;
begin
  FGuard0 := AU_GUARD;
  FGuard1 := AU_GUARD;
  FGuard2 := AU_GUARD;
  FGuard3 := AU_GUARD;
  FGuard4 := AU_GUARD;
  FGuard5 := AU_GUARD;
  FGuard6 := AU_GUARD;
  FGuard7 := AU_GUARD;
end;

procedure TSilkDecoder.CheckGuards;
var
  Which, I: Integer;
begin
  Which := -1;
  if FGuard0 <> AU_GUARD then Which := 0
  else if FGuard1 <> AU_GUARD then Which := 1
  else if FGuard2 <> AU_GUARD then Which := 2
  else if FGuard3 <> AU_GUARD then Which := 3
  else if FGuard4 <> AU_GUARD then Which := 4
  else if FGuard5 <> AU_GUARD then Which := 5
  else if FGuard6 <> AU_GUARD then Which := 6
  else if FGuard7 <> AU_GUARD then Which := 7
  else
    for I := 0 to 1 do
      if (FCh[I].Guard0 <> AU_GUARD) or (FCh[I].Guard1 <> AU_GUARD) or (FCh[I].Guard2 <> AU_GUARD) or
        (FCh[I].Guard3 <> AU_GUARD) then
        Which := 8 + I;
  if Which >= 0 then
  begin
    SetGuards;
    Reset;
    raise EAuGuard.CreateFmt('Opus decoder (speech): buffer %d was overrun', [Which]);
  end;
end;

procedure TSilkDecoder.ResetChannel(var C: TSilkChannel);
begin
  C := Default(TSilkChannel);
  C.Guard0 := AU_GUARD;
  C.Guard1 := AU_GUARD;
  C.Guard2 := AU_GUARD;
  C.Guard3 := AU_GUARD;
  C.FirstFrameAfterReset := True;
  C.PrevGainQ16 := 65536;
end;

procedure TSilkDecoder.Reset;
begin
  ResetChannel(FCh[0]);
  ResetChannel(FCh[1]);
  FPredPrevQ13[0] := 0;
  FPredPrevQ13[1] := 0;
  FMid[0] := 0;
  FMid[1] := 0;
  FSide[0] := 0;
  FSide[1] := 0;
  FPrevOnlyMiddle := False;
  SetGuards;
end;

procedure TSilkDecoder.SetFs(var C: TSilkChannel; AFsKHz: Integer);
var
  FrameLength: Integer;
begin
  C.SubfrLength := 5 * AFsKHz;
  FrameLength := C.NbSubfr * C.SubfrLength;
  if C.FsKHz <> AFsKHz then
  begin
    ResamplerInit(C.Resampler, AFsKHz * 1000);
    C.LtpMemLength := 20 * AFsKHz;
    if AFsKHz = 16 then
      C.LpcOrder := 16
    else
      C.LpcOrder := 10;
    C.FirstFrameAfterReset := True;
    C.LagPrev := 100;
    C.LastGainIndex := 10;
    C.PrevSignalType := 0;
    FillChar(C.OutBuf, SizeOf(C.OutBuf), 0);
    FillChar(C.SLPCQ14, SizeOf(C.SLPCQ14), 0);
  end;
  C.FsKHz := AFsKHz;
  C.FrameLength := FrameLength;
end;

procedure TSilkDecoder.DecodeIndices(var C: TSilkChannel; AFrameIndex: Integer; ALBRR: Boolean;
  ACond: Integer);
var
  I, K, Ix, Delta, Entry: Integer;
  Absolute: Boolean;
  EcIx: array[0..MAX_LPC_ORDER - 1] of Integer;
  Book: TNlsfBook;
  Contour, LowBits, GainIcdf: PByte;
begin
  Book := BookOf(C);
  FillChar(EcIx, SizeOf(EcIx), 0);
  if ALBRR or (C.VAD[AFrameIndex] <> 0) then
    Ix := FRd^.Icdf(@SK_TYPE_OFFSET_VAD_ICDF[0], 8) + 2
  else
    Ix := FRd^.Icdf(@SK_TYPE_OFFSET_NO_VAD_ICDF[0], 8);
  C.Ind.SignalType := Ix shr 1;
  C.Ind.QuantOffsetType := Ix and 1;

  if ACond = CODE_CONDITIONALLY then
    C.Ind.Gains[0] := FRd^.Icdf(@SK_DELTA_GAIN_ICDF[0], 8)
  else
  begin
    C.Ind.Gains[0] := FRd^.Icdf(@SK_GAIN_ICDF[C.Ind.SignalType * 8], 8) shl 3;
    Inc(C.Ind.Gains[0], FRd^.Icdf(@SK_UNIFORM8_ICDF[0], 8));
  end;
  for I := 1 to C.NbSubfr - 1 do
    C.Ind.Gains[I] := FRd^.Icdf(@SK_DELTA_GAIN_ICDF[0], 8);

  C.Ind.NLSF[0] := FRd^.Icdf(Book.CB1Icdf + (C.Ind.SignalType shr 1) * 32, 8);
  for I := 0 to Book.Order div 2 - 1 do
  begin
    Entry := Book.EcSel[C.Ind.NLSF[0] * Book.Order div 2 + I];
    EcIx[2 * I] := ((Entry shr 1) and 7) * (2 * NLSF_MAX_AMP + 1);
    EcIx[2 * I + 1] := ((Entry shr 5) and 7) * (2 * NLSF_MAX_AMP + 1);
  end;
  for I := 0 to Book.Order - 1 do
  begin
    Ix := FRd^.Icdf(Book.EcIcdf + EcIx[I], 8);
    if Ix = 0 then
      Dec(Ix, FRd^.Icdf(@SK_NLSF_EXT_ICDF[0], 8))
    else if Ix = 2 * NLSF_MAX_AMP then
      Inc(Ix, FRd^.Icdf(@SK_NLSF_EXT_ICDF[0], 8));
    C.Ind.NLSF[I + 1] := Ix - NLSF_MAX_AMP;
  end;
  if C.NbSubfr = 4 then
    C.Ind.NLSFInterpCoefQ2 := FRd^.Icdf(@SK_NLSF_INTERPOLATION_FACTOR_ICDF[0], 8)
  else
    C.Ind.NLSFInterpCoefQ2 := 4;

  if C.Ind.SignalType = TYPE_VOICED then
  begin
    if C.FsKHz = 8 then
    begin
      LowBits := @SK_UNIFORM4_ICDF[0];
      if C.NbSubfr = 4 then Contour := @SK_PITCH_CONTOUR_NB_ICDF[0]
      else Contour := @SK_PITCH_CONTOUR_10_MS_NB_ICDF[0];
    end
    else
    begin
      if C.FsKHz = 12 then LowBits := @SK_UNIFORM6_ICDF[0]
      else LowBits := @SK_UNIFORM8_ICDF[0];
      if C.NbSubfr = 4 then Contour := @SK_PITCH_CONTOUR_ICDF[0]
      else Contour := @SK_PITCH_CONTOUR_10_MS_ICDF[0];
    end;
    Absolute := True;
    if (ACond = CODE_CONDITIONALLY) and (C.EcPrevSignalType = TYPE_VOICED) then
    begin
      Delta := FRd^.Icdf(@SK_PITCH_DELTA_ICDF[0], 8);
      if Delta > 0 then
      begin
        C.Ind.LagIndex := SmallInt(C.EcPrevLagIndex + Delta - 9);
        Absolute := False;
      end;
    end;
    if Absolute then
    begin
      C.Ind.LagIndex := FRd^.Icdf(@SK_PITCH_LAG_ICDF[0], 8) * (C.FsKHz shr 1);
      Inc(C.Ind.LagIndex, FRd^.Icdf(LowBits, 8));
    end;
    C.EcPrevLagIndex := C.Ind.LagIndex;
    C.Ind.ContourIndex := FRd^.Icdf(Contour, 8);
    C.Ind.PERIndex := FRd^.Icdf(@SK_LTP_PER_INDEX_ICDF[0], 8);
    case C.Ind.PERIndex of
      0: GainIcdf := @SK_LTP_GAIN_ICDF_0[0];
      1: GainIcdf := @SK_LTP_GAIN_ICDF_1[0];
    else
      GainIcdf := @SK_LTP_GAIN_ICDF_2[0];
    end;
    for K := 0 to C.NbSubfr - 1 do
      C.Ind.LTP[K] := FRd^.Icdf(GainIcdf, 8);
    if ACond = CODE_INDEPENDENTLY then
      C.Ind.LTPScaleIndex := FRd^.Icdf(@SK_LTPSCALE_ICDF[0], 8)
    else
      C.Ind.LTPScaleIndex := 0;
  end;
  C.EcPrevSignalType := C.Ind.SignalType;
  C.Ind.Seed := FRd^.Icdf(@SK_UNIFORM4_ICDF[0], 8);
end;

{ Sixteen pulse counts that add up to ATotal, into FPulses from AAt on }
procedure TSilkDecoder.ShellDecode(AAt, ATotal: Integer);
var
  P3: array[0..1] of Integer;
  P2: array[0..3] of Integer;
  P1: array[0..7] of Integer;
  P0: array[0..15] of Integer;
  I: Integer;

  procedure Split(out AFirst, ASecond: Integer; P: Integer; const ATable: array of Byte);
  begin
    if P > 0 then
    begin
      AFirst := FRd^.Icdf(@ATable[SK_SHELL_CODE_TABLE_OFFSETS[P]], 8);
      ASecond := P - AFirst;
    end
    else
    begin
      AFirst := 0;
      ASecond := 0;
    end;
  end;

begin
  Split(P3[0], P3[1], ATotal, SK_SHELL_CODE_TABLE3);
  Split(P2[0], P2[1], P3[0], SK_SHELL_CODE_TABLE2);
  Split(P1[0], P1[1], P2[0], SK_SHELL_CODE_TABLE1);
  Split(P0[0], P0[1], P1[0], SK_SHELL_CODE_TABLE0);
  Split(P0[2], P0[3], P1[1], SK_SHELL_CODE_TABLE0);
  Split(P1[2], P1[3], P2[1], SK_SHELL_CODE_TABLE1);
  Split(P0[4], P0[5], P1[2], SK_SHELL_CODE_TABLE0);
  Split(P0[6], P0[7], P1[3], SK_SHELL_CODE_TABLE0);
  Split(P2[2], P2[3], P3[1], SK_SHELL_CODE_TABLE2);
  Split(P1[4], P1[5], P2[2], SK_SHELL_CODE_TABLE1);
  Split(P0[8], P0[9], P1[4], SK_SHELL_CODE_TABLE0);
  Split(P0[10], P0[11], P1[5], SK_SHELL_CODE_TABLE0);
  Split(P1[6], P1[7], P2[3], SK_SHELL_CODE_TABLE1);
  Split(P0[12], P0[13], P1[6], SK_SHELL_CODE_TABLE0);
  Split(P0[14], P0[15], P1[7], SK_SHELL_CODE_TABLE0);
  for I := 0 to 15 do
    FPulses[AAt + I] := P0[I];
end;

procedure TSilkDecoder.DecodePulses(ASignalType, AQuantOffsetType, AFrameLength: Integer);
var
  I, J, K, Iter, AbsQ, NLS, RateLevel, P: Integer;
  SumPulses, NLShifts: array[0..SILK_MAX_FRAME div SHELL_FRAME - 1] of Integer;
  Icdf: array[0..1] of Byte;
  SignBase: Integer;
begin
  FillChar(SumPulses, SizeOf(SumPulses), 0);
  FillChar(NLShifts, SizeOf(NLShifts), 0);
  RateLevel := FRd^.Icdf(@SK_RATE_LEVELS_ICDF[(ASignalType shr 1) * 9], 8);
  Iter := AFrameLength shr 4;
  if Iter * SHELL_FRAME < AFrameLength then
    Inc(Iter);
  for I := 0 to Iter - 1 do
  begin
    NLShifts[I] := 0;
    SumPulses[I] := FRd^.Icdf(@SK_PULSES_PER_BLOCK_ICDF[RateLevel * 18], 8);
    while SumPulses[I] = MAX_PULSES + 1 do
    begin
      Inc(NLShifts[I]);
      if NLShifts[I] = 10 then
        SumPulses[I] := FRd^.Icdf(@SK_PULSES_PER_BLOCK_ICDF[(N_RATE_LEVELS - 1) * 18 + 1], 8)
      else
        SumPulses[I] := FRd^.Icdf(@SK_PULSES_PER_BLOCK_ICDF[(N_RATE_LEVELS - 1) * 18], 8);
    end;
  end;
  for I := 0 to Iter - 1 do
    if SumPulses[I] > 0 then
      ShellDecode(I * SHELL_FRAME, SumPulses[I])
    else
      FillChar(FPulses[I * SHELL_FRAME], SHELL_FRAME * SizeOf(SmallInt), 0);
  for I := 0 to Iter - 1 do
    if NLShifts[I] > 0 then
    begin
      NLS := NLShifts[I];
      for K := 0 to SHELL_FRAME - 1 do
      begin
        AbsQ := FPulses[I * SHELL_FRAME + K];
        for J := 1 to NLS do
          AbsQ := (AbsQ shl 1) + FRd^.Icdf(@SK_LSB_ICDF[0], 8);
        FPulses[I * SHELL_FRAME + K] := AbsQ;
      end;
      SumPulses[I] := SumPulses[I] or (NLS shl 5);
    end;
  { the signs }
  Icdf[1] := 0;
  SignBase := 7 * (AQuantOffsetType + (ASignalType shl 1));
  for I := 0 to ((AFrameLength + SHELL_FRAME div 2) shr 4) - 1 do
  begin
    P := SumPulses[I];
    if P > 0 then
    begin
      Icdf[0] := SK_SIGN_ICDF[SignBase + Min(P and $1F, 6)];
      for J := 0 to SHELL_FRAME - 1 do
        if FPulses[I * SHELL_FRAME + J] > 0 then
          if FRd^.Icdf(@Icdf[0], 8) = 0 then
            FPulses[I * SHELL_FRAME + J] := -FPulses[I * SHELL_FRAME + J];
    end;
  end;
end;

procedure TSilkDecoder.DecodeParameters(var C: TSilkChannel; var Ctl: TSilkControl; ACond: Integer);
var
  I, K, Ix, IndTmp, Threshold, OutQ10, PredQ10, Tmp, Entry, MinLag, MaxLag, Lag, CbkSize: Integer;
  NLSF, NLSF0: array[0..MAX_LPC_ORDER - 1] of SmallInt;
  PredQ8: array[0..MAX_LPC_ORDER - 1] of Integer;
  ResQ10: array[0..MAX_LPC_ORDER - 1] of Integer;
  Book: TNlsfBook;
  Cbk: PShortInt;
  LagCB: PShortInt;
begin
  FillChar(ResQ10, SizeOf(ResQ10), 0);
  FillChar(PredQ8, SizeOf(PredQ8), 0);
  { the gains }
  for K := 0 to C.NbSubfr - 1 do
  begin
    if (K = 0) and (ACond <> CODE_CONDITIONALLY) then
      C.LastGainIndex := Max(C.Ind.Gains[K], C.LastGainIndex - 16)
    else
    begin
      IndTmp := C.Ind.Gains[K] + MIN_DELTA_GAIN_QUANT;
      Threshold := 2 * MAX_DELTA_GAIN_QUANT - N_LEVELS_QGAIN + C.LastGainIndex;
      if IndTmp > Threshold then
        Inc(C.LastGainIndex, (IndTmp shl 1) - Threshold)
      else
        Inc(C.LastGainIndex, IndTmp);
    end;
    C.LastGainIndex := EnsureRange(C.LastGainIndex, 0, N_LEVELS_QGAIN - 1);
    Ctl.GainsQ16[K] := Log2Lin(Min(SMULWB(GAIN_INV_SCALE_Q16, C.LastGainIndex) + GAIN_OFFSET, 3967));
  end;

  { the line frequencies }
  Book := BookOf(C);
  for I := 0 to Book.Order div 2 - 1 do
  begin
    Entry := Book.EcSel[C.Ind.NLSF[0] * Book.Order div 2 + I];
    PredQ8[2 * I] := Book.Pred[2 * I + (Entry and 1) * (Book.Order - 1)];
    PredQ8[2 * I + 1] := Book.Pred[2 * I + ((Entry shr 4) and 1) * (Book.Order - 1) + 1];
  end;
  OutQ10 := 0;
  for I := Book.Order - 1 downto 0 do
  begin
    PredQ10 := SarLongint(SmallInt(OutQ10) * PredQ8[I], 8);
    OutQ10 := C.Ind.NLSF[I + 1] * 1024;
    if OutQ10 > 0 then
      Dec(OutQ10, NLSF_LEVEL_ADJ_Q10)
    else if OutQ10 < 0 then
      Inc(OutQ10, NLSF_LEVEL_ADJ_Q10);
    OutQ10 := SMLAWB(PredQ10, OutQ10, Book.QuantStepQ16);
    ResQ10[I] := SmallInt(OutQ10);
  end;
  for I := 0 to Book.Order - 1 do
  begin
    Tmp := (ResQ10[I] * 16384) div Book.Wght[C.Ind.NLSF[0] * Book.Order + I] +
      Integer(Book.CB1[C.Ind.NLSF[0] * Book.Order + I]) * 128;
    NLSF[I] := EnsureRange(Tmp, 0, 32767);
  end;
  NLSFStabilize(@NLSF[0], Book.DeltaMin, Book.Order);
  NLSF2A(@Ctl.PredCoefQ12[1][0], @NLSF[0], C.LpcOrder);
  if C.FirstFrameAfterReset then
    C.Ind.NLSFInterpCoefQ2 := 4;
  if C.Ind.NLSFInterpCoefQ2 < 4 then
  begin
    for I := 0 to C.LpcOrder - 1 do
      NLSF0[I] := EnsureRange(C.PrevNLSF[I] +
        SarLongint(C.Ind.NLSFInterpCoefQ2 * (Integer(NLSF[I]) - C.PrevNLSF[I]), 2), 0, 32767);
    NLSF2A(@Ctl.PredCoefQ12[0][0], @NLSF0[0], C.LpcOrder);
  end
  else
    Ctl.PredCoefQ12[0] := Ctl.PredCoefQ12[1];
  Move(NLSF[0], C.PrevNLSF[0], C.LpcOrder * SizeOf(SmallInt));

  if C.Ind.SignalType = TYPE_VOICED then
  begin
    { the pitch of each part }
    if C.FsKHz = 8 then
    begin
      if C.NbSubfr = 4 then
      begin
        LagCB := @SK_CB_LAGS_STAGE2[0];
        CbkSize := 11;
      end
      else
      begin
        LagCB := @SK_CB_LAGS_STAGE2_10_MS[0];
        CbkSize := 3;
      end;
    end
    else if C.NbSubfr = 4 then
    begin
      LagCB := @SK_CB_LAGS_STAGE3[0];
      CbkSize := 34;
    end
    else
    begin
      LagCB := @SK_CB_LAGS_STAGE3_10_MS[0];
      CbkSize := 12;
    end;
    if (C.Ind.ContourIndex < 0) or (C.Ind.ContourIndex >= CbkSize) then
      raise ESilkError.Create('Opus (speech): a pitch contour outside its table');
    MinLag := 2 * C.FsKHz;
    MaxLag := 18 * C.FsKHz;
    Lag := MinLag + C.Ind.LagIndex;
    for K := 0 to C.NbSubfr - 1 do
      Ctl.PitchL[K] := EnsureRange(Lag + LagCB[K * CbkSize + C.Ind.ContourIndex], MinLag, MaxLag);
    case C.Ind.PERIndex of
      0: Cbk := @SK_LTP_GAIN_VQ_0[0];
      1: Cbk := @SK_LTP_GAIN_VQ_1[0];
    else
      Cbk := @SK_LTP_GAIN_VQ_2[0];
    end;
    for K := 0 to C.NbSubfr - 1 do
    begin
      Ix := C.Ind.LTP[K];
      for I := 0 to LTP_ORDER - 1 do
        Ctl.LTPCoefQ14[K * LTP_ORDER + I] := Integer(Cbk[Ix * LTP_ORDER + I]) * 128;
    end;
    Ctl.LTPScaleQ14 := SK_LTPSCALES_TABLE_Q14[C.Ind.LTPScaleIndex];
  end
  else
  begin
    FillChar(Ctl.PitchL, SizeOf(Ctl.PitchL), 0);
    FillChar(Ctl.LTPCoefQ14, SizeOf(Ctl.LTPCoefQ14), 0);
    C.Ind.PERIndex := 0;
    Ctl.LTPScaleQ14 := 0;
  end;
end;

procedure TSilkDecoder.DecodeFrame(var C: TSilkChannel; AOut: PSmallInt; ACond: Integer);
var
  Ctl: TSilkControl;
  MvLen: Integer;
begin
  Ctl := Default(TSilkControl);
  DecodeIndices(C, C.FramesDecoded, False, ACond);
  DecodePulses(C.Ind.SignalType, C.Ind.QuantOffsetType, C.FrameLength);
  DecodeParameters(C, Ctl, ACond);
  DecodeCore(C, Ctl, AOut);
  MvLen := C.LtpMemLength - C.FrameLength;
  Move(C.OutBuf[C.FrameLength], C.OutBuf[0], MvLen * SizeOf(SmallInt));
  Move(AOut^, C.OutBuf[MvLen], C.FrameLength * SizeOf(SmallInt));
  C.PrevSignalType := C.Ind.SignalType;
  C.FirstFrameAfterReset := False;
  C.LagPrev := Ctl.PitchL[C.NbSubfr - 1];
end;

procedure TSilkDecoder.StereoPred(out APred: array of Integer);
var
  N, LowQ13, StepQ13: Integer;
  Ix: array[0..1, 0..2] of Integer;
begin
  N := FRd^.Icdf(@SK_STEREO_PRED_JOINT_ICDF[0], 8);
  Ix[0][2] := N div 5;
  Ix[1][2] := N - 5 * Ix[0][2];
  for N := 0 to 1 do
  begin
    Ix[N][0] := FRd^.Icdf(@SK_UNIFORM3_ICDF[0], 8);
    Ix[N][1] := FRd^.Icdf(@SK_UNIFORM5_ICDF[0], 8);
  end;
  for N := 0 to 1 do
  begin
    Inc(Ix[N][0], 3 * Ix[N][2]);
    LowQ13 := SK_STEREO_PRED_QUANT_Q13[Ix[N][0]];
    StepQ13 := SMULWB(SK_STEREO_PRED_QUANT_Q13[Ix[N][0] + 1] - LowQ13, 6554);
    APred[N] := LowQ13 + StepQ13 * (2 * Ix[N][1] + 1);
  end;
  Dec(APred[0], APred[1]);
end;

function TSilkDecoder.Decode(var ARd: TOpusRange; AStreamChannels, ARateHz, APacketMs: Integer;
  AFirst: Boolean; AOut: PSmallInt; out ASamples: Integer): Boolean;
var
  N, I, FsKHz, Symbol, Cond, FrameIndex, NDec: Integer;
  OnlyMiddle, HasSide, StereoToMono: Boolean;
  Pred: array[0..1] of Integer;
begin
  Result := False;
  ASamples := 0;
  if (AStreamChannels < 1) or (AStreamChannels > 2) then
    Exit;
  if (ARateHz <> 8000) and (ARateHz <> 12000) and (ARateHz <> 16000) then
    Exit;
  if (APacketMs <> 10) and (APacketMs <> 20) and (APacketMs <> 40) and (APacketMs <> 60) then
    Exit;
  FRd := @ARd;
  FsKHz := ARateHz div 1000;
  OnlyMiddle := False;
  Pred[0] := 0;
  Pred[1] := 0;

  if AFirst then
    for N := 0 to AStreamChannels - 1 do
      FCh[N].FramesDecoded := 0;
  if AStreamChannels > FPrevInternal then
    ResetChannel(FCh[1]);
  StereoToMono := (AStreamChannels = 1) and (FPrevInternal = 2) and (FsKHz = FCh[0].FsKHz);

  if FCh[0].FramesDecoded = 0 then
    for N := 0 to AStreamChannels - 1 do
    begin
      case APacketMs of
        10:
          begin
            FCh[N].FramesPerPacket := 1;
            FCh[N].NbSubfr := 2;
          end;
        20:
          begin
            FCh[N].FramesPerPacket := 1;
            FCh[N].NbSubfr := 4;
          end;
        40:
          begin
            FCh[N].FramesPerPacket := 2;
            FCh[N].NbSubfr := 4;
          end;
      else
        begin
          FCh[N].FramesPerPacket := 3;
          FCh[N].NbSubfr := 4;
        end;
      end;
      SetFs(FCh[N], FsKHz);
    end;
  if FCh[0].FramesDecoded >= FCh[0].FramesPerPacket then
    Exit;

  if (FApiChannels = 2) and (AStreamChannels = 2) and ((FPrevApi = 1) or (FPrevInternal = 1)) then
  begin
    FPredPrevQ13[0] := 0;
    FPredPrevQ13[1] := 0;
    FSide[0] := 0;
    FSide[1] := 0;
    FCh[1].Resampler := FCh[0].Resampler;
  end;
  FPrevApi := FApiChannels;
  FPrevInternal := AStreamChannels;

  if FCh[0].FramesDecoded = 0 then
  begin
    { which frames hold speech, and which have a coarser copy in front }
    for N := 0 to AStreamChannels - 1 do
    begin
      for I := 0 to FCh[N].FramesPerPacket - 1 do
        FCh[N].VAD[I] := ARd.BitLogp(1);
      FCh[N].LBRRFlag := ARd.BitLogp(1);
    end;
    for N := 0 to AStreamChannels - 1 do
    begin
      FCh[N].LBRRFlags[0] := 0;
      FCh[N].LBRRFlags[1] := 0;
      FCh[N].LBRRFlags[2] := 0;
      if FCh[N].LBRRFlag <> 0 then
      begin
        if FCh[N].FramesPerPacket = 1 then
          FCh[N].LBRRFlags[0] := 1
        else
        begin
          if FCh[N].FramesPerPacket = 2 then
            Symbol := ARd.Icdf(@SK_LBRR_FLAGS_2_ICDF[0], 8) + 1
          else
            Symbol := ARd.Icdf(@SK_LBRR_FLAGS_3_ICDF[0], 8) + 1;
          for I := 0 to FCh[N].FramesPerPacket - 1 do
            FCh[N].LBRRFlags[I] := (Symbol shr I) and 1;
        end;
      end;
    end;
    { the coarser copies are read past }
    for I := 0 to FCh[0].FramesPerPacket - 1 do
      for N := 0 to AStreamChannels - 1 do
        if FCh[N].LBRRFlags[I] <> 0 then
        begin
          if (AStreamChannels = 2) and (N = 0) then
          begin
            StereoPred(Pred);
            if FCh[1].LBRRFlags[I] = 0 then
              OnlyMiddle := ARd.Icdf(@SK_STEREO_ONLY_CODE_MID_ICDF[0], 8) <> 0;
          end;
          if (I > 0) and (FCh[N].LBRRFlags[I - 1] <> 0) then
            Cond := CODE_CONDITIONALLY
          else
            Cond := CODE_INDEPENDENTLY;
          DecodeIndices(FCh[N], I, True, Cond);
          DecodePulses(FCh[N].Ind.SignalType, FCh[N].Ind.QuantOffsetType, FCh[N].FrameLength);
        end;
  end;

  OnlyMiddle := False;
  if AStreamChannels = 2 then
  begin
    StereoPred(Pred);
    if FCh[1].VAD[FCh[0].FramesDecoded] = 0 then
      OnlyMiddle := ARd.Icdf(@SK_STEREO_ONLY_CODE_MID_ICDF[0], 8) <> 0;
  end;
  if (AStreamChannels = 2) and (not OnlyMiddle) and FPrevOnlyMiddle then
  begin
    FillChar(FCh[1].OutBuf, SizeOf(FCh[1].OutBuf), 0);
    FillChar(FCh[1].SLPCQ14, SizeOf(FCh[1].SLPCQ14), 0);
    FCh[1].LagPrev := 100;
    FCh[1].LastGainIndex := 10;
    FCh[1].PrevSignalType := 0;
    FCh[1].FirstFrameAfterReset := True;
  end;
  HasSide := not OnlyMiddle;

  NDec := FCh[0].FrameLength;
  for N := 0 to AStreamChannels - 1 do
  begin
    if (N = 0) or HasSide then
    begin
      FrameIndex := FCh[0].FramesDecoded - N;
      if FrameIndex <= 0 then
        Cond := CODE_INDEPENDENTLY
      else if (N > 0) and FPrevOnlyMiddle then
        Cond := CODE_INDEPENDENTLY_NO_LTP_SCALING
      else
        Cond := CODE_CONDITIONALLY;
      DecodeFrame(FCh[N], @FTmp[N][2], Cond);
    end
    else
      FillChar(FTmp[N][2], NDec * SizeOf(SmallInt), 0);
    Inc(FCh[N].FramesDecoded);
  end;

  if (FApiChannels = 2) and (AStreamChannels = 2) then
    MSToLR(Pred, FCh[0].FsKHz, NDec)
  else
  begin
    FTmp[0][0] := FMid[0];
    FTmp[0][1] := FMid[1];
    FMid[0] := FTmp[0][NDec];
    FMid[1] := FTmp[0][NDec + 1];
  end;

  ASamples := NDec * 48 div FCh[0].FsKHz;
  for N := 0 to Min(FApiChannels, AStreamChannels) - 1 do
  begin
    Resample(FCh[N].Resampler, @FRsOut[0], @FTmp[N][1], NDec);
    for I := 0 to ASamples - 1 do
      AOut[N + FApiChannels * I] := FRsOut[I];
  end;
  if (FApiChannels = 2) and (AStreamChannels = 1) then
  begin
    if StereoToMono then
    begin
      Resample(FCh[1].Resampler, @FRsOut[0], @FTmp[0][1], NDec);
      for I := 0 to ASamples - 1 do
        AOut[1 + 2 * I] := FRsOut[I];
    end
    else
      for I := 0 to ASamples - 1 do
        AOut[1 + 2 * I] := AOut[2 * I];
  end;
  FPrevOnlyMiddle := OnlyMiddle;
  CheckGuards;
  Result := True;
end;

end.
