unit ACApeWriter;

{ ==============================================================================
  Aulumic Converter - ACApeWriter
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The writer of Monkey's Audio files (.ape), file version 3.99: 16 or 24 bit,
  one or two channels, the levels Fast, Normal, High and Extra High.
  Written after the Monkey's Audio SDK (Copyright 2000-2027 Matthew T.
  Ashland, 3-clause BSD licence; see THIRD-PARTY-NOTICES.md).

  The sound is cut into frames of a fixed number of samples (the last one is
  shorter). A frame stands for itself - every filter starts empty - and is
  made in three stages:
    - a stereo pair becomes its mean and its difference;
    - a short predictor and up to two adaptive filters (their count and
      lengths depend on the level) leave of every sample what they did not
      foresee; the mean of a stereo pair is predicted with the help of the
      difference;
    - a range coder stores these numbers.
  In front of the numbers stands a checksum of the samples as they came in.

  The frames follow each other as one stream of bytes, and the file holds that
  stream in words of four bytes, each word turned round. A frame may begin
  anywhere in a word: the table in front of the frames says where each begins.

  The file's head is written last: the descriptor (with the MD5 of the head,
  the table and the frames), the header and the table. The table is given its
  room when the file is begun; when the sound turns out longer than expected,
  Finish moves the frames back to make the room. An APE tag follows the frames.

  The arithmetic of the format wraps at 32 bits (16 bits for the weights of
  the filters), so the routines that calculate have their range and overflow
  checks off.

  The two loops of a filter (its prediction and the step of its weights) are
  also written in SSE2 assembler, with the same result bit for bit: the sums
  wrap at 32 bits whatever their order (SetApeEncSimd).
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, md5, ACWriters, ALDecApe;

type
  { One adaptive filter: what is left of a value after a prediction from the
    FOrder values before it, with weights that follow the signal. }
  TApeEncFilter = class
  private
    FOrder: Integer;
    FShift: Integer;
    FRound: Integer;
    FTotal: Integer;               // the places of FInput and FDelta
    FPos: Integer;                 // the place of the value being filtered
    FAverage: Integer;             // a running mean of the values' size
    FM: array of SmallInt;         // the weights
    FInput: array of SmallInt;     // the values before, saturated to 16 bit
    FDelta: array of SmallInt;     // how each weight moves
  public
    constructor Create(AOrder, AShift: Integer);
    procedure Flush;
    function Compress(AInput: Integer): Integer;
  end;

  { The predictor and the filters of one channel. }
  TApeEncPredictor = class
  private
    FNN: array[0..1] of TApeEncFilter;   // the longest first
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
  public
    constructor Create(ALevel: Integer);
    destructor Destroy; override;
    procedure Flush;
    { AValue: the sample; AOther: the sample of the other channel that helps
      to predict this one (0 without one) }
    function Compress(AValue, AOther: Integer): Integer;
  end;

  { TApeWriter }

  TApeWriter = class(TPcmWriter)
  private
    FLevel: Integer;
    FBlocksPerFrame: Integer;
    FExpectedFrames: Int64;
    { the sound not yet in a frame }
    FPending: array of Byte;
    FPendingBytes: Integer;
    { the frame being made: mean and difference (or the one channel) }
    FX, FY: array of Integer;
    FPred: array[0..1] of TApeEncPredictor;
    FKSum: array[0..1] of Cardinal;
    { the range coder }
    FLow, FRange, FHelp: Cardinal;
    FHold: Byte;
    { the bytes of the frame being made, in the order of the stream }
    FOut: array of Byte;
    FOutLen: Integer;
    { bytes of the stream that do not fill a word yet }
    FCarry: array[0..3] of Byte;
    FCarryLen: Integer;
    FStreamBytes: Int64;      // bytes of the stream so far
    FWritten: Int64;          // of them in the file
    { where each frame begins in the stream }
    FStarts: array of Int64;
    FFrames: Integer;
    FLastBlocks: Integer;
    FSlots: Integer;          // the room of the table, in frames
    FStart: Int64;            // where the file begins in the stream it is given
    FMd5: TMDContext;
    FWordBuf: array of Byte;
    FMoved: Boolean;
    procedure PutC(AValue: Cardinal); inline;
    procedure PutWord(AValue: Cardinal);
    procedure Normalize;
    procedure EncodeFast(AWidth, ATotal: Cardinal); inline;
    procedure EncodeDirect(AValue: Cardinal); inline;
    procedure EncodeValue(AValue: Integer; var AKSum: Cardinal);
    procedure FinishRange;
    function Prepare(ABuf: PByte; ABlocks: Integer): Cardinal;
    procedure EncodeFrame(ABlocks: Integer);
    procedure StoreFrame;
    procedure WriteWords(ABuf: PByte; ABytes: Integer);
    procedure MakeRoom(AMore: Int64);
    function TableBytes: Int64;
  protected
    function BitsAllowed(ABits: Integer): Boolean; override;
    procedure WriteHeader; override;
    procedure WriteSound(ABuf: PByte; ABytes: Integer); override;
    procedure FinishFile; override;
  public
    { ALevel: APE_LEVEL_FAST .. APE_LEVEL_EXTRA_HIGH. AExpectedFrames: how
      long the sound will be (-1: not known), for the room of the table.
      AStream must allow going back and reading. A length that is not known
      may also be given as 0. }
    constructor Create(AStream: TStream; ARate, AChannels, ABits, ALevel: Integer; AExpectedFrames: Int64);
    destructor Destroy; override;
    { A whole APE tag (head, items, foot), written behind the frames when
      the file is finished }
    procedure SetApeTag(const ATag: TBytes);
    { a file of this kind takes no ID3v2 tag }
    procedure SetId3Tag(const ATag: TBytes); override;
    property BlocksPerFrame: Integer read FBlocksPerFrame;
    { Finish had to move the frames to make room for the table }
    property FramesMoved: Boolean read FMoved;
  end;

{ The samples of a frame at this level }
function ApeBlocksPerFrame(ALevel: Integer): Integer;

{ The loops of the filters in SSE2 assembler (the default where there is
  one) or in Pascal: the same bytes, to compare the two. }
procedure SetApeEncSimd(AOn: Boolean);
function ApeEncSimdInUse: Boolean;

implementation

uses
  crc;

const
  NN_WINDOW = 512;
  PRED_WINDOW  = 256;
  PRED_HISTORY = 8;

  SPECIAL_LEFT_SILENCE  = 1;   // also "silence" of a mono frame
  SPECIAL_RIGHT_SILENCE = 2;
  SPECIAL_PSEUDO_STEREO = 4;

  RANGE_TOP       = Cardinal($80000000);
  RANGE_BOTTOM    = Cardinal($00800000);
  RANGE_SHIFT     = 23;
  MODEL_ELEMENTS  = 64;
  OVERFLOW_SIGNAL = 1;
  OVERFLOW_PIVOT  = 32768;

  RANGE_TOTAL: array[0..63] of Cardinal = (0, 19578, 36160, 48417, 56323, 60899, 63265, 64435, 64971, 65232,
    65351, 65416, 65447, 65466, 65476, 65482, 65485, 65488, 65490, 65491, 65492, 65493, 65494, 65495, 65496,
    65497, 65498, 65499, 65500, 65501, 65502, 65503, 65504, 65505, 65506, 65507, 65508, 65509, 65510, 65511,
    65512, 65513, 65514, 65515, 65516, 65517, 65518, 65519, 65520, 65521, 65522, 65523, 65524, 65525, 65526,
    65527, 65528, 65529, 65530, 65531, 65532, 65533, 65534, 65535);
  RANGE_WIDTH: array[0..63] of Cardinal = (19578, 16582, 12257, 7906, 4576, 2366, 1170, 536, 261, 119, 65, 31,
    19, 10, 6, 3, 3, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1);

  FILE_VERSION     = 3990;
  DESCRIPTOR_BYTES = 52;
  HEADER_BYTES     = 24;
  { no bytes of an original file are kept: a program that makes a WAV file
    of this one writes the WAV header itself }
  FLAG_CREATE_WAV_HEADER = 1 shl 5;
  BASE_BLOCKS = 73728;
  { a file's lengths are 32-bit numbers }
  MAX_BLOCKS = Int64($FFFFFFFF);
  MOVE_CHUNK = 1 shl 20;
  { the table's room: places beyond the expected length, and the length
    assumed when none is known }
  SPARE_SLOTS = 2;
  UNKNOWN_SECONDS = 3 * 3600;

  ERR_FORMAT = 'A format a Monkey''s Audio file cannot be written in.';
  ERR_EMPTY = 'There is no sound to write.';
  ERR_TOO_LONG = 'More sound than a Monkey''s Audio file can hold.';

function ApeBlocksPerFrame(ALevel: Integer): Integer;
begin
  if ALevel = APE_LEVEL_EXTRA_HIGH then Result := BASE_BLOCKS * 4 else Result := BASE_BLOCKS;
end;

{ ---- the two loops of a filter ---- }

{$IF defined(CPUX86_64) and defined(MSWINDOWS)}
{$DEFINE APE_ENC_SSE2}
{$ENDIF}

var
  UseSimd: Boolean = {$IFDEF APE_ENC_SSE2}True{$ELSE}False{$ENDIF};

procedure SetApeEncSimd(AOn: Boolean);
begin
  UseSimd := AOn {$IFNDEF APE_ENC_SSE2}and False{$ENDIF};
end;

function ApeEncSimdInUse: Boolean;
begin
  Result := UseSimd;
end;

{$IFDEF APE_ENC_SSE2}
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

{ ---- TApeEncFilter ---- }

constructor TApeEncFilter.Create(AOrder, AShift: Integer);
begin
  inherited Create;
  FOrder := AOrder;
  FShift := AShift;
  FRound := 1 shl (AShift - 1);
  FTotal := NN_WINDOW + AOrder;
  SetLength(FM, AOrder);
  SetLength(FInput, FTotal);
  SetLength(FDelta, FTotal);
  Flush;
end;

procedure TApeEncFilter.Flush;
begin
  FillChar(FM[0], FOrder * SizeOf(SmallInt), 0);
  FillChar(FInput[0], FTotal * SizeOf(SmallInt), 0);
  FillChar(FDelta[0], FTotal * SizeOf(SmallInt), 0);
  FPos := FOrder;
  FAverage := 0;
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit and 16-bit arithmetic
function TApeEncFilter.Compress(AInput: Integer): Integer;
var
  PIn, PM, PD: PSmallInt;
  Dot, T, A, V: Integer;
  I: Integer;
begin
  { FPos runs from FOrder to FTotal - 1: the FOrder places in front of it and
    the place itself lie inside the buffers }
  PIn := @FInput[FPos - FOrder];
  PD  := @FDelta[FPos - FOrder];
  PM  := @FM[0];

  {$IFDEF APE_ENC_SSE2}
  if UseSimd then
    Dot := DotSse2(PIn, PM, FOrder)
  else
  {$ENDIF}
  begin
    Dot := 0;
    for I := 0 to FOrder - 1 do
      Dot := Integer(Dot + PIn[I] * PM[I]);
  end;
  T := Integer(Dot + FRound);
  Result := Integer(AInput - SarLongint(T, FShift));

  { the weights move towards the sign of what the filter left over }
  {$IFDEF APE_ENC_SSE2}
  if UseSimd then
  begin
    if Result < 0 then AddSse2(PM, PD, FOrder)
    else if Result > 0 then SubSse2(PM, PD, FOrder);
  end
  else
  {$ENDIF}
  if Result < 0 then
    for I := 0 to FOrder - 1 do
      PM[I] := SmallInt(PM[I] + PD[I])
  else if Result > 0 then
    for I := 0 to FOrder - 1 do
      PM[I] := SmallInt(PM[I] - PD[I]);

  { how far they move next: more for a value that is large against the mean }
  A := Abs(AInput);
  if A > Integer(FAverage * 3) then
    V := ((SarLongint(AInput, 25)) and 64) - 32
  else if A > Integer(FAverage * 4) div 3 then
    V := ((SarLongint(AInput, 26)) and 32) - 16
  else if A > 0 then
    V := ((SarLongint(AInput, 27)) and 16) - 8
  else
    V := 0;
  FDelta[FPos] := SmallInt(V);
  FAverage := Integer(FAverage + Integer(A - FAverage) div 16);
  FDelta[FPos - 1] := SarSmallint(FDelta[FPos - 1], 1);
  FDelta[FPos - 2] := SarSmallint(FDelta[FPos - 2], 1);
  FDelta[FPos - 8] := SarSmallint(FDelta[FPos - 8], 1);

  { the value itself, saturated to 16 bit }
  V := SmallInt(AInput);
  if V <> AInput then V := SmallInt(SarLongint(AInput, 31) xor $7FFF);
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

{ ---- TApeEncPredictor ---- }

constructor TApeEncPredictor.Create(ALevel: Integer);

  procedure Add(AOrder, AShift: Integer);
  begin
    FNN[FNNCount] := TApeEncFilter.Create(AOrder, AShift);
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
  else
    raise EWriterError.Create(ERR_FORMAT);
  end;
  SetLength(FPredA, PRED_WINDOW + PRED_HISTORY);
  SetLength(FPredB, PRED_WINDOW + PRED_HISTORY);
  SetLength(FAdaptA, PRED_WINDOW + PRED_HISTORY);
  SetLength(FAdaptB, PRED_WINDOW + PRED_HISTORY);
  Flush;
end;

destructor TApeEncPredictor.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FNN) do FNN[I].Free;
  inherited;
end;

procedure TApeEncPredictor.Flush;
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

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function TApeEncPredictor.Compress(AValue, AOther: Integer): Integer;

  { the sign of a value, turned round: 1 below zero, -1 above, 0 at zero }
  function Turn(AOf: Integer): Integer; inline;
  begin
    if AOf = 0 then Result := 0
    else Result := ((SarLongint(AOf, 30)) and 2) - 1;
  end;

var
  A, B, P, PredA, PredB, Dir, T: Integer;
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

  { a first-order filter over each of the two channels }
  T := Integer(FFilterA * 31);
  A := Integer(AValue - SarLongint(T, 5));
  FFilterA := AValue;
  T := Integer(FFilterB * 31);
  B := Integer(AOther - SarLongint(T, 5));
  FFilterB := AOther;

  { the last value of this channel and its step; the other channel and its step }
  FPredA[P] := FLastA;
  FPredA[P - 1] := Integer(FPredA[P] - FPredA[P - 1]);
  FPredB[P] := B;
  FPredB[P - 1] := Integer(FPredB[P] - FPredB[P - 1]);

  PredA := Integer(FPredA[P] * FMA[0] + FPredA[P - 1] * FMA[1] + FPredA[P - 2] * FMA[2] + FPredA[P - 3] * FMA[3]);
  PredB := Integer(FPredB[P] * FMB[0] + FPredB[P - 1] * FMB[1] + FPredB[P - 2] * FMB[2] + FPredB[P - 3] * FMB[3]
    + FPredB[P - 4] * FMB[4]);
  T := Integer(PredA + SarLongint(PredB, 1));
  Result := Integer(A - SarLongint(T, 10));

  FAdaptA[P] := Turn(FPredA[P]);
  FAdaptA[P - 1] := Turn(FPredA[P - 1]);
  FAdaptB[P] := Turn(FPredB[P]);
  FAdaptB[P - 1] := Turn(FPredB[P - 1]);

  Dir := Ord(Result < 0) - Ord(Result > 0);
  FMA[0] := Integer(FMA[0] + FAdaptA[P] * Dir);
  FMA[1] := Integer(FMA[1] + FAdaptA[P - 1] * Dir);
  FMA[2] := Integer(FMA[2] + FAdaptA[P - 2] * Dir);
  FMA[3] := Integer(FMA[3] + FAdaptA[P - 3] * Dir);
  FMB[0] := Integer(FMB[0] + FAdaptB[P] * Dir);
  FMB[1] := Integer(FMB[1] + FAdaptB[P - 1] * Dir);
  FMB[2] := Integer(FMB[2] + FAdaptB[P - 2] * Dir);
  FMB[3] := Integer(FMB[3] + FAdaptB[P - 3] * Dir);
  FMB[4] := Integer(FMB[4] + FAdaptB[P - 4] * Dir);
  FLastA := A;

  { the adaptive filters, the longest first }
  for I := 0 to FNNCount - 1 do
    Result := FNN[I].Compress(Result);

  Inc(FPos);
  Inc(FIndex);
end;
{$pop}

{ ---- TApeWriter ---- }

constructor TApeWriter.Create(AStream: TStream; ARate, AChannels, ABits, ALevel: Integer; AExpectedFrames: Int64);
var
  I: Integer;
begin
  if (AChannels < 1) or (AChannels > 2) or ((ABits <> 16) and (ABits <> 24)) or (ARate <= 0) then
    raise EWriterError.Create(ERR_FORMAT);
  case ALevel of
    APE_LEVEL_FAST, APE_LEVEL_NORMAL, APE_LEVEL_HIGH, APE_LEVEL_EXTRA_HIGH: ;
  else
    raise EWriterError.Create(ERR_FORMAT);
  end;
  FLevel := ALevel;
  FBlocksPerFrame := ApeBlocksPerFrame(ALevel);
  FExpectedFrames := AExpectedFrames;
  for I := 0 to AChannels - 1 do
    FPred[I] := TApeEncPredictor.Create(ALevel);
  SetLength(FX, FBlocksPerFrame);
  if AChannels = 2 then SetLength(FY, FBlocksPerFrame);
  SetLength(FPending, FBlocksPerFrame * AChannels * (ABits div 8));
  MDInit(FMd5, MD_VERSION_5);
  inherited Create(AStream, ARate, AChannels, ABits, 0);
end;

destructor TApeWriter.Destroy;
begin
  FPred[0].Free;
  FPred[1].Free;
  inherited;
end;

procedure TApeWriter.SetApeTag(const ATag: TBytes);
begin
  FTag := ATag;
end;

procedure TApeWriter.SetId3Tag(const ATag: TBytes);
begin
  raise EWriterError.Create(ERR_FORMAT);
end;

function TApeWriter.BitsAllowed(ABits: Integer): Boolean;
begin
  Result := (ABits = 16) or (ABits = 24);
end;

function TApeWriter.TableBytes: Int64;
begin
  Result := Int64(FSlots) * 4;
end;

procedure TApeWriter.WriteHeader;
var
  Zero: array of Byte;
  Blocks: Int64;
begin
  FStart := FStream.Position;
  { a place in the table for every frame that is expected and a few more: a
    length that was a little short must not cost a move of all the frames.
    A length that is not known gets the room of some hours. Places that stay
    empty are zeros behind the last frame's. }
  if FExpectedFrames > 0 then Blocks := FExpectedFrames else Blocks := Int64(UNKNOWN_SECONDS) * FRate;
  if Blocks > MAX_BLOCKS then Blocks := MAX_BLOCKS;
  FSlots := Integer((Blocks + FBlocksPerFrame - 1) div FBlocksPerFrame) + SPARE_SLOTS;
  Zero := nil;
  SetLength(Zero, DESCRIPTOR_BYTES + HEADER_BYTES + TableBytes);
  Put(Zero[0], Length(Zero));
end;

{ ---- the range coder ---- }

procedure TApeWriter.PutC(AValue: Cardinal);
begin
  if FOutLen >= Length(FOut) then SetLength(FOut, Length(FOut) * 2 + 65536);
  FOut[FOutLen] := Byte(AValue and $FF);
  Inc(FOutLen);
end;

{ a number of 32 bits, the highest byte first }
procedure TApeWriter.PutWord(AValue: Cardinal);
begin
  PutC(AValue shr 24);
  PutC(AValue shr 16);
  PutC(AValue shr 8);
  PutC(AValue);
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic of the range coder

procedure TApeWriter.Normalize;
var
  I: Cardinal;
begin
  while FRange <= RANGE_BOTTOM do
  begin
    if FLow < (Cardinal($FF) shl RANGE_SHIFT) then
    begin
      { no carry can reach the byte held back any more }
      PutC(FHold);
      for I := 1 to FHelp do PutC($FF);
      FHelp := 0;
      FHold := Byte(FLow shr RANGE_SHIFT);
    end
    else if (FLow and RANGE_TOP) <> 0 then
    begin
      { a carry: the byte held back grows by one, the bytes behind it turn to zero }
      PutC(Cardinal(FHold) + 1);
      for I := 1 to FHelp do PutC(0);
      FHelp := 0;
      FHold := Byte(FLow shr RANGE_SHIFT);
    end
    else
      Inc(FHelp);
    FLow := Cardinal(FLow shl 8) and (RANGE_TOP - 1);
    FRange := Cardinal(FRange shl 8);
  end;
end;

{ one of the 64 elements of the model }
procedure TApeWriter.EncodeFast(AWidth, ATotal: Cardinal);
var
  T: Cardinal;
begin
  Normalize;
  T := FRange shr 16;
  FRange := Cardinal(T * AWidth);
  FLow := Cardinal(FLow + Cardinal(T * ATotal));
end;

{ a number of 16 bits as it is }
procedure TApeWriter.EncodeDirect(AValue: Cardinal);
begin
  Normalize;
  FRange := FRange shr 16;
  FLow := Cardinal(FLow + Cardinal(FRange * AValue));
end;

procedure TApeWriter.EncodeValue(AValue: Integer; var AKSum: Cardinal);
var
  N, Over64: Int64;
  Pivot, Overflow, Base, Bits, Shift, Split, T: Cardinal;
begin
  { even numbers are the values at and below zero, odd ones those above }
  if AValue > 0 then N := Int64(AValue) * 2 - 1 else N := -Int64(AValue) * 2;

  { the value is stored as how many times the pivot is in it, and the rest }
  Pivot := AKSum div 32;
  if Pivot < 1 then Pivot := 1;
  Over64 := N div Pivot;
  if Over64 > Int64(High(Cardinal)) then
  begin
    { too many times: counted with a fixed pivot, and a sign that says so }
    Pivot := OVERFLOW_PIVOT;
    Overflow := Cardinal(N div Pivot);
    EncodeFast(RANGE_WIDTH[MODEL_ELEMENTS - 1], RANGE_TOTAL[MODEL_ELEMENTS - 1]);
    EncodeDirect((OVERFLOW_SIGNAL shr 16) and $FFFF);
    EncodeDirect(OVERFLOW_SIGNAL and $FFFF);
  end
  else
    Overflow := Cardinal(Over64);
  Base := Cardinal(N - Int64(Overflow) * Pivot);

  AKSum := Cardinal(AKSum + Cardinal((N + 1) div 2) - ((AKSum + 16) shr 5));

  if Overflow < MODEL_ELEMENTS - 1 then
    EncodeFast(RANGE_WIDTH[Overflow], RANGE_TOTAL[Overflow])
  else
  begin
    { the last element: the count follows as two numbers of 16 bit }
    EncodeFast(RANGE_WIDTH[MODEL_ELEMENTS - 1], RANGE_TOTAL[MODEL_ELEMENTS - 1]);
    EncodeDirect((Overflow shr 16) and $FFFF);
    EncodeDirect(Overflow and $FFFF);
  end;

  if Pivot >= 65536 then
  begin
    { a pivot above 16 bit is stored in two parts }
    Bits := 0;
    while (Pivot shr Bits) > 0 do Inc(Bits);
    if Bits >= 16 then Shift := Bits - 16 else Shift := 0;
    Split := Cardinal(1) shl Shift;
    Normalize;
    T := FRange div ((Pivot div Split) + 1);
    FRange := T;
    FLow := Cardinal(FLow + Cardinal(T * (Base div Split)));
    Normalize;
    T := FRange div Split;
    FRange := T;
    FLow := Cardinal(FLow + Cardinal(T * (Base mod Split)));
  end
  else
  begin
    Normalize;
    T := FRange div Pivot;
    FRange := T;
    FLow := Cardinal(FLow + Cardinal(T * Base));
  end;
end;

{ the bytes the coder still holds, and those a reader needs behind them }
procedure TApeWriter.FinishRange;
var
  T, I: Cardinal;
begin
  Normalize;
  T := (FLow shr RANGE_SHIFT) + 1;
  if T > $FF then
  begin
    PutC(Cardinal(FHold) + 1);
    for I := 1 to FHelp do PutC(0);
  end
  else
  begin
    PutC(FHold);
    for I := 1 to FHelp do PutC($FF);
  end;
  FHelp := 0;
  PutC(T and $FF);
  PutC(0);
  PutC(0);
  PutC(0);
end;

{$pop}

{ ---- a frame ---- }

{ The samples of a frame into FX (and FY). Returns what a frame of this kind
  leaves out: a silent channel, or two channels that are the same. }
function TApeWriter.Prepare(ABuf: PByte; ABlocks: Integer): Cardinal;
var
  I, A, B, PeakA, PeakB: Integer;
  Same: Boolean;

  function Take: Integer; inline;
  begin
    if FBits = 16 then
    begin
      Result := SmallInt(Word(ABuf[0]) or (Word(ABuf[1]) shl 8));
      Inc(ABuf, 2);
    end
    else
    begin
      Result := Integer(ABuf[0]) or (Integer(ABuf[1]) shl 8) or (Integer(ShortInt(ABuf[2])) * 65536);
      Inc(ABuf, 3);
    end;
  end;

begin
  Result := 0;
  PeakA := 0;
  PeakB := 0;
  if FChannels = 2 then
  begin
    Same := True;
    for I := 0 to ABlocks - 1 do
    begin
      A := Take;
      B := Take;
      if Abs(A) > PeakA then PeakA := Abs(A);
      if Abs(B) > PeakB then PeakB := Abs(B);
      { stored as mean and difference }
      FY[I] := B - A;
      FX[I] := A + FY[I] div 2;
      if FY[I] <> 0 then Same := False;
    end;
    { only a 16-bit frame says what it leaves out }
    if FBits = 16 then
    begin
      if PeakB = 0 then Result := Result or SPECIAL_LEFT_SILENCE;
      if PeakA = 0 then Result := Result or SPECIAL_RIGHT_SILENCE;
      if Same then Result := Result or SPECIAL_PSEUDO_STEREO;
    end;
  end
  else
  begin
    for I := 0 to ABlocks - 1 do
    begin
      A := Take;
      if Abs(A) > PeakA then PeakA := Abs(A);
      FX[I] := A;
    end;
    if (FBits = 16) and (PeakA = 0) then Result := SPECIAL_LEFT_SILENCE;
  end;
end;

procedure TApeWriter.EncodeFrame(ABlocks: Integer);
var
  Special, Check: Cardinal;
  I, LastX: Integer;
  Silent, OneOnly: Boolean;
begin
  if Int64(FFrames) * FBlocksPerFrame + ABlocks > MAX_BLOCKS then raise EWriterError.Create(ERR_TOO_LONG);
  FOutLen := 0;
  Special := Prepare(@FPending[0], ABlocks);

  { the checksum of the samples as they came in; its highest bit says that
    the frame leaves something out }
  Check := crc32(crc32(0, nil, 0), @FPending[0], Cardinal(ABlocks) * Cardinal(FrameBytes)) shr 1;
  if Special <> 0 then
  begin
    PutWord(Check or RANGE_TOP);
    PutWord(Special);
  end
  else
    PutWord(Check);

  for I := 0 to FChannels - 1 do FPred[I].Flush;
  FKSum[0] := 16384;
  FKSum[1] := 16384;
  FLow := 0;
  FRange := RANGE_TOP;
  FHold := 0;
  FHelp := 0;

  if FChannels = 2 then
  begin
    Silent := ((Special and SPECIAL_LEFT_SILENCE) <> 0) and ((Special and SPECIAL_RIGHT_SILENCE) <> 0);
    OneOnly := (Special and SPECIAL_PSEUDO_STEREO) <> 0;
    if Silent then
      { nothing is stored }
    else if OneOnly then
      for I := 0 to ABlocks - 1 do
        EncodeValue(FPred[0].Compress(FX[I], 0), FKSum[0])
    else
    begin
      LastX := 0;
      for I := 0 to ABlocks - 1 do
      begin
        EncodeValue(FPred[1].Compress(FY[I], LastX), FKSum[1]);
        EncodeValue(FPred[0].Compress(FX[I], FY[I]), FKSum[0]);
        LastX := FX[I];
      end;
    end;
  end
  else if (Special and SPECIAL_LEFT_SILENCE) = 0 then
    for I := 0 to ABlocks - 1 do
      EncodeValue(FPred[0].Compress(FX[I], 0), FKSum[0]);

  FinishRange;
  FLastBlocks := ABlocks;
  StoreFrame;
end;

{ ABytes bytes of the stream (a multiple of four) into the file: every word
  turned round }
procedure TApeWriter.WriteWords(ABuf: PByte; ABytes: Integer);
var
  I: Integer;
begin
  if ABytes <= 0 then Exit;
  if Length(FWordBuf) < ABytes then SetLength(FWordBuf, ABytes);
  I := 0;
  while I < ABytes do
  begin
    FWordBuf[I] := ABuf[I + 3];
    FWordBuf[I + 1] := ABuf[I + 2];
    FWordBuf[I + 2] := ABuf[I + 1];
    FWordBuf[I + 3] := ABuf[I];
    Inc(I, 4);
  end;
  MDUpdate(FMd5, FWordBuf[0], ABytes);
  Put(FWordBuf[0], ABytes);
  Inc(FWritten, ABytes);
end;

{ the frame in FOut joins the stream }
procedure TApeWriter.StoreFrame;
var
  Pos, Take, Whole: Integer;
begin
  if FFrames >= Length(FStarts) then SetLength(FStarts, Length(FStarts) * 2 + 1024);
  FStarts[FFrames] := FStreamBytes;
  Inc(FFrames);
  Inc(FStreamBytes, FOutLen);

  Pos := 0;
  { the bytes that waited for their word first }
  if FCarryLen > 0 then
  begin
    Take := 4 - FCarryLen;
    if Take > FOutLen then Take := FOutLen;
    Move(FOut[0], FCarry[FCarryLen], Take);
    Inc(FCarryLen, Take);
    Pos := Take;
    if FCarryLen < 4 then Exit;
    WriteWords(@FCarry[0], 4);
    FCarryLen := 0;
  end;
  Whole := ((FOutLen - Pos) div 4) * 4;
  WriteWords(@FOut[Pos], Whole);
  Inc(Pos, Whole);
  FCarryLen := FOutLen - Pos;
  if FCarryLen > 0 then Move(FOut[Pos], FCarry[0], FCarryLen);
end;

procedure TApeWriter.WriteSound(ABuf: PByte; ABytes: Integer);
var
  Full, Take: Integer;
begin
  Full := FBlocksPerFrame * FrameBytes;
  while ABytes > 0 do
  begin
    Take := Full - FPendingBytes;
    if Take > ABytes then Take := ABytes;
    Move(ABuf^, FPending[FPendingBytes], Take);
    Inc(FPendingBytes, Take);
    Inc(ABuf, Take);
    Dec(ABytes, Take);
    if FPendingBytes = Full then
    begin
      EncodeFrame(FBlocksPerFrame);
      FPendingBytes := 0;
    end;
  end;
end;

{ AMore bytes of room in front of the frames: they move back in the file }
procedure TApeWriter.MakeRoom(AMore: Int64);
var
  Buf: array of Byte;
  First, Left, From: Int64;
  Take: Integer;
begin
  First := FStart + DESCRIPTOR_BYTES + HEADER_BYTES + TableBytes;
  Buf := nil;
  SetLength(Buf, MOVE_CHUNK);
  Left := FWritten;
  { from the end, so nothing is written over before it is read }
  while Left > 0 do
  begin
    Take := MOVE_CHUNK;
    if Take > Left then Take := Integer(Left);
    From := First + Left - Take;
    FStream.Position := From;
    FStream.ReadBuffer(Buf[0], Take);
    FStream.Position := From + AMore;
    FStream.WriteBuffer(Buf[0], Take);
    Dec(Left, Take);
  end;
end;

procedure TApeWriter.FinishFile;
var
  D: array[0..DESCRIPTOR_BYTES - 1] of Byte;
  H: array[0..HEADER_BYTES - 1] of Byte;
  Table: array of Byte;
  Digest: TMDDigest;
  First, EndPos: Int64;
  I: Integer;
  V: Cardinal;

  procedure Set16(var B: array of Byte; AAt: Integer; AValue: Cardinal);
  begin
    B[AAt] := Byte(AValue and $FF);
    B[AAt + 1] := Byte((AValue shr 8) and $FF);
  end;

  procedure Set32(var B: array of Byte; AAt: Integer; AValue: Cardinal);
  begin
    Set16(B, AAt, AValue and $FFFF);
    Set16(B, AAt + 2, AValue shr 16);
  end;

begin
  if FPendingBytes > 0 then
  begin
    EncodeFrame(FPendingBytes div FrameBytes);
    FPendingBytes := 0;
  end;
  if FFrames = 0 then raise EWriterError.Create(ERR_EMPTY);

  { the last word of the stream, filled with zeros; a whole word of zeros
    when the stream ends at a word }
  FillChar(FCarry[FCarryLen], 4 - FCarryLen, 0);
  WriteWords(@FCarry[0], 4);
  FCarryLen := 0;

  { more frames than the table has room for: the frames move back }
  if FFrames > FSlots then
  begin
    MakeRoom(Int64(FFrames - FSlots) * 4);
    FMoved := True;
    FSlots := FFrames;
  end;
  First := FStart + DESCRIPTOR_BYTES + HEADER_BYTES + TableBytes;
  EndPos := First + FWritten;

  { where each frame begins, counted from the start of the file; a number
    that passes 32 bits starts again from zero }
  Table := nil;
  SetLength(Table, TableBytes);
  for I := 0 to FFrames - 1 do
  begin
    V := Cardinal((First - FStart + FStarts[I]) and $FFFFFFFF);
    Set32(Table, I * 4, V);
  end;

  FillChar(H, SizeOf(H), 0);
  Set16(H, 0, FLevel);
  Set16(H, 2, FLAG_CREATE_WAV_HEADER);
  Set32(H, 4, FBlocksPerFrame);
  Set32(H, 8, FLastBlocks);
  Set32(H, 12, FFrames);
  Set16(H, 16, FBits);
  Set16(H, 18, FChannels);
  Set32(H, 20, FRate);

  { the MD5 of the frames, the header and the table }
  MDUpdate(FMd5, H[0], HEADER_BYTES);
  MDUpdate(FMd5, Table[0], Length(Table));
  MDFinal(FMd5, Digest);

  FillChar(D, SizeOf(D), 0);
  D[0] := Ord('M');
  D[1] := Ord('A');
  D[2] := Ord('C');
  D[3] := Ord(' ');
  Set16(D, 4, FILE_VERSION);
  { (6: the version of the program that made the file - none is named) }
  Set32(D, 8, DESCRIPTOR_BYTES);
  Set32(D, 12, HEADER_BYTES);
  Set32(D, 16, Cardinal(TableBytes));
  Set32(D, 20, 0);
  Set32(D, 24, Cardinal(FWritten and $FFFFFFFF));
  Set32(D, 28, Cardinal(FWritten shr 32));
  Set32(D, 32, 0);
  Move(Digest[0], D[36], 16);

  FStream.Position := FStart;
  Put(D[0], DESCRIPTOR_BYTES);
  Put(H[0], HEADER_BYTES);
  Put(Table[0], Length(Table));
  FStream.Position := EndPos;
  if Length(FTag) > 0 then Put(FTag[0], Length(FTag));
end;

end.
