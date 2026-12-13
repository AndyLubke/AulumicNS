unit ALDecCelt;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALDecCelt
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The music codec of Opus (CELT; RFC 6716, section 4.3): one frame per call,
  in double precision, at 48 kHz.

  A frame is 120, 240, 480 or 960 samples. Its spectrum is split into 21
  bands. For each band the frame holds the energy - a coarse value predicted
  from the band below and the frame before, then finer bits - and the shape:
  a vector of unit length, stored as a number of signed pulses spread over
  the band's lines. How many bits each band gets is not stored: decoder and
  encoder work it out the same way from what is left of the frame, so every
  step of that calculation is done in whole numbers exactly as the format
  says.

  A band with no bits is filled from the band below it or with noise; a
  band of two channels is stored as a mid and a side part with the angle
  between them. A frame with a sharp attack is cut into short blocks of 120
  samples. Shape times energy is the spectrum; the inverse transform and a
  window overlap it with the frame before. Last come a comb filter that
  sharpens the pitch of a voice and the de-emphasis.

  The decoder keeps the sound it made (for the comb filter and the overlap)
  and the band energies of the last frames. The frame's range decoder is
  handed in, so that a frame which begins with the speech codec can go on
  here.

  No input makes the decoder read or write outside its buffers: the range
  decoder hands out zeros behind the end of a frame, and every count is
  bounded by the tables. Guard values behind the buffers are looked at after
  every frame (CheckGuards). Routines whose arithmetic wraps on purpose run
  without range and overflow checks; nothing else does.

  The decoder follows the reference decoder of RFC 6716 (libopus, BSD
  licence); see THIRD-PARTY-NOTICES.
  ============================================================================== }

interface

uses
  SysUtils, Math, AuAudioTypes, ALOpusRange;

const
  CELT_BANDS = 21;
  CELT_SHORT = 120;            // the samples of a short block
  CELT_MAX_FRAME = 960;
  CELT_OVERLAP = 120;
  CELT_HISTORY = 2048;         // the sound kept of each channel

type
  TCeltVec = array[0..2 * CELT_MAX_FRAME - 1] of Double;
  PCeltVec = ^TCeltVec;

  TCeltCplx = record
    Re, Im: Double;
  end;
  TCeltCplxVec = array[0..479] of TCeltCplx;
  PCeltCplxVec = ^TCeltCplxVec;

  TCeltHistory = array[0..CELT_HISTORY + CELT_OVERLAP - 1] of Double;
  PCeltHistory = ^TCeltHistory;
  TCeltEnergies = array[0..2 * CELT_BANDS - 1] of Double;

  { TCeltDecoder }

  TCeltDecoder = class
  private
    FChannels: Integer;
    FStreamChannels: Integer;
    FStart, FEnd: Integer;
    FRng: Cardinal;
    FPfPeriod, FPfPeriodOld: Integer;
    FPfGain, FPfGainOld: Double;
    FPfTapset, FPfTapsetOld: Integer;
    FDeemph: array[0..1] of Double;
    FOldE, FLogE, FLogE2: TCeltEnergies;

    FMem0: TCeltHistory;
    FGuard0: QWord;
    FMem1: TCeltHistory;
    FGuard1: QWord;
    FX: TCeltVec;
    FGuard2: QWord;
    FFreq: array[0..CELT_MAX_FRAME - 1] of Double;
    FGuard3: QWord;
    FFreq2: array[0..CELT_MAX_FRAME - 1] of Double;
    FGuard4: QWord;
    FNorm: array[0..CELT_MAX_FRAME - 1] of Double;
    FGuard5: QWord;
    FNorm2: array[0..CELT_MAX_FRAME - 1] of Double;
    FGuard6: QWord;
    FScratch: array[0..255] of Double;
    FGuard7: QWord;
    FZ, FZOut: TCeltCplxVec;
    FGuard8: QWord;
    FCollapse: array[0..2 * CELT_BANDS - 1] of Byte;
    FGuard9: QWord;

    FWindow: array[0..CELT_OVERLAP - 1] of Double;
    FTrig: array[0..3] of array of Double;
    FTw: TCeltCplxVec;

    { the band that is being decoded }
    FRd: POpusRange;
    FBand: Integer;
    FIntensity: Integer;
    FSpread: Integer;
    FTfChange: Integer;
    FRemaining: Integer;
    FSeed: Cardinal;
    FDisableInv: Boolean;

    procedure SetGuards;
    function Mem(AChannel: Integer): PCeltHistory; inline;
    procedure UnquantCoarse(AStart, AEnd: Integer; AIntra: Boolean; AC, ALM: Integer);
    procedure UnquantFine(AStart, AEnd: Integer; const AFine: array of Integer; AC: Integer);
    procedure UnquantFinalise(AStart, AEnd: Integer; const AFine, APrio: array of Integer;
      ABitsLeft, AC: Integer);
    procedure TfDecode(AStart, AEnd: Integer; ATransient: Boolean; var ATf: array of Integer; ALM: Integer);
    function Allocate(AStart, AEnd: Integer; const AOffsets, ACap: array of Integer; ATrim: Integer;
      out AIntensity, ADual: Integer; ATotal: Integer; out ABalance: Integer;
      var APulses, AEBits, APrio: array of Integer; AC, ALM: Integer): Integer;
    function Unquant(X: PCeltVec; N, K, ASpread, B: Integer; AGain: Double): Cardinal;
    procedure ComputeTheta(N: Integer; var B_: Integer; ABlocks, ABlocks0, ALM: Integer;
      AStereo: Boolean; var AFill: Integer;
      out AInv: Boolean; out AMid, ASide, ADelta, ATheta, AQalloc: Integer);
    function QuantBandN1(X, Y, ALowOut: PCeltVec): Cardinal;
    function QuantPartition(X: PCeltVec; N, ABits, ABlocks: Integer; ALow: PCeltVec; ALM: Integer;
      AGain: Double; AFill: Integer): Cardinal;
    function QuantBand(X: PCeltVec; N, ABits, ABlocks: Integer; ALow: PCeltVec; ALM: Integer;
      ALowOut: PCeltVec; AGain: Double; AScratch: PCeltVec; AFill: Integer): Cardinal;
    function QuantBandStereo(X, Y: PCeltVec; N, ABits, ABlocks: Integer; ALow: PCeltVec; ALM: Integer;
      ALowOut, AScratch: PCeltVec; AFill: Integer): Cardinal;
    procedure QuantAllBands(AStart, AEnd: Integer; X, Y: PCeltVec; const APulses: array of Integer;
      AShort: Boolean; ASpread: Integer; ADual: Boolean; AIntensity: Integer;
      const ATf: array of Integer; ATotalBits, ABalance, ALM, ACoded: Integer);
    procedure AntiCollapse(X: PCeltVec; ALM, AC, ASize, AStart, AEnd: Integer;
      const APulses: array of Integer; ASeed: Cardinal);
    procedure Denormalise(X: PCeltVec; AFreq: PCeltVec; AEnergy: PDouble; AStart, AEnd, AM: Integer;
      ASilence: Boolean);
    procedure Fft(AN, AStride: Integer; AIn, AOut: PCeltCplxVec);
    procedure ImdctBlock(AIn: PCeltVec; AOut: PCeltVec; AShift, AStride: Integer);
    procedure Synthesis(AC, ACC: Integer; ATransient: Boolean; ALM: Integer; ASilence: Boolean;
      AStart, AEnd: Integer);
    procedure CombFilter(ABuf: PCeltHistory; AAt, T0, T1, N: Integer; G0, G1: Double;
      ATap0, ATap1, AOverlap: Integer);
    procedure Deemphasis(AOut: PDouble; N: Integer);
  public
    { AChannels: the channels handed out, 1 or 2 }
    constructor Create(AChannels: Integer);
    procedure Reset;
    { Decodes one frame of AFrameSize samples from the range decoder, which
      was begun on the frame's ALen bytes, into AOut (AFrameSize times the
      channels of the decoder; full scale is -1 to 1, and a frame may go
      beyond it, so whoever rounds the samples limits them first). False:
      the frame is not one the format allows; what was handed out is then
      silence. }
    function Decode(var ARd: TOpusRange; ALen, AFrameSize: Integer; AOut: PDouble): Boolean;
    { A frame that is missing: silence, and the decoder begins anew }
    procedure DecodeLost(AFrameSize: Integer; AOut: PDouble);
    { Raises EAuGuard when something was written behind a buffer }
    procedure CheckGuards;
    property Channels: Integer read FChannels;
    { The channels of the stream; what a frame says, 1 or 2 }
    property StreamChannels: Integer read FStreamChannels write FStreamChannels;
    { The bands a frame holds: from the first (0, or 17 behind the speech
      codec) up to the one its bandwidth ends at }
    property StartBand: Integer read FStart write FStart;
    property EndBand: Integer read FEnd write FEnd;
    { The state of the range decoder after the frame }
    property FinalRange: Cardinal read FRng;
  end;

implementation

{$I ALDecCeltTables.inc}

const
  NB = CELT_BANDS;
  BITRES = 3;
  MAX_LM = 3;
  MAX_FINE_BITS = 8;
  FINE_OFFSET = 21;
  QTHETA_OFFSET = 4;
  QTHETA_OFFSET_TWOPHASE = 16;
  ALLOC_STEPS = 6;
  ALLOC_VECTORS = 11;
  SPREAD_NONE = 0;
  SPREAD_NORMAL = 2;
  SPREAD_AGGRESSIVE = 3;
  COMB_MINPERIOD = 15;
  PREEMPH = 0.85000610;
  VERY_SMALL = 1e-30;
  EPSILON = 1e-15;
  MAX_BAND = 176;              // the lines of the widest band of a long frame

  EBANDS: array[0..NB] of SmallInt = (0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 34, 40,
    48, 60, 78, 100);
  E_MEANS: array[0..24] of Double = (6.437500, 6.250000, 5.750000, 5.312500, 5.062500, 4.812500,
    4.500000, 4.375000, 4.875000, 4.687500, 4.562500, 4.437500, 4.875000, 4.625000, 4.312500, 4.500000,
    4.375000, 4.625000, 4.750000, 4.437500, 3.750000, 3.750000, 3.750000, 3.750000, 3.750000);
  PRED_COEF: array[0..3] of Double = (29440 / 32768, 26112 / 32768, 21248 / 32768, 16384 / 32768);
  BETA_COEF: array[0..3] of Double = (30147 / 32768, 22282 / 32768, 12124 / 32768, 6554 / 32768);
  BETA_INTRA = 4915 / 32768;
  SMALL_ENERGY_ICDF: array[0..2] of Byte = (2, 1, 0);
  TAPSET_ICDF: array[0..2] of Byte = (2, 1, 0);
  SPREAD_ICDF: array[0..3] of Byte = (25, 23, 2, 0);
  TRIM_ICDF: array[0..10] of Byte = (126, 124, 119, 109, 87, 41, 19, 9, 4, 2, 0);
  TF_SELECT: array[0..3, 0..7] of ShortInt = (
    (0, -1, 0, -1, 0, -1, 0, -1),
    (0, -1, 0, -2, 1, 0, 1, -1),
    (0, -2, 0, -3, 2, 0, 1, -1),
    (0, -2, 0, -3, 3, 0, 1, -1));
  LOG2_FRAC: array[0..23] of Byte = (0, 8, 13, 16, 19, 21, 23, 24, 26, 27, 28, 29, 30, 31, 32, 32, 33,
    34, 34, 35, 36, 36, 37, 37);
  PVQ_ROW: array[0..14] of Integer = (0, 176, 351, 525, 698, 870, 1041, 1131, 1178, 1207, 1226, 1240,
    1248, 1254, 1257);
  ORDERY: array[0..29] of Byte = (1, 0, 3, 0, 2, 1, 7, 0, 4, 3, 6, 1, 5, 2, 15, 0, 8, 7, 12, 3, 11, 4,
    14, 1, 9, 6, 13, 2, 10, 5);
  COMB_GAINS: array[0..2, 0..2] of Double = (
    (0.3066406250, 0.2170410156, 0.1296386719),
    (0.4638671875, 0.2680664062, 0.0),
    (0.7998046875, 0.1000976562, 0.0));

{ ---------------------------------------------------------------- whole numbers }

function Sar(AValue, AShift: Integer): Integer; inline;
begin
  Result := SarLongint(AValue, AShift);
end;

{$push}{$R-}{$Q-}

function FracMul16(A, B: Integer): Integer; inline;
begin
  Result := SarLongint(16384 + Integer(SmallInt(A)) * Integer(SmallInt(B)), 15);
end;

function LcgRand(ASeed: Cardinal): Cardinal; inline;
begin
  Result := Cardinal(QWord(1664525) * ASeed + 1013904223);
end;

function BitexactCos(X: Integer): Integer;
var
  Tmp, X2: Integer;
begin
  Tmp := (4096 + X * X) shr 13;
  X2 := SmallInt(Tmp);
  X2 := SmallInt((32767 - X2) + FracMul16(X2, -7651 + FracMul16(X2, 8277 + FracMul16(-626, X2))));
  Result := 1 + X2;
end;

function BitexactLog2Tan(ASin, ACos: Integer): Integer;
var
  Lc, Ls: Integer;
begin
  Lc := OpusILog(Cardinal(ACos));
  Ls := OpusILog(Cardinal(ASin));
  ACos := ACos shl (15 - Lc);
  ASin := ASin shl (15 - Ls);
  Result := (Ls - Lc) * 2048 + FracMul16(ASin, FracMul16(ASin, -2597) + 7932) -
    FracMul16(ACos, FracMul16(ACos, -2597) + 7932);
end;

function ISqrt32(AValue: Cardinal): Cardinal;
var
  B, G, T: Cardinal;
  Shift: Integer;
begin
  G := 0;
  if AValue = 0 then
    Exit(0);
  Shift := (OpusILog(AValue) - 1) shr 1;
  B := Cardinal(1) shl Shift;
  repeat
    T := ((G shl 1) + B) shl Shift;
    if T <= AValue then
    begin
      G := G + B;
      AValue := AValue - T;
    end;
    B := B shr 1;
    Dec(Shift);
  until Shift < 0;
  Result := G;
end;

{ The count of pulse vectors: row min(N, K), column max(N, K) of the table }
function PvqU(N, K: Integer): Cardinal; inline;
begin
  if N < K then
    Result := CELT_PVQ_U[PVQ_ROW[N] + K]
  else
    Result := CELT_PVQ_U[PVQ_ROW[K] + N];
end;

{ The pulse vector with the number AIndex among those of N lines and K
  pulses; returns the sum of its squares }
function Cwrsi(N, K: Integer; AIndex: Cardinal; Y: PInteger): Integer;
var
  P, Q: Cardinal;
  S, K0, Val, YY, At: Integer;
begin
  YY := 0;
  At := 0;
  while N > 2 do
  begin
    if K >= N then
    begin
      P := CELT_PVQ_U[PVQ_ROW[N] + K + 1];
      if AIndex >= P then S := -1 else S := 0;
      AIndex := AIndex - (P and Cardinal(S));
      K0 := K;
      Q := CELT_PVQ_U[PVQ_ROW[N] + N];
      if Q > AIndex then
      begin
        K := N;
        repeat
          Dec(K);
          P := CELT_PVQ_U[PVQ_ROW[K] + N];
        until P <= AIndex;
      end
      else
      begin
        P := CELT_PVQ_U[PVQ_ROW[N] + K];
        while P > AIndex do
        begin
          Dec(K);
          P := CELT_PVQ_U[PVQ_ROW[N] + K];
        end;
      end;
      AIndex := AIndex - P;
      Val := (K0 - K + S) xor S;
      Y[At] := Val;
      Inc(At);
      YY := YY + Val * Val;
    end
    else
    begin
      P := CELT_PVQ_U[PVQ_ROW[K] + N];
      Q := CELT_PVQ_U[PVQ_ROW[K + 1] + N];
      if (P <= AIndex) and (AIndex < Q) then
      begin
        AIndex := AIndex - P;
        Y[At] := 0;
        Inc(At);
      end
      else
      begin
        if AIndex >= Q then S := -1 else S := 0;
        AIndex := AIndex - (Q and Cardinal(S));
        K0 := K;
        repeat
          Dec(K);
          P := CELT_PVQ_U[PVQ_ROW[K] + N];
        until P <= AIndex;
        AIndex := AIndex - P;
        Val := (K0 - K + S) xor S;
        Y[At] := Val;
        Inc(At);
        YY := YY + Val * Val;
      end;
    end;
    Dec(N);
  end;
  { two lines }
  P := Cardinal(2 * K + 1);
  if AIndex >= P then S := -1 else S := 0;
  AIndex := AIndex - (P and Cardinal(S));
  K0 := K;
  K := Integer((AIndex + 1) shr 1);
  if K <> 0 then
    AIndex := AIndex - Cardinal(2 * K - 1);
  Val := (K0 - K + S) xor S;
  Y[At] := Val;
  Inc(At);
  YY := YY + Val * Val;
  { one line }
  S := -Integer(AIndex);
  Val := (K + S) xor S;
  Y[At] := Val;
  YY := YY + Val * Val;
  Result := YY;
end;

{$pop}

function GetPulses(I: Integer): Integer; inline;
begin
  if I < 8 then
    Result := I
  else
    Result := (8 + (I and 7)) shl ((I shr 3) - 1);
end;

function Bits2Pulses(ABand, ALM, ABits: Integer): Integer;
var
  Base, Lo, Hi, Mid, I, LoBits: Integer;
begin
  Base := CELT_CACHE_INDEX[(ALM + 1) * NB + ABand];
  Lo := 0;
  Hi := CELT_CACHE_BITS[Base];
  Dec(ABits);
  for I := 1 to 6 do
  begin
    Mid := (Lo + Hi + 1) shr 1;
    if CELT_CACHE_BITS[Base + Mid] >= ABits then
      Hi := Mid
    else
      Lo := Mid;
  end;
  if Lo = 0 then
    LoBits := -1
  else
    LoBits := CELT_CACHE_BITS[Base + Lo];
  if ABits - LoBits <= CELT_CACHE_BITS[Base + Hi] - ABits then
    Result := Lo
  else
    Result := Hi;
end;

function Pulses2Bits(ABand, ALM, APulses: Integer): Integer;
begin
  if APulses = 0 then
    Result := 0
  else
    Result := CELT_CACHE_BITS[CELT_CACHE_INDEX[(ALM + 1) * NB + ABand] + APulses] + 1;
end;

function LaplaceDecode(var ARd: TOpusRange; AFs: Cardinal; ADecay: Integer): Integer;
var
  Fl, Fm, Top: Cardinal;
  Di: Integer;
begin
  Result := 0;
  Fm := ARd.DecodeBin(15);
  Fl := 0;
  if Fm >= AFs then
  begin
    Inc(Result);
    Fl := AFs;
    AFs := (((32768 - 32 - AFs) * Cardinal(16384 - ADecay)) shr 15) + 1;
    while (AFs > 1) and (Fm >= Fl + 2 * AFs) do
    begin
      AFs := AFs * 2;
      Fl := Fl + AFs;
      AFs := (((AFs - 2) * Cardinal(ADecay)) shr 15) + 1;
      Inc(Result);
    end;
    if AFs <= 1 then
    begin
      Di := Integer(Fm - Fl) shr 1;
      Inc(Result, Di);
      Fl := Fl + Cardinal(2 * Di);
    end;
    if Fm < Fl + AFs then
      Result := -Result
    else
      Fl := Fl + AFs;
  end;
  Top := Fl + AFs;
  if Top > 32768 then
    Top := 32768;
  ARd.Update(Fl, Top, 32768);
end;

{ ---------------------------------------------------------------- vectors }

procedure ExpRotation1(X: PCeltVec; ALen, AStride: Integer; C, S: Double);
var
  I: Integer;
  X1, X2: Double;
begin
  for I := 0 to ALen - AStride - 1 do
  begin
    X1 := X^[I];
    X2 := X^[I + AStride];
    X^[I + AStride] := C * X2 + S * X1;
    X^[I] := C * X1 - S * X2;
  end;
  for I := ALen - 2 * AStride - 1 downto 0 do
  begin
    X1 := X^[I];
    X2 := X^[I + AStride];
    X^[I + AStride] := C * X2 + S * X1;
    X^[I] := C * X1 - S * X2;
  end;
end;

procedure ExpRotation(X: PCeltVec; ALen, AStride, K, ASpread: Integer);
const
  SPREAD_FACTOR: array[0..2] of Integer = (15, 10, 5);
var
  I, Stride2, Factor: Integer;
  C, S, Gain, Theta: Double;
begin
  if (2 * K >= ALen) or (ASpread = SPREAD_NONE) then
    Exit;
  Factor := SPREAD_FACTOR[ASpread - 1];
  Gain := ALen / (ALen + Factor * K);
  Theta := 0.5 * Gain * Gain;
  C := Cos(0.5 * Pi * Theta);
  S := Cos(0.5 * Pi * (1.0 - Theta));
  Stride2 := 0;
  if ALen >= 8 * AStride then
  begin
    Stride2 := 1;
    while (Stride2 * Stride2 + Stride2) * AStride + (AStride shr 2) < ALen do
      Inc(Stride2);
  end;
  ALen := ALen div AStride;
  for I := 0 to AStride - 1 do
  begin
    if Stride2 <> 0 then
      ExpRotation1(PCeltVec(@X^[I * ALen]), ALen, Stride2, S, C);
    ExpRotation1(PCeltVec(@X^[I * ALen]), ALen, 1, C, S);
  end;
end;

procedure Renormalise(X: PCeltVec; N: Integer; AGain: Double);
var
  I: Integer;
  E, G: Double;
begin
  E := EPSILON;
  for I := 0 to N - 1 do
    E := E + X^[I] * X^[I];
  G := AGain / Sqrt(E);
  for I := 0 to N - 1 do
    X^[I] := X^[I] * G;
end;

procedure Haar1(X: PCeltVec; N0, AStride: Integer);
const
  HALF_SQRT = 0.70710678118654752440;
var
  I, J: Integer;
  T1, T2: Double;
begin
  N0 := N0 shr 1;
  for I := 0 to AStride - 1 do
    for J := 0 to N0 - 1 do
    begin
      T1 := HALF_SQRT * X^[AStride * 2 * J + I];
      T2 := HALF_SQRT * X^[AStride * (2 * J + 1) + I];
      X^[AStride * 2 * J + I] := T1 + T2;
      X^[AStride * (2 * J + 1) + I] := T1 - T2;
    end;
end;

procedure DeinterleaveHadamard(X: PCeltVec; N0, AStride: Integer; AHadamard: Boolean);
var
  Tmp: array[0..MAX_BAND - 1] of Double;
  I, J, N: Integer;
begin
  N := N0 * AStride;
  FillChar(Tmp, SizeOf(Tmp), 0);
  if AHadamard then
  begin
    for I := 0 to AStride - 1 do
      for J := 0 to N0 - 1 do
        Tmp[ORDERY[AStride - 2 + I] * N0 + J] := X^[J * AStride + I];
  end
  else
    for I := 0 to AStride - 1 do
      for J := 0 to N0 - 1 do
        Tmp[I * N0 + J] := X^[J * AStride + I];
  Move(Tmp[0], X^[0], N * SizeOf(Double));
end;

procedure InterleaveHadamard(X: PCeltVec; N0, AStride: Integer; AHadamard: Boolean);
var
  Tmp: array[0..MAX_BAND - 1] of Double;
  I, J, N: Integer;
begin
  N := N0 * AStride;
  FillChar(Tmp, SizeOf(Tmp), 0);
  if AHadamard then
  begin
    for I := 0 to AStride - 1 do
      for J := 0 to N0 - 1 do
        Tmp[J * AStride + I] := X^[ORDERY[AStride - 2 + I] * N0 + J];
  end
  else
    for I := 0 to AStride - 1 do
      for J := 0 to N0 - 1 do
        Tmp[J * AStride + I] := X^[I * N0 + J];
  Move(Tmp[0], X^[0], N * SizeOf(Double));
end;

function ComputeQn(N, B, AOffset, APulseCap: Integer; AStereo: Boolean): Integer;
const
  EXP2_TABLE8: array[0..7] of Integer = (16384, 17866, 19483, 21247, 23170, 25267, 27554, 30048);
var
  Qb, N2: Integer;
begin
  N2 := 2 * N - 1;
  if AStereo and (N = 2) then
    Dec(N2);
  Qb := (B + N2 * AOffset) div N2;
  Qb := Min(B - APulseCap - (4 shl BITRES), Qb);
  Qb := Min(8 shl BITRES, Qb);
  if Qb < (1 shl BITRES) shr 1 then
    Result := 1
  else
  begin
    Result := EXP2_TABLE8[Qb and 7] shr (14 - (Qb shr BITRES));
    Result := ((Result + 1) shr 1) shl 1;
  end;
end;

procedure StereoMerge(X, Y: PCeltVec; AMid: Double; N: Integer);
var
  J: Integer;
  Xp, Side, El, Er, LGain, RGain, L, R: Double;
begin
  Xp := 0;
  Side := 0;
  for J := 0 to N - 1 do
  begin
    Xp := Xp + Y^[J] * X^[J];
    Side := Side + Y^[J] * Y^[J];
  end;
  Xp := AMid * Xp;
  El := AMid * AMid + Side - 2 * Xp;
  Er := AMid * AMid + Side + 2 * Xp;
  if (Er < 6e-4) or (El < 6e-4) then
  begin
    Move(X^[0], Y^[0], N * SizeOf(Double));
    Exit;
  end;
  LGain := 1.0 / Sqrt(El);
  RGain := 1.0 / Sqrt(Er);
  for J := 0 to N - 1 do
  begin
    L := AMid * X^[J];
    R := Y^[J];
    X^[J] := LGain * (L - R);
    Y^[J] := RGain * (L + R);
  end;
end;

{ ---------------------------------------------------------------- TCeltDecoder }

constructor TCeltDecoder.Create(AChannels: Integer);
var
  I, S, N: Integer;
  A: Double;
begin
  inherited Create;
  if AChannels < 1 then AChannels := 1;
  if AChannels > 2 then AChannels := 2;
  FChannels := AChannels;
  FStreamChannels := AChannels;
  FStart := 0;
  FEnd := NB;
  for I := 0 to CELT_OVERLAP - 1 do
  begin
    A := Sin(0.5 * Pi * (I + 0.5) / CELT_OVERLAP);
    FWindow[I] := Sin(0.5 * Pi * A * A);
  end;
  for S := 0 to 3 do
  begin
    N := (2 * CELT_MAX_FRAME) shr S;
    SetLength(FTrig[S], N div 2);
    for I := 0 to N div 2 - 1 do
      FTrig[S][I] := Cos(2.0 * Pi * (I + 0.125) / N);
  end;
  for I := 0 to 479 do
  begin
    FTw[I].Re := Cos(2.0 * Pi * I / 480);
    FTw[I].Im := -Sin(2.0 * Pi * I / 480);
  end;
  Reset;
end;

procedure TCeltDecoder.SetGuards;
begin
  FGuard0 := AU_GUARD;
  FGuard1 := AU_GUARD;
  FGuard2 := AU_GUARD;
  FGuard3 := AU_GUARD;
  FGuard4 := AU_GUARD;
  FGuard5 := AU_GUARD;
  FGuard6 := AU_GUARD;
  FGuard7 := AU_GUARD;
  FGuard8 := AU_GUARD;
  FGuard9 := AU_GUARD;
end;

procedure TCeltDecoder.CheckGuards;
var
  Which: Integer;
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
  else if FGuard8 <> AU_GUARD then Which := 8
  else if FGuard9 <> AU_GUARD then Which := 9;
  if Which >= 0 then
  begin
    SetGuards;
    raise EAuGuard.CreateFmt('Opus decoder (music): buffer %d was overrun', [Which]);
  end;
end;

procedure TCeltDecoder.Reset;
var
  I: Integer;
begin
  FillChar(FMem0, SizeOf(FMem0), 0);
  FillChar(FMem1, SizeOf(FMem1), 0);
  FillChar(FOldE, SizeOf(FOldE), 0);
  for I := 0 to 2 * NB - 1 do
  begin
    FLogE[I] := -28.0;
    FLogE2[I] := -28.0;
  end;
  FRng := 0;
  FPfPeriod := 0;
  FPfPeriodOld := 0;
  FPfGain := 0;
  FPfGainOld := 0;
  FPfTapset := 0;
  FPfTapsetOld := 0;
  FDeemph[0] := 0;
  FDeemph[1] := 0;
  SetGuards;
end;

function TCeltDecoder.Mem(AChannel: Integer): PCeltHistory; inline;
begin
  if AChannel = 0 then
    Result := @FMem0
  else
    Result := @FMem1;
end;

procedure TCeltDecoder.UnquantCoarse(AStart, AEnd: Integer; AIntra: Boolean; AC, ALM: Integer);
var
  I, C, Qi, Pi_, Tell, Budget, Row: Integer;
  Prev: array[0..1] of Double;
  Coef, Beta, Q, Tmp: Double;
begin
  Prev[0] := 0;
  Prev[1] := 0;
  if AIntra then
  begin
    Coef := 0;
    Beta := BETA_INTRA;
    Row := (ALM * 2 + 1) * 42;
  end
  else
  begin
    Beta := BETA_COEF[ALM];
    Coef := PRED_COEF[ALM];
    Row := (ALM * 2) * 42;
  end;
  Budget := Integer(FRd^.Storage) * 8;
  for I := AStart to AEnd - 1 do
    for C := 0 to AC - 1 do
    begin
      Tell := FRd^.Tell;
      if Budget - Tell >= 15 then
      begin
        Pi_ := 2 * Min(I, 20);
        Qi := LaplaceDecode(FRd^, Cardinal(CELT_E_PROB[Row + Pi_]) shl 7,
          Integer(CELT_E_PROB[Row + Pi_ + 1]) shl 6);
      end
      else if Budget - Tell >= 2 then
      begin
        Qi := FRd^.Icdf(@SMALL_ENERGY_ICDF[0], 2);
        Qi := (Qi shr 1) xor (-(Qi and 1));
      end
      else if Budget - Tell >= 1 then
        Qi := -FRd^.BitLogp(1)
      else
        Qi := -1;
      Q := Qi;
      if FOldE[I + C * NB] < -9.0 then
        FOldE[I + C * NB] := -9.0;
      Tmp := Coef * FOldE[I + C * NB] + Prev[C] + Q;
      FOldE[I + C * NB] := Tmp;
      Prev[C] := Prev[C] + Q - Beta * Q;
    end;
end;

procedure TCeltDecoder.UnquantFine(AStart, AEnd: Integer; const AFine: array of Integer; AC: Integer);
var
  I, C, Q2: Integer;
begin
  for I := AStart to AEnd - 1 do
  begin
    if AFine[I] <= 0 then
      Continue;
    for C := 0 to AC - 1 do
    begin
      Q2 := Integer(FRd^.Bits(AFine[I]));
      FOldE[I + C * NB] := FOldE[I + C * NB] +
        ((Q2 + 0.5) * (1 shl (14 - AFine[I])) * (1.0 / 16384) - 0.5);
    end;
  end;
end;

procedure TCeltDecoder.UnquantFinalise(AStart, AEnd: Integer; const AFine, APrio: array of Integer;
  ABitsLeft, AC: Integer);
var
  I, Prio, C, Q2: Integer;
begin
  for Prio := 0 to 1 do
  begin
    I := AStart;
    while (I < AEnd) and (ABitsLeft >= AC) do
    begin
      if (AFine[I] < MAX_FINE_BITS) and (APrio[I] = Prio) then
        for C := 0 to AC - 1 do
        begin
          Q2 := Integer(FRd^.Bits(1));
          FOldE[I + C * NB] := FOldE[I + C * NB] +
            (Q2 - 0.5) * (1 shl (14 - AFine[I] - 1)) * (1.0 / 16384);
          Dec(ABitsLeft);
        end;
      Inc(I);
    end;
  end;
end;

procedure TCeltDecoder.TfDecode(AStart, AEnd: Integer; ATransient: Boolean; var ATf: array of Integer;
  ALM: Integer);
var
  I, Curr, TfSelect, TfChanged, Logp, Tr: Integer;
  Budget, Tell: Cardinal;
  Rsv: Boolean;
begin
  Budget := FRd^.Storage * 8;
  Tell := Cardinal(FRd^.Tell);
  if ATransient then Logp := 2 else Logp := 4;
  if ATransient then Tr := 1 else Tr := 0;
  Rsv := (ALM > 0) and (Tell + Cardinal(Logp) + 1 <= Budget);
  if Rsv then
    Dec(Budget);
  TfChanged := 0;
  Curr := 0;
  for I := AStart to AEnd - 1 do
  begin
    if Tell + Cardinal(Logp) <= Budget then
    begin
      Curr := Curr xor FRd^.BitLogp(Logp);
      Tell := Cardinal(FRd^.Tell);
      TfChanged := TfChanged or Curr;
    end;
    ATf[I] := Curr;
    if ATransient then Logp := 4 else Logp := 5;
  end;
  TfSelect := 0;
  if Rsv and (TF_SELECT[ALM][4 * Tr + 0 + TfChanged] <> TF_SELECT[ALM][4 * Tr + 2 + TfChanged]) then
    TfSelect := FRd^.BitLogp(1);
  for I := AStart to AEnd - 1 do
    ATf[I] := TF_SELECT[ALM][4 * Tr + 2 * TfSelect + ATf[I]];
end;

function TCeltDecoder.Allocate(AStart, AEnd: Integer; const AOffsets, ACap: array of Integer;
  ATrim: Integer; out AIntensity, ADual: Integer; ATotal: Integer; out ABalance: Integer;
  var APulses, AEBits, APrio: array of Integer; AC, ALM: Integer): Integer;
var
  Lo, Hi, Mid, J, Psum, Tmp, N, BitsJ, Bits1J, Bits2J: Integer;
  SkipStart, SkipRsv, IntensityRsv, DualRsv, AllocFloor, LogM, Stereo: Integer;
  Coded, Left, PerCoeff, Rem, BandWidth, BandBits, Balance, Excess, Bit: Integer;
  N0, Den, Offset, NClogN, ExtraFine, ExtraBits: Integer;
  Done: Boolean;
  Bits1, Bits2, Thresh, TrimOffset: array[0..NB - 1] of Integer;
begin
  if ATotal < 0 then
    ATotal := 0;
  SkipStart := AStart;
  if ATotal >= 1 shl BITRES then SkipRsv := 1 shl BITRES else SkipRsv := 0;
  Dec(ATotal, SkipRsv);
  IntensityRsv := 0;
  DualRsv := 0;
  if AC = 2 then
  begin
    IntensityRsv := LOG2_FRAC[AEnd - AStart];
    if IntensityRsv > ATotal then
      IntensityRsv := 0
    else
    begin
      Dec(ATotal, IntensityRsv);
      if ATotal >= 1 shl BITRES then DualRsv := 1 shl BITRES else DualRsv := 0;
      Dec(ATotal, DualRsv);
    end;
  end;
  FillChar(Bits1, SizeOf(Bits1), 0);
  FillChar(Bits2, SizeOf(Bits2), 0);
  FillChar(Thresh, SizeOf(Thresh), 0);
  FillChar(TrimOffset, SizeOf(TrimOffset), 0);
  for J := AStart to AEnd - 1 do
  begin
    N := EBANDS[J + 1] - EBANDS[J];
    Thresh[J] := Max(AC shl BITRES, ((3 * N) shl ALM shl BITRES) shr 4);
    TrimOffset[J] := Sar(AC * N * (ATrim - 5 - ALM) * (AEnd - J - 1) * (1 shl (ALM + BITRES)), 6);
    if (N shl ALM) = 1 then
      Dec(TrimOffset[J], AC shl BITRES);
  end;
  Lo := 1;
  Hi := ALLOC_VECTORS - 1;
  repeat
    Done := False;
    Psum := 0;
    Mid := (Lo + Hi) shr 1;
    for J := AEnd - 1 downto AStart do
    begin
      N := EBANDS[J + 1] - EBANDS[J];
      BitsJ := ((AC * N * CELT_BAND_ALLOC[Mid * NB + J]) shl ALM) shr 2;
      if BitsJ > 0 then
        BitsJ := Max(0, BitsJ + TrimOffset[J]);
      Inc(BitsJ, AOffsets[J]);
      if (BitsJ >= Thresh[J]) or Done then
      begin
        Done := True;
        Inc(Psum, Min(BitsJ, ACap[J]));
      end
      else if BitsJ >= AC shl BITRES then
        Inc(Psum, AC shl BITRES);
    end;
    if Psum > ATotal then
      Hi := Mid - 1
    else
      Lo := Mid + 1;
  until Lo > Hi;
  Hi := Lo;
  Dec(Lo);
  for J := AStart to AEnd - 1 do
  begin
    N := EBANDS[J + 1] - EBANDS[J];
    Bits1J := ((AC * N * CELT_BAND_ALLOC[Lo * NB + J]) shl ALM) shr 2;
    if Hi >= ALLOC_VECTORS then
      Bits2J := ACap[J]
    else
      Bits2J := ((AC * N * CELT_BAND_ALLOC[Hi * NB + J]) shl ALM) shr 2;
    if Bits1J > 0 then
      Bits1J := Max(0, Bits1J + TrimOffset[J]);
    if Bits2J > 0 then
      Bits2J := Max(0, Bits2J + TrimOffset[J]);
    if Lo > 0 then
      Inc(Bits1J, AOffsets[J]);
    Inc(Bits2J, AOffsets[J]);
    if AOffsets[J] > 0 then
      SkipStart := J;
    Bits2J := Max(0, Bits2J - Bits1J);
    Bits1[J] := Bits1J;
    Bits2[J] := Bits2J;
  end;

  { between the two rows of the table, in 64 steps }
  AllocFloor := AC shl BITRES;
  if AC > 1 then Stereo := 1 else Stereo := 0;
  LogM := ALM shl BITRES;
  Lo := 0;
  Hi := 1 shl ALLOC_STEPS;
  for J := 1 to ALLOC_STEPS do
  begin
    Mid := (Lo + Hi) shr 1;
    Psum := 0;
    Done := False;
    for N := AEnd - 1 downto AStart do
    begin
      Tmp := Bits1[N] + ((Mid * Bits2[N]) shr ALLOC_STEPS);
      if (Tmp >= Thresh[N]) or Done then
      begin
        Done := True;
        Inc(Psum, Min(Tmp, ACap[N]));
      end
      else if Tmp >= AllocFloor then
        Inc(Psum, AllocFloor);
    end;
    if Psum > ATotal then
      Hi := Mid
    else
      Lo := Mid;
  end;
  Psum := 0;
  Done := False;
  for J := AEnd - 1 downto AStart do
  begin
    Tmp := Bits1[J] + ((Lo * Bits2[J]) shr ALLOC_STEPS);
    if (Tmp < Thresh[J]) and not Done then
    begin
      if Tmp >= AllocFloor then
        Tmp := AllocFloor
      else
        Tmp := 0;
    end
    else
      Done := True;
    Tmp := Min(Tmp, ACap[J]);
    APulses[J] := Tmp;
    Inc(Psum, Tmp);
  end;

  { which bands at the top are left out }
  Coded := AEnd;
  while True do
  begin
    J := Coded - 1;
    if J <= SkipStart then
    begin
      Inc(ATotal, SkipRsv);
      Break;
    end;
    Left := ATotal - Psum;
    PerCoeff := Left div (EBANDS[Coded] - EBANDS[AStart]);
    Dec(Left, (EBANDS[Coded] - EBANDS[AStart]) * PerCoeff);
    Rem := Max(Left - (EBANDS[J] - EBANDS[AStart]), 0);
    BandWidth := EBANDS[Coded] - EBANDS[J];
    BandBits := APulses[J] + PerCoeff * BandWidth + Rem;
    if BandBits >= Max(Thresh[J], AllocFloor + (1 shl BITRES)) then
    begin
      if FRd^.BitLogp(1) <> 0 then
        Break;
      Inc(Psum, 1 shl BITRES);
      Dec(BandBits, 1 shl BITRES);
    end;
    Dec(Psum, APulses[J] + IntensityRsv);
    if IntensityRsv > 0 then
      IntensityRsv := LOG2_FRAC[J - AStart];
    Inc(Psum, IntensityRsv);
    if BandBits >= AllocFloor then
    begin
      Inc(Psum, AllocFloor);
      APulses[J] := AllocFloor;
    end
    else
      APulses[J] := 0;
    Dec(Coded);
  end;

  if IntensityRsv > 0 then
    AIntensity := AStart + Integer(FRd^.UInt(Cardinal(Coded + 1 - AStart)))
  else
    AIntensity := 0;
  if AIntensity <= AStart then
  begin
    Inc(ATotal, DualRsv);
    DualRsv := 0;
  end;
  if DualRsv > 0 then
    ADual := FRd^.BitLogp(1)
  else
    ADual := 0;

  Left := ATotal - Psum;
  PerCoeff := Left div (EBANDS[Coded] - EBANDS[AStart]);
  Dec(Left, (EBANDS[Coded] - EBANDS[AStart]) * PerCoeff);
  for J := AStart to Coded - 1 do
    Inc(APulses[J], PerCoeff * (EBANDS[J + 1] - EBANDS[J]));
  for J := AStart to Coded - 1 do
  begin
    Tmp := Min(Left, EBANDS[J + 1] - EBANDS[J]);
    Inc(APulses[J], Tmp);
    Dec(Left, Tmp);
  end;

  { what of each band's bits goes to the fine energy }
  Balance := 0;
  for J := AStart to Coded - 1 do
  begin
    N0 := EBANDS[J + 1] - EBANDS[J];
    N := N0 shl ALM;
    Bit := APulses[J] + Balance;
    if N > 1 then
    begin
      Excess := Max(Bit - ACap[J], 0);
      APulses[J] := Bit - Excess;
      Den := AC * N;
      if (AC = 2) and (N > 2) and (ADual = 0) and (J < AIntensity) then
        Inc(Den);
      NClogN := Den * (CELT_LOGN[J] + LogM);
      Offset := (NClogN shr 1) - Den * FINE_OFFSET;
      if N = 2 then
        Inc(Offset, (Den shl BITRES) shr 2);
      if APulses[J] + Offset < (Den * 2) shl BITRES then
        Inc(Offset, NClogN shr 2)
      else if APulses[J] + Offset < (Den * 3) shl BITRES then
        Inc(Offset, NClogN shr 3);
      AEBits[J] := Max(0, APulses[J] + Offset + (Den shl (BITRES - 1)));
      AEBits[J] := (AEBits[J] div Den) shr BITRES;
      if AC * AEBits[J] > (APulses[J] shr BITRES) then
        AEBits[J] := (APulses[J] shr Stereo) shr BITRES;
      AEBits[J] := Min(AEBits[J], MAX_FINE_BITS);
      if AEBits[J] * (Den shl BITRES) >= APulses[J] + Offset then
        APrio[J] := 1
      else
        APrio[J] := 0;
      Dec(APulses[J], (AC * AEBits[J]) shl BITRES);
    end
    else
    begin
      Excess := Max(0, Bit - (AC shl BITRES));
      APulses[J] := Bit - Excess;
      AEBits[J] := 0;
      APrio[J] := 1;
    end;
    if Excess > 0 then
    begin
      ExtraFine := Min(Excess shr (Stereo + BITRES), MAX_FINE_BITS - AEBits[J]);
      Inc(AEBits[J], ExtraFine);
      ExtraBits := (ExtraFine * AC) shl BITRES;
      if ExtraBits >= Excess - Balance then
        APrio[J] := 1
      else
        APrio[J] := 0;
      Dec(Excess, ExtraBits);
    end;
    Balance := Excess;
  end;
  ABalance := Balance;
  for J := Coded to AEnd - 1 do
  begin
    AEBits[J] := (APulses[J] shr Stereo) shr BITRES;
    APulses[J] := 0;
    if AEBits[J] < 1 then
      APrio[J] := 1
    else
      APrio[J] := 0;
  end;
  Result := Coded;
end;

function TCeltDecoder.Unquant(X: PCeltVec; N, K, ASpread, B: Integer; AGain: Double): Cardinal;
var
  IY: array[0..MAX_BAND - 1] of Integer;
  I, J, N0, Ryy: Integer;
  Tmp: Integer;
  G: Double;
begin
  {$push}{$R-}{$Q-}
  Ryy := Cwrsi(N, K, FRd^.UInt(Cardinal(PvqU(N, K) + PvqU(N, K + 1))), @IY[0]);
  {$pop}
  G := AGain / Sqrt(Ryy);
  for I := 0 to N - 1 do
    X^[I] := G * IY[I];
  ExpRotation(X, N, B, K, ASpread);
  if B <= 1 then
    Exit(1);
  N0 := N div B;
  Result := 0;
  for I := 0 to B - 1 do
  begin
    Tmp := 0;
    for J := 0 to N0 - 1 do
      Tmp := Tmp or IY[I * N0 + J];
    if Tmp <> 0 then
      Result := Result or (Cardinal(1) shl I);
  end;
end;

procedure TCeltDecoder.ComputeTheta(N: Integer; var B_: Integer; ABlocks, ABlocks0, ALM: Integer;
  AStereo: Boolean; var AFill: Integer;
  out AInv: Boolean; out AMid, ASide, ADelta, ATheta, AQalloc: Integer);
var
  Qn, PulseCap, Offset, X, X0, Ft, Fs, Fl, Fm, P0: Integer;
  Tell: Cardinal;
begin
  ATheta := 0;
  AInv := False;
  PulseCap := CELT_LOGN[FBand] + ALM * (1 shl BITRES);
  if AStereo and (N = 2) then
    Offset := (PulseCap shr 1) - QTHETA_OFFSET_TWOPHASE
  else
    Offset := (PulseCap shr 1) - QTHETA_OFFSET;
  Qn := ComputeQn(N, B_, Offset, PulseCap, AStereo);
  if AStereo and (FBand >= FIntensity) then
    Qn := 1;
  Tell := FRd^.TellFrac;
  if Qn <> 1 then
  begin
    if AStereo and (N > 2) then
    begin
      P0 := 3;
      X0 := Qn div 2;
      Ft := P0 * (X0 + 1) + X0;
      Fs := Integer(FRd^.Decode(Cardinal(Ft)));
      if Fs < (X0 + 1) * P0 then
        X := Fs div P0
      else
        X := X0 + 1 + (Fs - (X0 + 1) * P0);
      if X <= X0 then
        FRd^.Update(Cardinal(P0 * X), Cardinal(P0 * (X + 1)), Cardinal(Ft))
      else
        FRd^.Update(Cardinal((X - 1 - X0) + (X0 + 1) * P0), Cardinal((X - X0) + (X0 + 1) * P0),
          Cardinal(Ft));
      ATheta := X;
    end
    else if (ABlocks0 > 1) or AStereo then
      ATheta := Integer(FRd^.UInt(Cardinal(Qn + 1)))
    else
    begin
      Ft := ((Qn shr 1) + 1) * ((Qn shr 1) + 1);
      Fm := Integer(FRd^.Decode(Cardinal(Ft)));
      if Fm < (((Qn shr 1) * ((Qn shr 1) + 1)) shr 1) then
      begin
        ATheta := Integer((ISqrt32(Cardinal(8 * Fm + 1)) - 1) shr 1);
        Fs := ATheta + 1;
        Fl := (ATheta * (ATheta + 1)) shr 1;
      end
      else
      begin
        ATheta := (2 * (Qn + 1) - Integer(ISqrt32(Cardinal(8 * (Ft - Fm - 1) + 1)))) shr 1;
        Fs := Qn + 1 - ATheta;
        Fl := Ft - (((Qn + 1 - ATheta) * (Qn + 2 - ATheta)) shr 1);
      end;
      FRd^.Update(Cardinal(Fl), Cardinal(Fl + Fs), Cardinal(Ft));
    end;
    ATheta := (ATheta * 16384) div Qn;
  end
  else if AStereo then
  begin
    if (B_ > 2 shl BITRES) and (FRemaining > 2 shl BITRES) then
      AInv := FRd^.BitLogp(2) <> 0
    else
      AInv := False;
    if FDisableInv then
      AInv := False;
    ATheta := 0;
  end;
  AQalloc := Integer(FRd^.TellFrac - Tell);
  Dec(B_, AQalloc);

  if ATheta = 0 then
  begin
    AMid := 32767;
    ASide := 0;
    AFill := AFill and ((1 shl ABlocks) - 1);
    ADelta := -16384;
  end
  else if ATheta = 16384 then
  begin
    AMid := 0;
    ASide := 32767;
    AFill := AFill and (((1 shl ABlocks) - 1) shl ABlocks);
    ADelta := 16384;
  end
  else
  begin
    AMid := BitexactCos(ATheta);
    ASide := BitexactCos(16384 - ATheta);
    ADelta := FracMul16((N - 1) shl 7, BitexactLog2Tan(ASide, AMid));
  end;
end;

function TCeltDecoder.QuantBandN1(X, Y, ALowOut: PCeltVec): Cardinal;
var
  Sign: Integer;
begin
  Sign := 0;
  if FRemaining >= 1 shl BITRES then
  begin
    Sign := Integer(FRd^.Bits(1));
    Dec(FRemaining, 1 shl BITRES);
  end;
  if Sign <> 0 then X^[0] := -1.0 else X^[0] := 1.0;
  if Y <> nil then
  begin
    Sign := 0;
    if FRemaining >= 1 shl BITRES then
    begin
      Sign := Integer(FRd^.Bits(1));
      Dec(FRemaining, 1 shl BITRES);
    end;
    if Sign <> 0 then Y^[0] := -1.0 else Y^[0] := 1.0;
  end;
  if ALowOut <> nil then
    ALowOut^[0] := X^[0];
  Result := 1;
end;

function TCeltDecoder.QuantPartition(X: PCeltVec; N, ABits, ABlocks: Integer; ALow: PCeltVec;
  ALM: Integer; AGain: Double; AFill: Integer): Cardinal;
var
  Base, Q, CurrBits, IMid, ISide, B0, MBits, SBits, Delta, ITheta, Qalloc, Rebalance, K, J: Integer;
  Mid, Side, Tmp: Double;
  Y, NextLow2: PCeltVec;
  Inv: Boolean;
  CmMask: Cardinal;
begin
  Result := 0;
  B0 := ABlocks;
  Base := CELT_CACHE_INDEX[(ALM + 1) * NB + FBand];
  if (ALM <> -1) and (ABits > CELT_CACHE_BITS[Base + CELT_CACHE_BITS[Base]] + 12) and (N > 2) then
  begin
    { the band is too large for one vector: two halves and the angle between them }
    N := N shr 1;
    Y := PCeltVec(@X^[N]);
    Dec(ALM);
    if ABlocks = 1 then
      AFill := (AFill and 1) or (AFill shl 1);
    ABlocks := (ABlocks + 1) shr 1;
    ComputeTheta(N, ABits, ABlocks, B0, ALM, False, AFill, Inv, IMid, ISide, Delta, ITheta, Qalloc);
    Mid := (1.0 / 32768) * IMid;
    Side := (1.0 / 32768) * ISide;
    if (B0 > 1) and ((ITheta and $3FFF) <> 0) then
    begin
      if ITheta > 8192 then
        Dec(Delta, Sar(Delta, 4 - ALM))
      else
        Delta := Min(0, Delta + ((N shl BITRES) shr (5 - ALM)));
    end;
    MBits := Max(0, Min(ABits, (ABits - Delta) div 2));
    SBits := ABits - MBits;
    Dec(FRemaining, Qalloc);
    NextLow2 := nil;
    if ALow <> nil then
      NextLow2 := PCeltVec(@ALow^[N]);
    Rebalance := FRemaining;
    if MBits >= SBits then
    begin
      Result := QuantPartition(X, N, MBits, ABlocks, ALow, ALM, AGain * Mid, AFill);
      Rebalance := MBits - (Rebalance - FRemaining);
      if (Rebalance > 3 shl BITRES) and (ITheta <> 0) then
        Inc(SBits, Rebalance - (3 shl BITRES));
      Result := Result or (QuantPartition(Y, N, SBits, ABlocks, NextLow2, ALM, AGain * Side,
        AFill shr ABlocks) shl (B0 shr 1));
    end
    else
    begin
      Result := QuantPartition(Y, N, SBits, ABlocks, NextLow2, ALM, AGain * Side,
        AFill shr ABlocks) shl (B0 shr 1);
      Rebalance := SBits - (Rebalance - FRemaining);
      if (Rebalance > 3 shl BITRES) and (ITheta <> 16384) then
        Inc(MBits, Rebalance - (3 shl BITRES));
      Result := Result or QuantPartition(X, N, MBits, ABlocks, ALow, ALM, AGain * Mid, AFill);
    end;
  end
  else
  begin
    Q := Bits2Pulses(FBand, ALM, ABits);
    CurrBits := Pulses2Bits(FBand, ALM, Q);
    Dec(FRemaining, CurrBits);
    while (FRemaining < 0) and (Q > 0) do
    begin
      Inc(FRemaining, CurrBits);
      Dec(Q);
      CurrBits := Pulses2Bits(FBand, ALM, Q);
      Dec(FRemaining, CurrBits);
    end;
    if Q <> 0 then
    begin
      K := GetPulses(Q);
      Result := Unquant(X, N, K, FSpread, ABlocks, AGain);
    end
    else
    begin
      { no pulses: nothing, noise, or the band below }
      CmMask := (Cardinal(1) shl ABlocks) - 1;
      AFill := AFill and Integer(CmMask);
      if AFill = 0 then
        FillChar(X^[0], N * SizeOf(Double), 0)
      else
      begin
        {$push}{$R-}{$Q-}
        if ALow = nil then
        begin
          for J := 0 to N - 1 do
          begin
            FSeed := LcgRand(FSeed);
            X^[J] := SarLongint(Integer(FSeed), 20);
          end;
          Result := CmMask;
        end
        else
        begin
          for J := 0 to N - 1 do
          begin
            FSeed := LcgRand(FSeed);
            Tmp := 1.0 / 256;
            if (FSeed and $8000) = 0 then
              Tmp := -Tmp;
            X^[J] := ALow^[J] + Tmp;
          end;
          Result := Cardinal(AFill);
        end;
        {$pop}
        Renormalise(X, N, AGain);
      end;
    end;
  end;
end;

function TCeltDecoder.QuantBand(X: PCeltVec; N, ABits, ABlocks: Integer; ALow: PCeltVec; ALM: Integer;
  ALowOut: PCeltVec; AGain: Double; AScratch: PCeltVec; AFill: Integer): Cardinal;
const
  BIT_INTERLEAVE: array[0..15] of Byte = (0, 1, 1, 1, 2, 3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3);
  BIT_DEINTERLEAVE: array[0..15] of Byte = ($00, $03, $0C, $0F, $30, $33, $3C, $3F, $C0, $C3, $CC, $CF,
    $F0, $F3, $FC, $FF);
var
  N0, NB_, NB0, B0, TimeDivide, Recombine, K, J, TfChange: Integer;
  LongBlocks: Boolean;
  Nrm: Double;
begin
  N0 := N;
  B0 := ABlocks;
  TimeDivide := 0;
  Recombine := 0;
  TfChange := FTfChange;
  LongBlocks := B0 = 1;
  NB_ := N div ABlocks;
  if N = 1 then
    Exit(QuantBandN1(X, nil, ALowOut));
  if TfChange > 0 then
    Recombine := TfChange;
  if (AScratch <> nil) and (ALow <> nil) and
    ((Recombine <> 0) or (((NB_ and 1) = 0) and (TfChange < 0)) or (B0 > 1)) then
  begin
    Move(ALow^[0], AScratch^[0], N * SizeOf(Double));
    ALow := AScratch;
  end;
  for K := 0 to Recombine - 1 do
  begin
    if ALow <> nil then
      Haar1(ALow, N shr K, 1 shl K);
    AFill := BIT_INTERLEAVE[AFill and $F] or (BIT_INTERLEAVE[(AFill shr 4) and $F] shl 2);
  end;
  ABlocks := ABlocks shr Recombine;
  NB_ := NB_ shl Recombine;
  while ((NB_ and 1) = 0) and (TfChange < 0) do
  begin
    if ALow <> nil then
      Haar1(ALow, NB_, ABlocks);
    AFill := AFill or (AFill shl ABlocks);
    ABlocks := ABlocks shl 1;
    NB_ := NB_ shr 1;
    Inc(TimeDivide);
    Inc(TfChange);
  end;
  B0 := ABlocks;
  NB0 := NB_;
  if (B0 > 1) and (ALow <> nil) then
    DeinterleaveHadamard(ALow, NB_ shr Recombine, B0 shl Recombine, LongBlocks);

  Result := QuantPartition(X, N, ABits, ABlocks, ALow, ALM, AGain, AFill);

  if B0 > 1 then
    InterleaveHadamard(X, NB_ shr Recombine, B0 shl Recombine, LongBlocks);
  NB_ := NB0;
  ABlocks := B0;
  for K := 0 to TimeDivide - 1 do
  begin
    ABlocks := ABlocks shr 1;
    NB_ := NB_ shl 1;
    Result := Result or (Result shr ABlocks);
    Haar1(X, NB_, ABlocks);
  end;
  for K := 0 to Recombine - 1 do
  begin
    Result := BIT_DEINTERLEAVE[Result and $F];
    Haar1(X, N0 shr K, 1 shl K);
  end;
  ABlocks := ABlocks shl Recombine;
  if ALowOut <> nil then
  begin
    Nrm := Sqrt(N0);
    for J := 0 to N0 - 1 do
      ALowOut^[J] := Nrm * X^[J];
  end;
  Result := Result and ((Cardinal(1) shl ABlocks) - 1);
end;

function TCeltDecoder.QuantBandStereo(X, Y: PCeltVec; N, ABits, ABlocks: Integer; ALow: PCeltVec;
  ALM: Integer; ALowOut, AScratch: PCeltVec; AFill: Integer): Cardinal;
var
  IMid, ISide, MBits, SBits, Delta, ITheta, Qalloc, OrigFill, Sign, Rebalance, J: Integer;
  Mid, Side, Tmp: Double;
  Inv, Swap: Boolean;
  X2, Y2: PCeltVec;
begin
  if N = 1 then
    Exit(QuantBandN1(X, Y, ALowOut));
  OrigFill := AFill;
  ComputeTheta(N, ABits, ABlocks, ABlocks, ALM, True, AFill, Inv, IMid, ISide, Delta, ITheta, Qalloc);
  Mid := (1.0 / 32768) * IMid;
  Side := (1.0 / 32768) * ISide;
  if N = 2 then
  begin
    MBits := ABits;
    SBits := 0;
    if (ITheta <> 0) and (ITheta <> 16384) then
      SBits := 1 shl BITRES;
    Dec(MBits, SBits);
    Swap := ITheta > 8192;
    Dec(FRemaining, Qalloc + SBits);
    if Swap then
    begin
      X2 := Y;
      Y2 := X;
    end
    else
    begin
      X2 := X;
      Y2 := Y;
    end;
    Sign := 0;
    if SBits <> 0 then
      Sign := Integer(FRd^.Bits(1));
    Sign := 1 - 2 * Sign;
    Result := QuantBand(X2, N, MBits, ABlocks, ALow, ALM, ALowOut, 1.0, AScratch, OrigFill);
    Y2^[0] := -Sign * X2^[1];
    Y2^[1] := Sign * X2^[0];
    X^[0] := Mid * X^[0];
    X^[1] := Mid * X^[1];
    Y^[0] := Side * Y^[0];
    Y^[1] := Side * Y^[1];
    Tmp := X^[0];
    X^[0] := Tmp - Y^[0];
    Y^[0] := Tmp + Y^[0];
    Tmp := X^[1];
    X^[1] := Tmp - Y^[1];
    Y^[1] := Tmp + Y^[1];
  end
  else
  begin
    MBits := Max(0, Min(ABits, (ABits - Delta) div 2));
    SBits := ABits - MBits;
    Dec(FRemaining, Qalloc);
    Rebalance := FRemaining;
    if MBits >= SBits then
    begin
      Result := QuantBand(X, N, MBits, ABlocks, ALow, ALM, ALowOut, 1.0, AScratch, AFill);
      Rebalance := MBits - (Rebalance - FRemaining);
      if (Rebalance > 3 shl BITRES) and (ITheta <> 0) then
        Inc(SBits, Rebalance - (3 shl BITRES));
      Result := Result or QuantBand(Y, N, SBits, ABlocks, nil, ALM, nil, Side, nil, AFill shr ABlocks);
    end
    else
    begin
      Result := QuantBand(Y, N, SBits, ABlocks, nil, ALM, nil, Side, nil, AFill shr ABlocks);
      Rebalance := SBits - (Rebalance - FRemaining);
      if (Rebalance > 3 shl BITRES) and (ITheta <> 16384) then
        Inc(MBits, Rebalance - (3 shl BITRES));
      Result := Result or QuantBand(X, N, MBits, ABlocks, ALow, ALM, ALowOut, 1.0, AScratch, AFill);
    end;
    StereoMerge(X, Y, Mid, N);
  end;
  if Inv then
    for J := 0 to N - 1 do
      Y^[J] := -Y^[J];
end;

procedure TCeltDecoder.QuantAllBands(AStart, AEnd: Integer; X, Y: PCeltVec;
  const APulses: array of Integer; AShort: Boolean; ASpread: Integer; ADual: Boolean;
  AIntensity: Integer; const ATf: array of Integer; ATotalBits, ABalance, ALM, ACoded: Integer);
var
  I, J, M, B, N, C, LowOffset, NormOffset, Tell, Bits, CurrBalance, EffLow: Integer;
  FoldStart, FoldEnd, FoldI, N1, N2: Integer;
  UpdateLow, Last: Boolean;
  XCm, YCm: Cardinal;
  XB, YB, Scratch, Low, Low2, LowOut, LowOut2: PCeltVec;
begin
  M := 1 shl ALM;
  if AShort then B := M else B := 1;
  if Y <> nil then C := 2 else C := 1;
  NormOffset := M * EBANDS[AStart];
  LowOffset := 0;
  UpdateLow := True;
  FIntensity := AIntensity;
  FSpread := ASpread;
  for I := AStart to AEnd - 1 do
  begin
    FBand := I;
    Last := I = AEnd - 1;
    XB := PCeltVec(@X^[M * EBANDS[I]]);
    if Y <> nil then
      YB := PCeltVec(@Y^[M * EBANDS[I]])
    else
      YB := nil;
    N := M * EBANDS[I + 1] - M * EBANDS[I];
    Tell := Integer(FRd^.TellFrac);
    if I <> AStart then
      Dec(ABalance, Tell);
    FRemaining := ATotalBits - Tell - 1;
    if I <= ACoded - 1 then
    begin
      CurrBalance := ABalance div Min(3, ACoded - I);
      Bits := Max(0, Min(16383, Min(FRemaining + 1, APulses[I] + CurrBalance)));
    end
    else
      Bits := 0;
    if ((M * EBANDS[I] - N >= M * EBANDS[AStart]) or (I = AStart + 1)) and
      (UpdateLow or (LowOffset = 0)) then
      LowOffset := I;
    if I = AStart + 1 then
    begin
      { the second band of a frame that begins above the speech codec folds
        from the first one twice }
      N1 := M * (EBANDS[AStart + 1] - EBANDS[AStart]);
      N2 := M * (EBANDS[AStart + 2] - EBANDS[AStart + 1]);
      if N2 > N1 then
      begin
        Move(FNorm[2 * N1 - N2], FNorm[N1], (N2 - N1) * SizeOf(Double));
        if ADual then
          Move(FNorm2[2 * N1 - N2], FNorm2[N1], (N2 - N1) * SizeOf(Double));
      end;
    end;
    FTfChange := ATf[I];
    Scratch := PCeltVec(@FScratch[0]);
    if Last then
      Scratch := nil;

    EffLow := -1;
    if (LowOffset <> 0) and ((ASpread <> SPREAD_AGGRESSIVE) or (B > 1) or (FTfChange < 0)) then
    begin
      EffLow := Max(0, M * EBANDS[LowOffset] - NormOffset - N);
      FoldStart := LowOffset;
      repeat
        Dec(FoldStart);
      until M * EBANDS[FoldStart] <= EffLow + NormOffset;
      FoldEnd := LowOffset - 1;
      repeat
        Inc(FoldEnd);
      until not ((FoldEnd < I) and (M * EBANDS[FoldEnd] < EffLow + NormOffset + N));
      XCm := 0;
      YCm := 0;
      FoldI := FoldStart;
      repeat
        XCm := XCm or FCollapse[FoldI * C + 0];
        YCm := YCm or FCollapse[FoldI * C + C - 1];
        Inc(FoldI);
      until FoldI >= FoldEnd;
    end
    else
    begin
      XCm := (Cardinal(1) shl B) - 1;
      YCm := XCm;
    end;

    if ADual and (I = AIntensity) then
    begin
      ADual := False;
      for J := 0 to M * EBANDS[I] - NormOffset - 1 do
        FNorm[J] := 0.5 * (FNorm[J] + FNorm2[J]);
    end;

    Low := nil;
    Low2 := nil;
    if EffLow <> -1 then
    begin
      Low := PCeltVec(@FNorm[EffLow]);
      Low2 := PCeltVec(@FNorm2[EffLow]);
    end;
    LowOut := nil;
    LowOut2 := nil;
    if not Last then
    begin
      LowOut := PCeltVec(@FNorm[M * EBANDS[I] - NormOffset]);
      LowOut2 := PCeltVec(@FNorm2[M * EBANDS[I] - NormOffset]);
    end;

    if ADual then
    begin
      XCm := QuantBand(XB, N, Bits div 2, B, Low, ALM, LowOut, 1.0, Scratch, Integer(XCm));
      YCm := QuantBand(YB, N, Bits div 2, B, Low2, ALM, LowOut2, 1.0, Scratch, Integer(YCm));
    end
    else
    begin
      if YB <> nil then
        XCm := QuantBandStereo(XB, YB, N, Bits, B, Low, ALM, LowOut, Scratch, Integer(XCm or YCm))
      else
        XCm := QuantBand(XB, N, Bits, B, Low, ALM, LowOut, 1.0, Scratch, Integer(XCm or YCm));
      YCm := XCm;
    end;
    FCollapse[I * C + 0] := Byte(XCm);
    FCollapse[I * C + C - 1] := Byte(YCm);
    Inc(ABalance, APulses[I] + Tell);
    UpdateLow := Bits > (N shl BITRES);
  end;
end;

procedure TCeltDecoder.AntiCollapse(X: PCeltVec; ALM, AC, ASize, AStart, AEnd: Integer;
  const APulses: array of Integer; ASeed: Cardinal);
var
  C, I, J, K, N0, Depth: Integer;
  Thresh, Sqrt1, Prev1, Prev2, Ediff, R: Double;
  XB: PCeltVec;
  Renorm: Boolean;
begin
  for I := AStart to AEnd - 1 do
  begin
    N0 := EBANDS[I + 1] - EBANDS[I];
    Depth := ((1 + APulses[I]) div N0) shr ALM;
    Thresh := 0.5 * Power(2.0, -0.125 * Depth);
    Sqrt1 := 1.0 / Sqrt(N0 shl ALM);
    for C := 0 to AC - 1 do
    begin
      Prev1 := FLogE[C * NB + I];
      Prev2 := FLogE2[C * NB + I];
      if AC = 1 then
      begin
        Prev1 := Max(Prev1, FLogE[NB + I]);
        Prev2 := Max(Prev2, FLogE2[NB + I]);
      end;
      Ediff := FOldE[C * NB + I] - Min(Prev1, Prev2);
      if Ediff < 0 then
        Ediff := 0;
      R := 2.0 * Power(2.0, -Ediff);
      if ALM = 3 then
        R := R * 1.41421356;
      R := Min(Thresh, R);
      R := R * Sqrt1;
      XB := PCeltVec(@X^[C * ASize + (EBANDS[I] shl ALM)]);
      Renorm := False;
      for K := 0 to (1 shl ALM) - 1 do
        if (FCollapse[I * AC + C] and (1 shl K)) = 0 then
        begin
          {$push}{$R-}{$Q-}
          for J := 0 to N0 - 1 do
          begin
            ASeed := LcgRand(ASeed);
            if (ASeed and $8000) <> 0 then
              XB^[(J shl ALM) + K] := R
            else
              XB^[(J shl ALM) + K] := -R;
          end;
          {$pop}
          Renorm := True;
        end;
      if Renorm then
        Renormalise(XB, N0 shl ALM, 1.0);
    end;
  end;
end;

procedure TCeltDecoder.Denormalise(X: PCeltVec; AFreq: PCeltVec; AEnergy: PDouble;
  AStart, AEnd, AM: Integer; ASilence: Boolean);
var
  I, J, N, Bound: Integer;
  G, Lg: Double;
begin
  N := AM * CELT_SHORT;
  Bound := AM * EBANDS[AEnd];
  if ASilence then
  begin
    Bound := 0;
    AStart := 0;
    AEnd := 0;
  end;
  for I := 0 to AM * EBANDS[AStart] - 1 do
    AFreq^[I] := 0;
  for I := AStart to AEnd - 1 do
  begin
    Lg := AEnergy[I] + E_MEANS[I];
    if Lg > 32.0 then
      Lg := 32.0;
    G := Power(2.0, Lg);
    for J := AM * EBANDS[I] to AM * EBANDS[I + 1] - 1 do
      AFreq^[J] := X^[J] * G;
  end;
  for I := Bound to N - 1 do
    AFreq^[I] := 0;
end;

{ The transform of AN points (a divisor of 480 made of 2, 3 and 5), from
  every AStride-th value of AIn }
procedure TCeltDecoder.Fft(AN, AStride: Integer; AIn, AOut: PCeltCplxVec);
var
  P, M, K, R, Q, Step, Idx: Integer;
  T: array[0..4] of TCeltCplx;
  Acc, V, W: TCeltCplx;
begin
  if AN = 1 then
  begin
    AOut^[0] := AIn^[0];
    Exit;
  end;
  if AN mod 2 = 0 then P := 2
  else if AN mod 3 = 0 then P := 3
  else P := 5;
  M := AN div P;
  for R := 0 to P - 1 do
    Fft(M, AStride * P, PCeltCplxVec(@AIn^[R * AStride]), PCeltCplxVec(@AOut^[R * M]));
  Step := 480 div AN;
  for K := 0 to M - 1 do
  begin
    T[0] := AOut^[K];
    for R := 1 to P - 1 do
    begin
      V := AOut^[R * M + K];
      W := FTw[((R * K) mod AN) * Step];
      T[R].Re := V.Re * W.Re - V.Im * W.Im;
      T[R].Im := V.Re * W.Im + V.Im * W.Re;
    end;
    for Q := 0 to P - 1 do
    begin
      Acc := T[0];
      for R := 1 to P - 1 do
      begin
        Idx := ((R * Q * M) mod AN) * Step;
        W := FTw[Idx];
        Acc.Re := Acc.Re + T[R].Re * W.Re - T[R].Im * W.Im;
        Acc.Im := Acc.Im + T[R].Re * W.Im + T[R].Im * W.Re;
      end;
      AOut^[Q * M + K] := Acc;
    end;
  end;
end;

{ The inverse transform of one block: every AStride-th value of AIn, into
  AOut, whose first CELT_OVERLAP values hold the end of the block before }
procedure TCeltDecoder.ImdctBlock(AIn: PCeltVec; AOut: PCeltVec; AShift, AStride: Integer);
var
  I, N, N2, N4, Half: Integer;
  Trig: PDouble;
  Xp1, Xp2, Yr, Yi, Re, Im, T0, T1, X1, X2: Double;
  A, B: Integer;
begin
  N := (2 * CELT_MAX_FRAME) shr AShift;
  N2 := N shr 1;
  N4 := N shr 2;
  Trig := @FTrig[AShift][0];
  Half := CELT_OVERLAP shr 1;
  for I := 0 to N4 - 1 do
  begin
    Xp1 := AIn^[2 * I * AStride];
    Xp2 := AIn^[AStride * (N2 - 1) - 2 * I * AStride];
    Yr := Xp2 * Trig[I] + Xp1 * Trig[N4 + I];
    Yi := Xp1 * Trig[I] - Xp2 * Trig[N4 + I];
    FZ[I].Re := Yi;
    FZ[I].Im := Yr;
  end;
  Fft(N4, 1, @FZ, @FZOut);
  for I := 0 to N4 - 1 do
  begin
    AOut^[Half + 2 * I] := FZOut[I].Re;
    AOut^[Half + 2 * I + 1] := FZOut[I].Im;
  end;
  A := Half;
  B := Half + N2 - 2;
  for I := 0 to ((N4 + 1) shr 1) - 1 do
  begin
    Re := AOut^[A + 1];
    Im := AOut^[A];
    T0 := Trig[I];
    T1 := Trig[N4 + I];
    Yr := Re * T0 + Im * T1;
    Yi := Re * T1 - Im * T0;
    Re := AOut^[B + 1];
    Im := AOut^[B];
    AOut^[A] := Yr;
    AOut^[B + 1] := Yi;
    T0 := Trig[N4 - I - 1];
    T1 := Trig[N2 - I - 1];
    Yr := Re * T0 + Im * T1;
    Yi := Re * T1 - Im * T0;
    AOut^[B] := Yr;
    AOut^[A + 1] := Yi;
    Inc(A, 2);
    Dec(B, 2);
  end;
  for I := 0 to Half - 1 do
  begin
    X1 := AOut^[CELT_OVERLAP - 1 - I];
    X2 := AOut^[I];
    AOut^[I] := FWindow[CELT_OVERLAP - 1 - I] * X2 - FWindow[I] * X1;
    AOut^[CELT_OVERLAP - 1 - I] := FWindow[I] * X2 + FWindow[CELT_OVERLAP - 1 - I] * X1;
  end;
end;

procedure TCeltDecoder.Synthesis(AC, ACC: Integer; ATransient: Boolean; ALM: Integer; ASilence: Boolean;
  AStart, AEnd: Integer);
var
  C, I, B, M, N, Blocks, NBlock, Shift: Integer;
  Out0: PCeltVec;
begin
  M := 1 shl ALM;
  N := CELT_SHORT shl ALM;
  if ATransient then
  begin
    Blocks := M;
    NBlock := CELT_SHORT;
    Shift := MAX_LM;
  end
  else
  begin
    Blocks := 1;
    NBlock := CELT_SHORT shl ALM;
    Shift := MAX_LM - ALM;
  end;
  if (ACC = 2) and (AC = 1) then
  begin
    Denormalise(@FX, @FFreq, @FOldE[0], AStart, AEnd, M, ASilence);
    for C := 0 to 1 do
    begin
      Out0 := PCeltVec(@Mem(C)^[CELT_HISTORY - N]);
      for B := 0 to Blocks - 1 do
        ImdctBlock(PCeltVec(@FFreq[B]), PCeltVec(@Out0^[NBlock * B]), Shift, Blocks);
    end;
  end
  else if (ACC = 1) and (AC = 2) then
  begin
    Denormalise(@FX, @FFreq, @FOldE[0], AStart, AEnd, M, ASilence);
    Denormalise(PCeltVec(@FX[N]), @FFreq2, @FOldE[NB], AStart, AEnd, M, ASilence);
    for I := 0 to N - 1 do
      FFreq[I] := 0.5 * FFreq[I] + 0.5 * FFreq2[I];
    Out0 := PCeltVec(@Mem(0)^[CELT_HISTORY - N]);
    for B := 0 to Blocks - 1 do
      ImdctBlock(PCeltVec(@FFreq[B]), PCeltVec(@Out0^[NBlock * B]), Shift, Blocks);
  end
  else
    for C := 0 to ACC - 1 do
    begin
      Denormalise(PCeltVec(@FX[C * N]), @FFreq, @FOldE[C * NB], AStart, AEnd, M, ASilence);
      Out0 := PCeltVec(@Mem(C)^[CELT_HISTORY - N]);
      for B := 0 to Blocks - 1 do
        ImdctBlock(PCeltVec(@FFreq[B]), PCeltVec(@Out0^[NBlock * B]), Shift, Blocks);
    end;
end;

{ The comb filter over N values of ABuf from AAt on: from the period T0 with
  the gain G0 to T1 with G1 across the first AOverlap values }
procedure TCeltDecoder.CombFilter(ABuf: PCeltHistory; AAt, T0, T1, N: Integer; G0, G1: Double;
  ATap0, ATap1, AOverlap: Integer);
var
  I, P: Integer;
  G00, G01, G02, G10, G11, G12, X0, X1, X2, X3, X4, F: Double;
begin
  if (G0 = 0) and (G1 = 0) then
    Exit;
  T0 := Max(T0, COMB_MINPERIOD);
  T1 := Max(T1, COMB_MINPERIOD);
  G00 := G0 * COMB_GAINS[ATap0][0];
  G01 := G0 * COMB_GAINS[ATap0][1];
  G02 := G0 * COMB_GAINS[ATap0][2];
  G10 := G1 * COMB_GAINS[ATap1][0];
  G11 := G1 * COMB_GAINS[ATap1][1];
  G12 := G1 * COMB_GAINS[ATap1][2];
  X1 := ABuf^[AAt - T1 + 1];
  X2 := ABuf^[AAt - T1];
  X3 := ABuf^[AAt - T1 - 1];
  X4 := ABuf^[AAt - T1 - 2];
  if (G0 = G1) and (T0 = T1) and (ATap0 = ATap1) then
    AOverlap := 0;
  for I := 0 to AOverlap - 1 do
  begin
    P := AAt + I;
    X0 := ABuf^[P - T1 + 2];
    F := FWindow[I] * FWindow[I];
    ABuf^[P] := ABuf^[P]
      + ((1.0 - F) * G00) * ABuf^[P - T0]
      + ((1.0 - F) * G01) * (ABuf^[P - T0 + 1] + ABuf^[P - T0 - 1])
      + ((1.0 - F) * G02) * (ABuf^[P - T0 + 2] + ABuf^[P - T0 - 2])
      + (F * G10) * X2
      + (F * G11) * (X1 + X3)
      + (F * G12) * (X0 + X4);
    X4 := X3;
    X3 := X2;
    X2 := X1;
    X1 := X0;
  end;
  if G1 = 0 then
    Exit;
  for I := AOverlap to N - 1 do
  begin
    P := AAt + I;
    X0 := ABuf^[P - T1 + 2];
    ABuf^[P] := ABuf^[P] + G10 * X2 + G11 * (X1 + X3) + G12 * (X0 + X4);
    X4 := X3;
    X3 := X2;
    X2 := X1;
    X1 := X0;
  end;
end;

procedure TCeltDecoder.Deemphasis(AOut: PDouble; N: Integer);
var
  C, J: Integer;
  M, Tmp: Double;
  Src: PCeltVec;
begin
  for C := 0 to FChannels - 1 do
  begin
    Src := PCeltVec(@Mem(C)^[CELT_HISTORY - N]);
    M := FDeemph[C];
    for J := 0 to N - 1 do
    begin
      Tmp := Src^[J] + VERY_SMALL + M;
      M := PREEMPH * Tmp;
      AOut[J * FChannels + C] := Tmp * (1.0 / 32768);
    end;
    FDeemph[C] := M;
  end;
end;

procedure TCeltDecoder.DecodeLost(AFrameSize: Integer; AOut: PDouble);
begin
  if AFrameSize > 0 then
    FillChar(AOut^, AFrameSize * FChannels * SizeOf(Double), 0);
  Reset;
end;

function TCeltDecoder.Decode(var ARd: TOpusRange; ALen, AFrameSize: Integer; AOut: PDouble): Boolean;
var
  C, CC, I, N, LM, M, Tell, TotalBits, Bits, Octave, Qg: Integer;
  SpreadDecision, DynallocLogp, LoopLogp, Width, Quanta, Boost, AllocTrim: Integer;
  AntiRsv, Coded, Intensity, Dual, Balance, PfPitch, PfTapset: Integer;
  PfGain: Double;
  Silence, Transient, Intra, AntiOn: Boolean;
  TfRes, Cap, Offsets, FineQuant, Pulses, FinePrio: array[0..NB - 1] of Integer;
  Y: PCeltVec;
begin
  Result := False;
  CC := FChannels;
  C := FStreamChannels;
  LM := -1;
  for I := 0 to MAX_LM do
    if CELT_SHORT shl I = AFrameSize then
      LM := I;
  if (LM < 0) or (ALen < 0) or (ALen > 1275) or (C < 1) or (C > 2) or
    (FStart < 0) or (FStart >= FEnd) or (FEnd > NB) then
  begin
    if (AFrameSize > 0) and (AFrameSize <= CELT_MAX_FRAME) then
      DecodeLost(AFrameSize, AOut);
    Exit;
  end;
  M := 1 shl LM;
  N := M * CELT_SHORT;
  FRd := @ARd;

  if C = 1 then
    for I := 0 to NB - 1 do
      FOldE[I] := Max(FOldE[I], FOldE[NB + I]);

  TotalBits := ALen * 8;
  Tell := ARd.Tell;
  if Tell >= TotalBits then
    Silence := True
  else if Tell = 1 then
    Silence := ARd.BitLogp(15) <> 0
  else
    Silence := False;
  if Silence then
  begin
    { nothing more is in the frame: the decoder is put at its end }
    Tell := ALen * 8;
    Inc(ARd.NBitsTotal, Tell - ARd.Tell);
  end;

  PfGain := 0;
  PfPitch := 0;
  PfTapset := 0;
  if (FStart = 0) and (Tell + 16 <= TotalBits) then
  begin
    if ARd.BitLogp(1) <> 0 then
    begin
      Octave := Integer(ARd.UInt(6));
      PfPitch := (16 shl Octave) + Integer(ARd.Bits(4 + Octave)) - 1;
      Qg := Integer(ARd.Bits(3));
      if ARd.Tell + 2 <= TotalBits then
        PfTapset := ARd.Icdf(@TAPSET_ICDF[0], 2);
      PfGain := 0.09375 * (Qg + 1);
    end;
    Tell := ARd.Tell;
  end;

  if (LM > 0) and (Tell + 3 <= TotalBits) then
  begin
    Transient := ARd.BitLogp(3) <> 0;
    Tell := ARd.Tell;
  end
  else
    Transient := False;
  if Tell + 3 <= TotalBits then
    Intra := ARd.BitLogp(3) <> 0
  else
    Intra := False;

  UnquantCoarse(FStart, FEnd, Intra, C, LM);
  FillChar(TfRes, SizeOf(TfRes), 0);
  TfDecode(FStart, FEnd, Transient, TfRes, LM);

  Tell := ARd.Tell;
  SpreadDecision := SPREAD_NORMAL;
  if Tell + 4 <= TotalBits then
    SpreadDecision := ARd.Icdf(@SPREAD_ICDF[0], 5);

  for I := 0 to NB - 1 do
    Cap[I] := ((CELT_CACHE_CAPS[NB * (2 * LM + C - 1) + I] + 64) * C *
      ((EBANDS[I + 1] - EBANDS[I]) shl LM)) shr 2;

  FillChar(Offsets, SizeOf(Offsets), 0);
  DynallocLogp := 6;
  TotalBits := TotalBits shl BITRES;
  Tell := Integer(ARd.TellFrac);
  for I := FStart to FEnd - 1 do
  begin
    Width := (C * (EBANDS[I + 1] - EBANDS[I])) shl LM;
    Quanta := Min(Width shl BITRES, Max(6 shl BITRES, Width));
    LoopLogp := DynallocLogp;
    Boost := 0;
    while (Tell + (LoopLogp shl BITRES) < TotalBits) and (Boost < Cap[I]) do
    begin
      Bits := ARd.BitLogp(LoopLogp);
      Tell := Integer(ARd.TellFrac);
      if Bits = 0 then
        Break;
      Inc(Boost, Quanta);
      Dec(TotalBits, Quanta);
      LoopLogp := 1;
    end;
    Offsets[I] := Boost;
    if Boost > 0 then
      DynallocLogp := Max(2, DynallocLogp - 1);
  end;

  if Tell + (6 shl BITRES) <= TotalBits then
    AllocTrim := ARd.Icdf(@TRIM_ICDF[0], 7)
  else
    AllocTrim := 5;

  Bits := ((ALen * 8) shl BITRES) - Integer(ARd.TellFrac) - 1;
  if Transient and (LM >= 2) and (Bits >= (LM + 2) shl BITRES) then
    AntiRsv := 1 shl BITRES
  else
    AntiRsv := 0;
  Dec(Bits, AntiRsv);

  FillChar(Pulses, SizeOf(Pulses), 0);
  FillChar(FineQuant, SizeOf(FineQuant), 0);
  FillChar(FinePrio, SizeOf(FinePrio), 0);
  Coded := Allocate(FStart, FEnd, Offsets, Cap, AllocTrim, Intensity, Dual, Bits, Balance, Pulses,
    FineQuant, FinePrio, C, LM);

  UnquantFine(FStart, FEnd, FineQuant, C);

  for I := 0 to CC - 1 do
    Move(Mem(I)^[N], Mem(I)^[0], (CELT_HISTORY - N + CELT_OVERLAP) * SizeOf(Double));

  FillChar(FCollapse, SizeOf(FCollapse), 0);
  if C = 2 then
    Y := PCeltVec(@FX[N])
  else
    Y := nil;
  FSeed := FRng;
  FDisableInv := FChannels = 1;
  QuantAllBands(FStart, FEnd, @FX, Y, Pulses, Transient, SpreadDecision, Dual <> 0, Intensity, TfRes,
    ALen * (8 shl BITRES) - AntiRsv, Balance, LM, Coded);

  AntiOn := False;
  if AntiRsv > 0 then
    AntiOn := ARd.Bits(1) <> 0;

  UnquantFinalise(FStart, FEnd, FineQuant, FinePrio, ALen * 8 - ARd.Tell, C);

  if AntiOn then
    AntiCollapse(@FX, LM, C, N, FStart, FEnd, Pulses, FSeed);

  if Silence then
    for I := 0 to C * NB - 1 do
      FOldE[I] := -28.0;

  Synthesis(C, CC, Transient, LM, Silence, FStart, FEnd);

  for I := 0 to CC - 1 do
  begin
    FPfPeriod := Max(FPfPeriod, COMB_MINPERIOD);
    FPfPeriodOld := Max(FPfPeriodOld, COMB_MINPERIOD);
    CombFilter(Mem(I), CELT_HISTORY - N, FPfPeriodOld, FPfPeriod, CELT_SHORT, FPfGainOld, FPfGain,
      FPfTapsetOld, FPfTapset, CELT_OVERLAP);
    if LM <> 0 then
      CombFilter(Mem(I), CELT_HISTORY - N + CELT_SHORT, FPfPeriod, PfPitch, N - CELT_SHORT, FPfGain,
        PfGain, FPfTapset, PfTapset, CELT_OVERLAP);
  end;
  FPfPeriodOld := FPfPeriod;
  FPfGainOld := FPfGain;
  FPfTapsetOld := FPfTapset;
  FPfPeriod := PfPitch;
  FPfGain := PfGain;
  FPfTapset := PfTapset;
  if LM <> 0 then
  begin
    FPfPeriodOld := FPfPeriod;
    FPfGainOld := FPfGain;
    FPfTapsetOld := FPfTapset;
  end;

  if C = 1 then
    Move(FOldE[0], FOldE[NB], NB * SizeOf(Double));
  if not Transient then
  begin
    FLogE2 := FLogE;
    FLogE := FOldE;
  end
  else
    for I := 0 to 2 * NB - 1 do
      FLogE[I] := Min(FLogE[I], FOldE[I]);
  for C := 0 to 1 do
  begin
    for I := 0 to FStart - 1 do
    begin
      FOldE[C * NB + I] := 0;
      FLogE[C * NB + I] := -28.0;
      FLogE2[C * NB + I] := -28.0;
    end;
    for I := FEnd to NB - 1 do
    begin
      FOldE[C * NB + I] := 0;
      FLogE[C * NB + I] := -28.0;
      FLogE2[C * NB + I] := -28.0;
    end;
  end;
  FRng := ARd.Rng;

  Deemphasis(AOut, N);
  CheckGuards;
  Result := (ARd.Tell <= 8 * ALen) and not ARd.Error;
end;

end.
