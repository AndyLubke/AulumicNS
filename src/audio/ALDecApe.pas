unit ALDecApe;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALDecApe
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The decoder of Monkey's Audio (.ape), file version 3.99: one frame per call,
  8, 16 or 24 bit, one or two channels, the five compression levels.
  Written after the Monkey's Audio SDK (Copyright 2000-2027 Matthew T.
  Ashland, 3-clause BSD licence; see THIRD-PARTY-NOTICES.md).

  A frame stands for itself: every filter starts empty. Its samples come out
  of three stages, undone in the reverse order of the encoder:
    - a range coder gives one number per channel and sample;
    - up to three adaptive filters (their count and lengths depend on the
      compression level) and a short predictor turn it into the sample; the
      second channel of a stereo file is predicted with the help of the first;
    - a stereo pair is stored as sum and difference.
  The frame ends with a checksum of the samples as they are written: a frame
  whose checksum does not fit is reported, and the caller decides what is
  played in its place.

  The arithmetic of the format wraps at 32 bits (16 bits for the weights of
  the filters), so the routines that calculate have their range and overflow
  checks off. Their positions do not come from the file: they move through
  buffers of a fixed size, each with guard values behind it (CheckGuards).

  The two loops of a filter (its prediction and the step of its weights) are
  also written in SSE2 assembler, with the same result bit for bit: the sums
  wrap at 32 bits whatever their order (SetApeSimd).

  24 bit has two ways of calculating: the one of the format, and one that
  Monkey's Audio 5.01 to 8.51 wrote by mistake (sums of 64 bits where the
  format wraps at 32). A file does not say which it is: a 24-bit frame whose
  checksum does not fit is decoded the other way, and the way that fits is
  kept for the frames that follow.
==============================================================================}

interface

uses
  SysUtils, AuAudioTypes;

const
  APE_LEVEL_FAST       = 1000;
  APE_LEVEL_NORMAL     = 2000;
  APE_LEVEL_HIGH       = 3000;
  APE_LEVEL_EXTRA_HIGH = 4000;
  APE_LEVEL_INSANE     = 5000;

  { a frame's bytes are read as 32-bit words: so many bytes of zero must
    follow them in the buffer that is handed to DecodeFrame }
  APE_FRAME_PADDING = 16;

type
  EApeError = class(Exception);

  { One adaptive filter: a prediction from the last FOrder values, with
    weights that follow the signal. }
  TApeNNFilter = class
  private
    FOrder: Integer;
    FShift: Integer;
    FRound: Integer;
    FTotal: Integer;               // the places of FInput and FDelta
    FPos: Integer;                 // the place of the value being decoded
    FAverage: Integer;             // a running mean of the values' size
    FWide: Boolean;                // the sum of the prediction is rounded in 64 bits
    FM: array of SmallInt;         // the weights
    FInput: array of SmallInt;     // the values before, saturated to 16 bit
    FDelta: array of SmallInt;     // how each weight moves
  public
    constructor Create(AOrder, AShift: Integer);
    procedure Flush;
    function Decompress(AInput: Integer): Integer;
    function GuardsWhole: Boolean;
    property Wide: Boolean read FWide write FWide;
  end;

  { The filters and the predictor of one channel. }
  TApePredictor = class
  private
    FNN: array[0..2] of TApeNNFilter;   // the longest first
    FNNCount: Integer;
    FPredA: array of Integer;
    FPredB: array of Integer;
    FAdaptA: array of Integer;
    FAdaptB: array of Integer;
    FMA: array[0..3] of Integer;
    FMB: array[0..4] of Integer;
    FPos: Integer;
    FIndex: Integer;
    FLastA: Integer;
    FFilterA: Integer;
    FFilterB: Integer;
    FWide: Boolean;                // the predictions are added in 64 bits
    procedure SetWide(AValue: Boolean);
  public
    constructor Create(ALevel: Integer);
    destructor Destroy; override;
    procedure Flush;
    { AValue: the number from the range coder; AOther: the sample of the
      other channel that helps to predict this one (0 for a mono file) }
    function Decompress(AValue, AOther: Integer): Integer;
    function GuardsWhole: Boolean;
    property Wide: Boolean read FWide write SetWide;
  end;

  TApeDecoder = class
  private
    FChannels: Integer;
    FBits: Integer;
    FBlockAlign: Integer;
    FPred: array[0..1] of TApePredictor;
    { the frame being decoded: its words, how many of its bytes are there,
      the bit that is read next }
    FWords: PCardinal;
    FGoodBits: Int64;
    FBit: Int64;
    { the range coder }
    FLow: Cardinal;
    FRange: Cardinal;
    FBuffer: Cardinal;
    FKSum: array[0..1] of Cardinal;
    FWide: Boolean;
    procedure SetWide(AValue: Boolean);
    function TryFrame(AData: Pointer; ABytes, ASkipBytes, ABlocks: Integer; AOut: PByte): Boolean;
    function TakeBits(ACount: Integer): Cardinal;
    function TakeByte: Cardinal; inline;
    procedure Normalize; inline;
    function DecodeOverflow(var APivot: Cardinal): Cardinal;
    function DecodeValue(var AKSum: Cardinal): Integer;
    procedure StartRange;
    procedure DecodeBlocks(ABlocks, ASpecial: Integer; AOut: PByte);
  public
    { raises EApeError for a level, bit depth or channel count it does not decode }
    constructor Create(ALevel, ABits, AChannels: Integer);
    destructor Destroy; override;
    { One frame into AOut (ABlocks samples per channel, interleaved,
      little-endian; 8 bit unsigned). AData: the frame's bytes, beginning at
      a border of four bytes of the stream, ASkipBytes of them in front of
      the frame, followed by APE_FRAME_PADDING bytes of zero. False when the
      frame is damaged (its checksum does not fit, or its data ends early):
      AOut then holds nothing to play. }
    function DecodeFrame(AData: Pointer; ABytes, ASkipBytes, ABlocks: Integer; AOut: PByte): Boolean;
    { raises EAuGuard when a buffer was written past its end }
    procedure CheckGuards;
    property BlockAlign: Integer read FBlockAlign;
    { 24 bit: the frames are calculated the way of Monkey's Audio 5.01 to
      8.51. Found by DecodeFrame itself; a test sets it. }
    property Wide: Boolean read FWide write SetWide;
  end;

{ The loops of the filters in SSE2 assembler (the default where there is
  one) or in Pascal: the same samples, to compare the two. }
procedure SetApeSimd(AOn: Boolean);
function ApeSimdInUse: Boolean;

implementation

uses
  crc;

const
  GUARD_COUNT = 4;
  GUARD_WORD  = SmallInt(Word(AU_GUARD and $FFFF));
  GUARD_INT   = Integer(AU_GUARD and $7FFFFFFF);

  NN_WINDOW = 512;
  PRED_WINDOW  = 256;
  PRED_HISTORY = 8;

  SPECIAL_LEFT_SILENCE  = 1;   // also "silence" of a mono frame
  SPECIAL_RIGHT_SILENCE = 2;
  SPECIAL_PSEUDO_STEREO = 4;

  RANGE_BOTTOM    = Cardinal($00800000);
  RANGE_EXTRA     = 7;
  MODEL_ELEMENTS  = 64;
  OVERFLOW_SIGNAL = 1;
  OVERFLOW_PIVOT  = 32768;

  RANGE_TOTAL: array[0..64] of Cardinal = (0, 19578, 36160, 48417, 56323, 60899, 63265, 64435, 64971, 65232,
    65351, 65416, 65447, 65466, 65476, 65482, 65485, 65488, 65490, 65491, 65492, 65493, 65494, 65495, 65496,
    65497, 65498, 65499, 65500, 65501, 65502, 65503, 65504, 65505, 65506, 65507, 65508, 65509, 65510, 65511,
    65512, 65513, 65514, 65515, 65516, 65517, 65518, 65519, 65520, 65521, 65522, 65523, 65524, 65525, 65526,
    65527, 65528, 65529, 65530, 65531, 65532, 65533, 65534, 65535, 65536);
  RANGE_WIDTH: array[0..63] of Cardinal = (19578, 16582, 12257, 7906, 4576, 2366, 1170, 536, 261, 119, 65, 31,
    19, 10, 6, 3, 3, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1);

var
  { which element of the model a 16-bit number of the range coder falls into }
  OverflowOf: array[0..65535] of Byte;

procedure BuildOverflowTable;
var
  Z: Integer;
  N: Byte;
begin
  N := 0;
  for Z := 0 to 65535 do
  begin
    if Cardinal(Z) >= RANGE_TOTAL[N + 1] then Inc(N);
    OverflowOf[Z] := N;
  end;
end;

{ ---- the two loops of a filter ---- }

{$IF defined(CPUX86_64) and defined(MSWINDOWS)}
{$DEFINE APE_SSE2}
{$ENDIF}

var
  UseSimd: Boolean = {$IFDEF APE_SSE2}True{$ELSE}False{$ENDIF};

procedure SetApeSimd(AOn: Boolean);
begin
  UseSimd := AOn {$IFNDEF APE_SSE2}and False{$ENDIF};
end;

function ApeSimdInUse: Boolean;
begin
  Result := UseSimd;
end;

{$IFDEF APE_SSE2}
{$asmmode intel}

{ the sum of A[i] * B[i], wrapping at 32 bits; ACount is a multiple of 16 }
function DotSse2(A, B: PSmallInt; ACount: Integer): Integer; assembler; nostackframe;
asm
  pxor    xmm0, xmm0
  shr     r8d, 4
@next:
  movdqu  xmm1, [rcx]
  movdqu  xmm2, [rdx]
  pmaddwd xmm1, xmm2
  paddd   xmm0, xmm1
  movdqu  xmm3, [rcx + 16]
  movdqu  xmm4, [rdx + 16]
  pmaddwd xmm3, xmm4
  paddd   xmm0, xmm3
  add     rcx, 32
  add     rdx, 32
  dec     r8d
  jnz     @next
  pshufd  xmm1, xmm0, $4E
  paddd   xmm0, xmm1
  pshufd  xmm1, xmm0, $B1
  paddd   xmm0, xmm1
  movd    eax, xmm0
end;

{ M[i] := M[i] + D[i], wrapping at 16 bits; ACount is a multiple of 16 }
procedure AddSse2(M, D: PSmallInt; ACount: Integer); assembler; nostackframe;
asm
  shr     r8d, 4
@next:
  movdqu  xmm0, [rcx]
  movdqu  xmm1, [rdx]
  paddw   xmm0, xmm1
  movdqu  [rcx], xmm0
  movdqu  xmm2, [rcx + 16]
  movdqu  xmm3, [rdx + 16]
  paddw   xmm2, xmm3
  movdqu  [rcx + 16], xmm2
  add     rcx, 32
  add     rdx, 32
  dec     r8d
  jnz     @next
end;

{ M[i] := M[i] - D[i], wrapping at 16 bits; ACount is a multiple of 16 }
procedure SubSse2(M, D: PSmallInt; ACount: Integer); assembler; nostackframe;
asm
  shr     r8d, 4
@next:
  movdqu  xmm0, [rcx]
  movdqu  xmm1, [rdx]
  psubw   xmm0, xmm1
  movdqu  [rcx], xmm0
  movdqu  xmm2, [rcx + 16]
  movdqu  xmm3, [rdx + 16]
  psubw   xmm2, xmm3
  movdqu  [rcx + 16], xmm2
  add     rcx, 32
  add     rdx, 32
  dec     r8d
  jnz     @next
end;
{$ENDIF}

{ ---- TApeNNFilter ---- }

constructor TApeNNFilter.Create(AOrder, AShift: Integer);
var
  I: Integer;
begin
  inherited Create;
  FOrder := AOrder;
  FShift := AShift;
  FRound := 1 shl (AShift - 1);
  FTotal := NN_WINDOW + AOrder;
  SetLength(FM, AOrder + GUARD_COUNT);
  SetLength(FInput, FTotal + GUARD_COUNT);
  SetLength(FDelta, FTotal + GUARD_COUNT);
  for I := 0 to GUARD_COUNT - 1 do
  begin
    FM[AOrder + I] := GUARD_WORD;
    FInput[FTotal + I] := GUARD_WORD;
    FDelta[FTotal + I] := GUARD_WORD;
  end;
  Flush;
end;

procedure TApeNNFilter.Flush;
begin
  FillChar(FM[0], FOrder * SizeOf(SmallInt), 0);
  FillChar(FInput[0], FTotal * SizeOf(SmallInt), 0);
  FillChar(FDelta[0], FTotal * SizeOf(SmallInt), 0);
  FPos := FOrder;
  FAverage := 0;
end;

function TApeNNFilter.GuardsWhole: Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to GUARD_COUNT - 1 do
    if (FM[FOrder + I] <> GUARD_WORD) or (FInput[FTotal + I] <> GUARD_WORD) or (FDelta[FTotal + I] <> GUARD_WORD) then
      Exit(False);
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit and 16-bit arithmetic
function TApeNNFilter.Decompress(AInput: Integer): Integer;
var
  PIn, PM, PD: PSmallInt;
  Dot, T, A, V: Integer;
  I: Integer;
begin
  { FPos runs from FOrder to FTotal - 1: the FOrder places in front of it
    and the place itself lie inside the buffers }
  PIn := @FInput[FPos - FOrder];
  PD  := @FDelta[FPos - FOrder];
  PM  := @FM[0];

  {$IFDEF APE_SSE2}
  if UseSimd then
    Dot := DotSse2(PIn, PM, FOrder)
  else
  {$ENDIF}
  begin
    Dot := 0;
    for I := 0 to FOrder - 1 do
      Dot := Integer(Dot + PIn[I] * PM[I]);
  end;
  if FWide then
    Result := Integer(AInput + Integer(SarInt64(Int64(Dot) + FRound, FShift)))
  else
  begin
    T := Integer(Dot + FRound);
    Result := Integer(AInput + SarLongint(T, FShift));
  end;

  { the weights move towards the sign of what the filter left over }
  {$IFDEF APE_SSE2}
  if UseSimd then
  begin
    if AInput < 0 then AddSse2(PM, PD, FOrder)
    else if AInput > 0 then SubSse2(PM, PD, FOrder);
  end
  else
  {$ENDIF}
  if AInput < 0 then
    for I := 0 to FOrder - 1 do
      PM[I] := SmallInt(PM[I] + PD[I])
  else if AInput > 0 then
    for I := 0 to FOrder - 1 do
      PM[I] := SmallInt(PM[I] - PD[I]);

  { how far they move next: more for a value that is large against the mean }
  A := Abs(Result);
  if A > Integer(FAverage * 3) then
    V := ((SarLongint(Result, 25)) and 64) - 32
  else if A > Integer(FAverage * 4) div 3 then
    V := ((SarLongint(Result, 26)) and 32) - 16
  else if A > 0 then
    V := ((SarLongint(Result, 27)) and 16) - 8
  else
    V := 0;
  FDelta[FPos] := SmallInt(V);
  FAverage := Integer(FAverage + Integer(A - FAverage) div 16);
  FDelta[FPos - 1] := SarSmallint(FDelta[FPos - 1], 1);
  FDelta[FPos - 2] := SarSmallint(FDelta[FPos - 2], 1);
  FDelta[FPos - 8] := SarSmallint(FDelta[FPos - 8], 1);

  { the value itself, saturated to 16 bit }
  V := SmallInt(Result);
  if V <> Result then V := SmallInt(SarLongint(Result, 31) xor $7FFF);
  FInput[FPos] := SmallInt(V);

  Inc(FPos);
  if FPos = FTotal then
  begin
    Move(FInput[FTotal - FOrder], FInput[0], FOrder * SizeOf(SmallInt));
    Move(FDelta[FTotal - FOrder], FDelta[0], FOrder * SizeOf(SmallInt));
    FPos := FOrder;
  end;
end;
{$pop}

{ ---- TApePredictor ---- }

constructor TApePredictor.Create(ALevel: Integer);
var
  I: Integer;

  procedure Add(AOrder, AShift: Integer);
  begin
    FNN[FNNCount] := TApeNNFilter.Create(AOrder, AShift);
    Inc(FNNCount);
  end;

begin
  inherited Create;
  case ALevel of
    APE_LEVEL_FAST: ;
    APE_LEVEL_NORMAL: Add(16, 11);
    APE_LEVEL_HIGH: Add(64, 11);
    APE_LEVEL_EXTRA_HIGH:
      begin
        Add(256, 13);
        Add(32, 10);
      end;
    APE_LEVEL_INSANE:
      begin
        Add(1024 + 256, 15);
        Add(256, 13);
        Add(16, 11);
      end;
  else
    raise EApeError.CreateFmt('compression level %d', [ALevel]);
  end;
  SetLength(FPredA, PRED_WINDOW + PRED_HISTORY + GUARD_COUNT);
  SetLength(FPredB, PRED_WINDOW + PRED_HISTORY + GUARD_COUNT);
  SetLength(FAdaptA, PRED_WINDOW + PRED_HISTORY + GUARD_COUNT);
  SetLength(FAdaptB, PRED_WINDOW + PRED_HISTORY + GUARD_COUNT);
  for I := 0 to GUARD_COUNT - 1 do
  begin
    FPredA[PRED_WINDOW + PRED_HISTORY + I] := GUARD_INT;
    FPredB[PRED_WINDOW + PRED_HISTORY + I] := GUARD_INT;
    FAdaptA[PRED_WINDOW + PRED_HISTORY + I] := GUARD_INT;
    FAdaptB[PRED_WINDOW + PRED_HISTORY + I] := GUARD_INT;
  end;
  Flush;
end;

destructor TApePredictor.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FNN) do FNN[I].Free;
  inherited;
end;

procedure TApePredictor.Flush;
var
  I: Integer;
begin
  for I := 0 to FNNCount - 1 do FNN[I].Flush;
  FillChar(FPredA[0], (PRED_WINDOW + PRED_HISTORY) * SizeOf(Integer), 0);
  FillChar(FPredB[0], (PRED_WINDOW + PRED_HISTORY) * SizeOf(Integer), 0);
  FillChar(FAdaptA[0], (PRED_WINDOW + PRED_HISTORY) * SizeOf(Integer), 0);
  FillChar(FAdaptB[0], (PRED_WINDOW + PRED_HISTORY) * SizeOf(Integer), 0);
  FillChar(FMA, SizeOf(FMA), 0);
  FillChar(FMB, SizeOf(FMB), 0);
  FMA[0] := 360;
  FMA[1] := 317;
  FMA[2] := -109;
  FMA[3] := 98;
  FPos := PRED_HISTORY;
  FIndex := 0;
  FLastA := 0;
  FFilterA := 0;
  FFilterB := 0;
end;

procedure TApePredictor.SetWide(AValue: Boolean);
var
  I: Integer;
begin
  FWide := AValue;
  for I := 0 to FNNCount - 1 do FNN[I].Wide := AValue;
end;

function TApePredictor.GuardsWhole: Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to GUARD_COUNT - 1 do
    if (FPredA[PRED_WINDOW + PRED_HISTORY + I] <> GUARD_INT) or (FPredB[PRED_WINDOW + PRED_HISTORY + I] <> GUARD_INT)
      or (FAdaptA[PRED_WINDOW + PRED_HISTORY + I] <> GUARD_INT) or (FAdaptB[PRED_WINDOW + PRED_HISTORY + I] <> GUARD_INT) then
      Exit(False);
  for I := 0 to FNNCount - 1 do
    if not FNN[I].GuardsWhole then Exit(False);
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function TApePredictor.Decompress(AValue, AOther: Integer): Integer;

  { the sign of a value, turned round: 1 below zero, -1 above, 0 at zero }
  function Turn(AOf: Integer): Integer; inline;
  begin
    if AOf = 0 then Result := 0
    else Result := ((SarLongint(AOf, 30)) and 2) - 1;
  end;

var
  A, P, PredA, PredB, Cur, Dir, T: Integer;
  WideA, WideB: Int64;
  I: Integer;
begin
  { FPos runs from PRED_HISTORY to PRED_HISTORY + PRED_WINDOW - 1; after
    PRED_WINDOW values the last PRED_HISTORY places go to the front }
  if FIndex = PRED_WINDOW then
  begin
    Move(FPredA[FPos - PRED_HISTORY], FPredA[0], PRED_HISTORY * SizeOf(Integer));
    Move(FPredB[FPos - PRED_HISTORY], FPredB[0], PRED_HISTORY * SizeOf(Integer));
    Move(FAdaptA[FPos - PRED_HISTORY], FAdaptA[0], PRED_HISTORY * SizeOf(Integer));
    Move(FAdaptB[FPos - PRED_HISTORY], FAdaptB[0], PRED_HISTORY * SizeOf(Integer));
    FPos := PRED_HISTORY;
    FIndex := 0;
  end;
  P := FPos;

  { the adaptive filters, the shortest first }
  A := AValue;
  for I := FNNCount - 1 downto 0 do
    A := FNN[I].Decompress(A);

  { the last value of this channel and its step; the other channel after a
    first-order filter, and its step }
  FPredA[P] := FLastA;
  FPredA[P - 1] := Integer(FPredA[P] - FPredA[P - 1]);
  T := Integer(FFilterB * 31);
  FPredB[P] := Integer(AOther - SarLongint(T, 5));
  FFilterB := AOther;
  FPredB[P - 1] := Integer(FPredB[P] - FPredB[P - 1]);

  if FWide then
  begin
    WideA := Int64(FPredA[P]) * FMA[0] + Int64(FPredA[P - 1]) * FMA[1] + Int64(FPredA[P - 2]) * FMA[2]
      + Int64(FPredA[P - 3]) * FMA[3];
    WideB := Int64(FPredB[P]) * FMB[0] + Int64(FPredB[P - 1]) * FMB[1] + Int64(FPredB[P - 2]) * FMB[2]
      + Int64(FPredB[P - 3]) * FMB[3] + Int64(FPredB[P - 4]) * FMB[4];
    Cur := Integer(A + Integer(SarInt64(WideA + SarInt64(WideB, 1), 10)));
  end
  else
  begin
    PredA := Integer(FPredA[P] * FMA[0] + FPredA[P - 1] * FMA[1] + FPredA[P - 2] * FMA[2] + FPredA[P - 3] * FMA[3]);
    PredB := Integer(FPredB[P] * FMB[0] + FPredB[P - 1] * FMB[1] + FPredB[P - 2] * FMB[2] + FPredB[P - 3] * FMB[3]
      + FPredB[P - 4] * FMB[4]);
    T := Integer(PredA + SarLongint(PredB, 1));
    Cur := Integer(A + SarLongint(T, 10));
  end;

  FAdaptA[P] := Turn(FPredA[P]);
  FAdaptA[P - 1] := Turn(FPredA[P - 1]);
  FAdaptB[P] := Turn(FPredB[P]);
  FAdaptB[P - 1] := Turn(FPredB[P - 1]);

  Dir := Ord(A < 0) - Ord(A > 0);
  FMA[0] := Integer(FMA[0] + FAdaptA[P] * Dir);
  FMA[1] := Integer(FMA[1] + FAdaptA[P - 1] * Dir);
  FMA[2] := Integer(FMA[2] + FAdaptA[P - 2] * Dir);
  FMA[3] := Integer(FMA[3] + FAdaptA[P - 3] * Dir);
  FMB[0] := Integer(FMB[0] + FAdaptB[P] * Dir);
  FMB[1] := Integer(FMB[1] + FAdaptB[P - 1] * Dir);
  FMB[2] := Integer(FMB[2] + FAdaptB[P - 2] * Dir);
  FMB[3] := Integer(FMB[3] + FAdaptB[P - 3] * Dir);
  FMB[4] := Integer(FMB[4] + FAdaptB[P - 4] * Dir);

  { the first-order filter of the encoder's first stage, undone }
  T := Integer(FFilterA * 31);
  FFilterA := Integer(Cur + SarLongint(T, 5));
  Result := FFilterA;
  FLastA := Cur;

  Inc(FPos);
  Inc(FIndex);
end;
{$pop}

{ ---- TApeDecoder ---- }

constructor TApeDecoder.Create(ALevel, ABits, AChannels: Integer);
var
  I: Integer;
begin
  inherited Create;
  if (AChannels < 1) or (AChannels > 2) then
    raise EApeError.CreateFmt('%d channels', [AChannels]);
  if (ABits <> 8) and (ABits <> 16) and (ABits <> 24) then
    raise EApeError.CreateFmt('%d bit', [ABits]);
  FChannels := AChannels;
  FBits := ABits;
  FBlockAlign := (ABits div 8) * AChannels;
  for I := 0 to AChannels - 1 do
    FPred[I] := TApePredictor.Create(ALevel);
end;

destructor TApeDecoder.Destroy;
begin
  FPred[0].Free;
  FPred[1].Free;
  inherited;
end;

procedure TApeDecoder.SetWide(AValue: Boolean);
var
  I: Integer;
begin
  FWide := AValue;
  for I := 0 to FChannels - 1 do FPred[I].Wide := AValue;
end;

procedure TApeDecoder.CheckGuards;
var
  I: Integer;
begin
  for I := 0 to FChannels - 1 do
    if not FPred[I].GuardsWhole then
      raise EAuGuard.Create('Monkey''s Audio decoder: a buffer was written past its end');
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic of the range coder

{ ACount bits of the frame, the first one the highest (ACount: 1 .. 32) }
function TApeDecoder.TakeBits(ACount: Integer): Cardinal;
var
  Left, Index: Integer;
  W: Cardinal;
begin
  if FBit + ACount >= FGoodBits then
    raise EApeError.Create('the frame ends early');
  Left := 32 - Integer(FBit and 31);
  Index := Integer(FBit shr 5);
  Inc(FBit, ACount);
  W := FWords[Index];
  if Left < 32 then W := W and ((Cardinal(1) shl Left) - 1);
  if Left >= ACount then
    Result := W shr (Left - ACount)
  else
    Result := Cardinal(W shl (ACount - Left)) or (FWords[Index + 1] shr (32 - (ACount - Left)));
end;

function TApeDecoder.TakeByte: Cardinal;
begin
  if FBit + 8 >= FGoodBits then
    raise EApeError.Create('the frame ends early');
  Result := (FWords[FBit shr 5] shr (24 - (FBit and 31))) and $FF;
  Inc(FBit, 8);
end;

procedure TApeDecoder.Normalize;
begin
  while FRange <= RANGE_BOTTOM do
  begin
    FBuffer := Cardinal(FBuffer shl 8) or TakeByte;
    FLow := Cardinal(FLow shl 8) or ((FBuffer shr 1) and $FF);
    FRange := Cardinal(FRange shl 8);
    if FRange = 0 then
      raise EApeError.Create('the range coder ran out');
  end;
end;

procedure TApeDecoder.StartRange;
begin
  { to the next byte; the first byte there is not used }
  if (FBit and 7) <> 0 then Inc(FBit, 8 - (FBit and 7));
  TakeBits(8);
  FBuffer := TakeBits(8);
  FLow := FBuffer shr (8 - RANGE_EXTRA);
  FRange := Cardinal(1) shl RANGE_EXTRA;
end;

{ how many times the pivot is in the value }
function TApeDecoder.DecodeOverflow(var APivot: Cardinal): Cardinal;
var
  Total, Hi, Lo: Cardinal;
begin
  repeat
    Normalize;
    FRange := FRange shr 16;
    Total := FLow div FRange;
    if Total >= 65536 then
      raise EApeError.Create('a number of the range coder is too large');
    Result := OverflowOf[Total];
    FLow := Cardinal(FLow - Cardinal(FRange * RANGE_TOTAL[Result]));
    FRange := Cardinal(FRange * RANGE_WIDTH[Result]);
    if Result <> MODEL_ELEMENTS - 1 then Exit;

    { the last element: the count follows as two numbers of 16 bit }
    Normalize;
    FRange := FRange shr 16;
    Hi := FLow div FRange;
    FLow := FLow mod FRange;
    Normalize;
    FRange := FRange shr 16;
    Lo := FLow div FRange;
    FLow := FLow mod FRange;
    Result := Cardinal(Hi shl 16) or Lo;
    if Result <> OVERFLOW_SIGNAL then Exit;
    { the sign that the value is counted with a fixed pivot: once more }
    APivot := OVERFLOW_PIVOT;
  until False;
end;

function TApeDecoder.DecodeValue(var AKSum: Cardinal): Integer;
var
  Pivot, Overflow, Base, Bits, Shift, Split, BaseA, BaseB: Cardinal;
  Value: Int64;
begin
  Pivot := AKSum div 32;
  if Pivot < 1 then Pivot := 1;
  Overflow := DecodeOverflow(Pivot);

  if Pivot >= 65536 then
  begin
    { a pivot above 16 bit is taken in two parts }
    Bits := 0;
    while (Pivot shr Bits) > 0 do Inc(Bits);
    if Bits >= 16 then Shift := Bits - 16 else Shift := 0;
    Split := Cardinal(1) shl Shift;
    Normalize;
    FRange := FRange div ((Pivot div Split) + 1);
    if FRange = 0 then raise EApeError.Create('the range coder ran out');
    BaseA := FLow div FRange;
    FLow := FLow mod FRange;
    Normalize;
    FRange := FRange div Split;
    if FRange = 0 then raise EApeError.Create('the range coder ran out');
    BaseB := FLow div FRange;
    FLow := FLow mod FRange;
    Base := Cardinal(BaseA * Split + BaseB);
  end
  else
  begin
    Normalize;
    FRange := FRange div Pivot;
    Base := FLow div FRange;
    FLow := FLow mod FRange;
  end;

  Value := Int64(Base) + Int64(Overflow) * Pivot;
  AKSum := Cardinal(AKSum + Cardinal((Value + 1) div 2) - ((AKSum + 16) shr 5));
  { even numbers are the values at and below zero, odd ones those above }
  if (Value and 1) <> 0 then
    Result := Integer((Value shr 1) + 1)
  else
    Result := Integer(-(Value shr 1));
end;

procedure TApeDecoder.DecodeBlocks(ABlocks, ASpecial: Integer; AOut: PByte);
var
  I, X, Y, NX, NY, LastX, R, L: Integer;

  procedure Put(AValue: Integer); inline;
  begin
    case FBits of
      8:
        begin
          AOut^ := Byte(AValue + 128);
          Inc(AOut);
        end;
      16:
        begin
          if (AValue < -32768) or (AValue > 32767) then
            raise EApeError.Create('a sample is out of its range');
          AOut[0] := Byte(AValue);
          AOut[1] := Byte(AValue shr 8);
          Inc(AOut, 2);
        end;
    else
      AOut[0] := Byte(AValue);
      AOut[1] := Byte(AValue shr 8);
      AOut[2] := Byte(AValue shr 16);
      Inc(AOut, 3);
    end;
  end;

begin
  if FChannels = 2 then
  begin
    if ((ASpecial and SPECIAL_LEFT_SILENCE) <> 0) and ((ASpecial and SPECIAL_RIGHT_SILENCE) <> 0) then
    begin
      for I := 1 to ABlocks do
      begin
        Put(0);
        Put(0);
      end;
    end
    else if (ASpecial and SPECIAL_PSEUDO_STEREO) <> 0 then
    begin
      { both channels are the same: one is stored }
      for I := 1 to ABlocks do
      begin
        X := FPred[0].Decompress(DecodeValue(FKSum[0]), 0);
        Put(X);
        Put(X);
      end;
    end
    else
    begin
      LastX := 0;
      for I := 1 to ABlocks do
      begin
        NY := DecodeValue(FKSum[1]);
        NX := DecodeValue(FKSum[0]);
        Y := FPred[1].Decompress(NY, LastX);
        X := FPred[0].Decompress(NX, Y);
        LastX := X;
        { stored as sum and difference }
        R := Integer(X - (Y div 2));
        L := Integer(R + Y);
        Put(R);
        Put(L);
      end;
    end;
  end
  else if (ASpecial and SPECIAL_LEFT_SILENCE) <> 0 then
  begin
    for I := 1 to ABlocks do Put(0);
  end
  else
    for I := 1 to ABlocks do
      Put(FPred[0].Decompress(DecodeValue(FKSum[0]), 0));
end;
{$pop}

function TApeDecoder.DecodeFrame(AData: Pointer; ABytes, ASkipBytes, ABlocks: Integer; AOut: PByte): Boolean;
begin
  Result := False;
  if (AData = nil) or (AOut = nil) or (ABlocks <= 0) or (ASkipBytes < 0) or (ASkipBytes > 3) or (ABytes <= ASkipBytes) then
    Exit;
  Result := TryFrame(AData, ABytes, ASkipBytes, ABlocks, AOut);
  if Result or (FBits <> 24) then Exit;
  { 24 bit: the other way of calculating; kept when it fits, else the frame
    is damaged and the way that fitted so far stays }
  SetWide(not FWide);
  Result := TryFrame(AData, ABytes, ASkipBytes, ABlocks, AOut);
  if not Result then SetWide(not FWide);
end;

function TApeDecoder.TryFrame(AData: Pointer; ABytes, ASkipBytes, ABlocks: Integer; AOut: PByte): Boolean;
var
  Stored, Special: Cardinal;
  I: Integer;
begin
  Result := False;
  FWords := PCardinal(AData);
  FGoodBits := Int64(ABytes) * 8;
  FBit := Int64(ASkipBytes) * 8;
  try
    try
      { the checksum of the frame; its highest bit says that codes follow }
      Stored := TakeBits(32);
      Special := 0;
      if (Stored and $80000000) <> 0 then Special := TakeBits(32);
      Stored := Stored and $7FFFFFFF;

      for I := 0 to FChannels - 1 do FPred[I].Flush;
      FKSum[0] := 16384;
      FKSum[1] := 16384;
      StartRange;

      DecodeBlocks(ABlocks, Integer(Special), AOut);
      Result := (crc32(crc32(0, nil, 0), AOut, Cardinal(ABlocks) * Cardinal(FBlockAlign)) shr 1) = Stored;
    except
      on EApeError do Result := False;
    end;
  finally
    FWords := nil;
    CheckGuards;
  end;
end;

initialization
  BuildOverflowTable;

end.
