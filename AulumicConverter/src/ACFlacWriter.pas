unit ACFlacWriter;

{ ==============================================================================
  Aulumic Converter - ACFlacWriter
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The writer of FLAC files: a FLAC encoder. It follows the format as RFC 9639
  describes it and is written from that description; no code of another
  encoder is in it.

  A file is: the STREAMINFO block (rate, channels, bits, the number of
  samples and the MD5 of the sound, put in when the file is finished), an
  empty comment block, a seek table (a point about every ten seconds), room
  for tags, and the frames. A frame holds BLOCK_SIZE samples of every
  channel; the last one holds what is left.

  For each channel of a frame the smallest of these is taken:
    a constant              all samples are the same
    a fixed predictor       orders 0 - 4
    a linear predictor      its order chosen from what the predictors of every
                            order leave over (levels 3 and up)
    the samples as they are when nothing is smaller
  with the rest left by the predictor in Rice codes, in as many partitions as
  make it smallest. Samples whose lowest bits are all zero are stored without
  them. Two channels are stored as left / right, left / side, side / right or
  mid / side, whichever is smallest (not at levels 0 and 3).

  The level (0 - 8) only decides how much is tried: every level gives a file
  that decodes to the same samples. 16 and 24 bit, one to eight channels.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, md5, ACWriters;

const
  FLAC_LEVEL_MIN = 0;
  FLAC_LEVEL_MAX = 8;
  FLAC_LEVEL_DEFAULT = 5;
  FLAC_MAX_CHANNELS = 8;
  FLAC_VENDOR = 'Aulumic Converter';

type
  TSeekPoint = record
    Sample, Offset: Int64;
    Frames: Integer;
  end;

  { what was found to be the smallest form of one channel of a frame }
  TSubKind = (skConstant, skVerbatim, skFixed, skLpc);
  TSubPlan = record
    Kind: TSubKind;
    Bps: Integer;              // bits of a sample, without the wasted ones
    Wasted: Integer;
    Order: Integer;
    Precision, Shift: Integer;
    Coefs: array[0..31] of Integer;
    PartOrder: Integer;
    Rice2: Boolean;
    Params: array[0..255] of Byte;
    Bits: Int64;               // an upper limit of its size
  end;

  { TFlacWriter }

  TFlacWriter = class(TPcmWriter)
  private
    FLevel: Integer;
    FMaxLpc, FMaxPart: Integer;
    FMidSide, FEveryOrder: Boolean;
    FExpectedFrames: Int64;
    { the sound not yet in a frame }
    FPending: array of Byte;
    FPendingBytes: Integer;
    { the channels of the frame being made; two more for mid and side }
    FChan: array[0..FLAC_MAX_CHANNELS + 1] of array of Integer;
    FWork, FRes: array of Integer;
    FWindow: array of Double;
    FWindowFor: Integer;
    FWindowed: array of Double;
    FSums: array of QWord;
    FFrameNo: Cardinal;
    FSamplesDone: Int64;
    FMinFrame, FMaxFrame: Cardinal;
    FMd5: TMDContext;
    FRegionPos, FFirstFrame: Int64;   // the seek table and the room behind it
    FSlots: Integer;
    FPoints: array of TSeekPoint;
    FPointCount: Integer;
    FNextPoint: Int64;
    { the comment block and the picture blocks of the new file (their contents) }
    FComment: TBytes;
    FPictures: array of TBytes;
    { the bits of the frame being written }
    FOut: array of Byte;
    FOutLen: Integer;
    FAcc: QWord;
    FAccBits: Integer;
    procedure PutBits(AValue: QWord; ACount: Integer);
    procedure PutSigned(AValue: Int64; ACount: Integer);
    procedure PutUnary(AZeros: Cardinal);
    procedure FlushBits;
    procedure BlockHeader(AType: Integer; ALast: Boolean; ALength: Integer);
    procedure WriteStreamInfo;
    procedure MakeWindow(ACount: Integer);
    function RiceCost(const ARes: array of Integer; ACount, AOrder: Integer; var APlan: TSubPlan): Int64;
    function TryLpc(const S: array of Integer; ACount, ABps, AOrder: Integer; const ALp: array of Double;
      var APlan: TSubPlan): Boolean;
    procedure Analyse(const ASamples: array of Integer; ACount, ABps: Integer; out APlan: TSubPlan);
    procedure PutSubframe(const ASamples: array of Integer; ACount: Integer; const APlan: TSubPlan);
    procedure EncodeFrame(ACount: Integer);
  protected
    procedure WriteHeader; override;
    procedure WriteSound(ABuf: PByte; ABytes: Integer); override;
    procedure FinishFile; override;
  public
    { ALevel: FLAC_LEVEL_MIN .. FLAC_LEVEL_MAX. AExpectedFrames: how long the
      sound will be (-1: not known), for the size of the seek table. AStream
      must allow going back. }
    constructor Create(AStream: TStream; ARate, AChannels, ABits, ALevel: Integer; AExpectedFrames: Int64);
    { With tags. AComment: the content of a comment block (empty: a block
      without fields is written). APictures: the contents of picture blocks.
      A block too large for a FLAC file is refused. }
    constructor CreateTagged(AStream: TStream; ARate, AChannels, ABits, ALevel: Integer; AExpectedFrames: Int64;
      const AComment: TBytes; const APictures: array of TBytes);
  end;

implementation

uses
  Math;

const
  BLOCK_SIZE = 4096;
  SEEK_SECONDS = 10;
  MAX_SEEK_SLOTS = 4000;
  UNKNOWN_SEEK_SLOTS = 600;
  TAG_ROOM = 4096;
  POINT_BYTES = 18;
  MAX_FIXED = 4;
  MAX_LPC = 32;
  LPC_PRECISION = 14;
  MAX_SHIFT = 15;
  RICE_MAX = 14;
  RICE2_MAX = 30;
  BLOCK_STREAMINFO = 0;
  BLOCK_PADDING = 1;
  BLOCK_SEEKTABLE = 3;
  BLOCK_COMMENT = 4;
  BLOCK_PICTURE = 6;
  BLOCK_MAX = (1 shl 24) - 1;
  ERR_BLOCK = 'A tag or picture too large for a FLAC file.';

  { per level: the highest order of the linear predictor (0: fixed
    predictors only), the most partitions as a power of two, mid / side }
  LEVEL_LPC: array[0..8] of Integer = (0, 0, 0, 6, 8, 8, 8, 12, 12);
  LEVEL_PART: array[0..8] of Integer = (3, 3, 4, 4, 4, 5, 6, 6, 6);
  LEVEL_MS: array[0..8] of Boolean = (False, True, True, False, True, True, True, True, True);

var
  Crc8Table: array[0..255] of Byte;
  Crc16Table: array[0..255] of Word;

procedure MakeCrcTables;
var
  I, J: Integer;
  C8: Byte;
  C16: Word;
begin
  for I := 0 to 255 do
  begin
    C8 := I;
    C16 := I shl 8;
    for J := 0 to 7 do
    begin
      if (C8 and $80) <> 0 then C8 := Byte((C8 shl 1) and $FF) xor $07 else C8 := Byte((C8 shl 1) and $FF);
      if (C16 and $8000) <> 0 then C16 := Word((C16 shl 1) and $FFFF) xor $8005 else C16 := Word((C16 shl 1) and $FFFF);
    end;
    Crc8Table[I] := C8;
    Crc16Table[I] := C16;
  end;
end;

{ a signed number as an unsigned one: 0, -1, 1, -2 ... become 0, 1, 2, 3 ... }
function Fold(V: Integer): Cardinal; inline;
begin
  if V >= 0 then Result := Cardinal(V) shl 1
  else Result := (Cardinal(-(Int64(V) + 1)) shl 1) or 1;
end;

function SarInt64By(V: Int64; AShift: Integer): Int64; inline;
begin
  Result := SarInt64(V, AShift);
end;

{ TFlacWriter }

constructor TFlacWriter.Create(AStream: TStream; ARate, AChannels, ABits, ALevel: Integer; AExpectedFrames: Int64);
begin
  if (AChannels > FLAC_MAX_CHANNELS) or ((ABits <> 16) and (ABits <> 24)) or (ARate > 1048575) then
    raise EWriterError.Create('A format a FLAC file cannot be written in.');
  FLevel := EnsureRange(ALevel, FLAC_LEVEL_MIN, FLAC_LEVEL_MAX);
  FMaxLpc := LEVEL_LPC[FLevel];
  FMaxPart := LEVEL_PART[FLevel];
  FMidSide := LEVEL_MS[FLevel];
  FEveryOrder := FLevel = FLAC_LEVEL_MAX;
  FExpectedFrames := AExpectedFrames;
  FMinFrame := High(Cardinal);
  FMaxFrame := 0;
  MDInit(FMd5, MD_VERSION_5);
  inherited Create(AStream, ARate, AChannels, ABits, 0);
end;

constructor TFlacWriter.CreateTagged(AStream: TStream; ARate, AChannels, ABits, ALevel: Integer;
  AExpectedFrames: Int64; const AComment: TBytes; const APictures: array of TBytes);
var
  I: Integer;
begin
  if Length(AComment) > BLOCK_MAX then raise EWriterError.Create(ERR_BLOCK);
  FComment := AComment;
  SetLength(FPictures, Length(APictures));
  for I := 0 to High(APictures) do
  begin
    if (Length(APictures[I]) = 0) or (Length(APictures[I]) > BLOCK_MAX) then raise EWriterError.Create(ERR_BLOCK);
    FPictures[I] := APictures[I];
  end;
  Create(AStream, ARate, AChannels, ABits, ALevel, AExpectedFrames);
end;

{ --- bits ------------------------------------------------------------------ }

procedure TFlacWriter.PutBits(AValue: QWord; ACount: Integer);
begin
  if ACount <= 0 then Exit;
  { at most 7 bits wait, so 56 more fit }
  if ACount > 32 then
  begin
    PutBits(AValue shr 32, ACount - 32);
    PutBits(AValue and $FFFFFFFF, 32);
    Exit;
  end;
  FAcc := (FAcc shl ACount) or (AValue and ((QWord(1) shl ACount) - 1));
  Inc(FAccBits, ACount);
  if FOutLen + 8 > Length(FOut) then SetLength(FOut, Length(FOut) * 2 + 65536);
  while FAccBits >= 8 do
  begin
    Dec(FAccBits, 8);
    FOut[FOutLen] := Byte((FAcc shr FAccBits) and $FF);
    Inc(FOutLen);
  end;
end;

procedure TFlacWriter.PutSigned(AValue: Int64; ACount: Integer);
begin
  PutBits(QWord(AValue) and ((QWord(1) shl ACount) - 1), ACount);
end;

procedure TFlacWriter.PutUnary(AZeros: Cardinal);
begin
  while AZeros >= 32 do
  begin
    PutBits(0, 32);
    Dec(AZeros, 32);
  end;
  PutBits(1, AZeros + 1);
end;

procedure TFlacWriter.FlushBits;
begin
  if FAccBits > 0 then PutBits(0, 8 - FAccBits);
end;

{ --- the blocks in front of the sound --------------------------------------- }

procedure TFlacWriter.BlockHeader(AType: Integer; ALast: Boolean; ALength: Integer);
var
  B: array[0..3] of Byte;
begin
  B[0] := AType;
  if ALast then B[0] := B[0] or $80;
  B[1] := (ALength shr 16) and $FF;
  B[2] := (ALength shr 8) and $FF;
  B[3] := ALength and $FF;
  Put(B, 4);
end;

procedure TFlacWriter.WriteStreamInfo;
var
  Digest: TMDDigest;
  MinF, MaxF: Cardinal;
  Ctx: TMDContext;
begin
  MinF := FMinFrame;
  MaxF := FMaxFrame;
  if MaxF = 0 then MinF := 0;
  FOutLen := 0;
  FAcc := 0;
  FAccBits := 0;
  PutBits(BLOCK_SIZE, 16);
  PutBits(BLOCK_SIZE, 16);
  PutBits(MinF and $FFFFFF, 24);
  PutBits(MaxF and $FFFFFF, 24);
  PutBits(FRate, 20);
  PutBits(FChannels - 1, 3);
  PutBits(FBits - 1, 5);
  PutBits(QWord(FSamplesDone), 36);
  { the MD5 of the sound as it was handed in; the context goes on for the
    next call }
  Ctx := FMd5;
  MDFinal(Ctx, Digest);
  if FSamplesDone = 0 then FillChar(Digest, SizeOf(Digest), 0);
  Put(FOut[0], FOutLen);
  Put(Digest, 16);
  FOutLen := 0;
end;

procedure TFlacWriter.WriteHeader;
var
  Vendor: AnsiString;
  Zero: array of Byte;
  Region, I: Integer;
begin
  PutTag('fLaC');
  BlockHeader(BLOCK_STREAMINFO, False, 34);
  WriteStreamInfo;

  if Length(FComment) > 0 then
  begin
    BlockHeader(BLOCK_COMMENT, False, Length(FComment));
    Put(FComment[0], Length(FComment));
  end
  else
  begin
    Vendor := FLAC_VENDOR;
    BlockHeader(BLOCK_COMMENT, False, 4 + Length(Vendor) + 4);
    PutLE32(Length(Vendor));
    Put(Vendor[1], Length(Vendor));
    PutLE32(0);
  end;
  for I := 0 to High(FPictures) do
  begin
    BlockHeader(BLOCK_PICTURE, False, Length(FPictures[I]));
    Put(FPictures[I][0], Length(FPictures[I]));
  end;

  { the seek table and the room for tags: laid out when the file is finished,
    when the points are known }
  if FExpectedFrames > 0 then
    FSlots := Min(MAX_SEEK_SLOTS, Integer(FExpectedFrames div (Int64(SEEK_SECONDS) * FRate)) + 2)
  else
    FSlots := UNKNOWN_SEEK_SLOTS;
  SetLength(FPoints, FSlots);
  FRegionPos := FStream.Position;
  Region := 4 + FSlots * POINT_BYTES + 4 + TAG_ROOM;
  Zero := nil;
  SetLength(Zero, Region);
  BlockHeader(BLOCK_PADDING, True, Region - 4);
  Put(Zero[4], Region - 4);
  FFirstFrame := FStream.Position;
end;

procedure TFlacWriter.FinishFile;
var
  EndPos: Int64;
  I, Region, Used: Integer;
  Zero: array of Byte;

  procedure BE64(V: QWord);
  begin
    V := NtoBE(V);
    Put(V, 8);
  end;

begin
  if FPendingBytes > 0 then
  begin
    EncodeFrame(FPendingBytes div (FChannels * (FBits div 8)));
    FPendingBytes := 0;
  end;
  EndPos := FStream.Position;

  FStream.Position := 8;
  WriteStreamInfo;

  FStream.Position := FRegionPos;
  Region := Integer(FFirstFrame - FRegionPos);
  Used := 0;
  if FPointCount > 0 then
  begin
    BlockHeader(BLOCK_SEEKTABLE, False, FPointCount * POINT_BYTES);
    for I := 0 to FPointCount - 1 do
    begin
      BE64(QWord(FPoints[I].Sample));
      BE64(QWord(FPoints[I].Offset));
      PutBE16(FPoints[I].Frames);
    end;
    Used := 4 + FPointCount * POINT_BYTES;
  end;
  BlockHeader(BLOCK_PADDING, True, Region - Used - 4);
  Zero := nil;
  SetLength(Zero, Region - Used - 4);
  Put(Zero[0], Length(Zero));
  FStream.Position := EndPos;
end;

{ --- the sound ------------------------------------------------------------- }

procedure TFlacWriter.WriteSound(ABuf: PByte; ABytes: Integer);
var
  BlockBytes, Take: Integer;
begin
  MDUpdate(FMd5, ABuf^, ABytes);
  BlockBytes := BLOCK_SIZE * FrameBytes;
  if Length(FPending) < BlockBytes then SetLength(FPending, BlockBytes);
  while ABytes > 0 do
  begin
    Take := Min(ABytes, BlockBytes - FPendingBytes);
    Move(ABuf^, FPending[FPendingBytes], Take);
    Inc(FPendingBytes, Take);
    Inc(ABuf, Take);
    Dec(ABytes, Take);
    if FPendingBytes = BlockBytes then
    begin
      EncodeFrame(BLOCK_SIZE);
      FPendingBytes := 0;
    end;
  end;
end;

procedure TFlacWriter.MakeWindow(ACount: Integer);
var
  I, Edge: Integer;
begin
  if FWindowFor = ACount then Exit;
  SetLength(FWindow, ACount);
  { flat in the middle half, a cosine slope at both ends }
  Edge := ACount div 4;
  for I := 0 to ACount - 1 do FWindow[I] := 1.0;
  for I := 0 to Edge - 1 do
  begin
    FWindow[I] := 0.5 - 0.5 * Cos(Pi * I / Edge);
    FWindow[ACount - 1 - I] := FWindow[I];
  end;
  FWindowFor := ACount;
end;

{ The size of ARes[0 .. ACount - AOrder - 1] (what a predictor of AOrder left
  of a block of ACount samples) in Rice codes: the partitions and their
  parameters go into APlan. The result is an upper limit in bits. }
function TFlacWriter.RiceCost(const ARes: array of Integer; ACount, AOrder: Integer; var APlan: TSubPlan): Int64;
var
  MaxPo, Po, Parts, P, I, First, Len, K, BestK, PerPart, N: Integer;
  Sum, Cost, BestCost, Total, BestTotal: QWord;
  Kmax: Integer;
  Params: array[0..255] of Byte;
begin
  { the block must split into equal parts, and the first must be longer than
    the predictor }
  MaxPo := 0;
  while (MaxPo < FMaxPart) and ((ACount and ((1 shl (MaxPo + 1)) - 1)) = 0) and
        ((ACount shr (MaxPo + 1)) > AOrder) do
    Inc(MaxPo);

  Parts := 1 shl MaxPo;
  PerPart := ACount shr MaxPo;
  if Length(FSums) < Parts then SetLength(FSums, Parts);
  I := 0;
  for P := 0 to Parts - 1 do
  begin
    Len := PerPart;
    if P = 0 then Dec(Len, AOrder);
    Sum := 0;
    for First := 1 to Len do
    begin
      Sum := Sum + Fold(ARes[I]);
      Inc(I);
    end;
    FSums[P] := Sum;
  end;

  FillChar(Params, SizeOf(Params), 0);
  BestTotal := High(QWord);
  APlan.PartOrder := 0;
  APlan.Rice2 := False;
  for Po := MaxPo downto 0 do
  begin
    Parts := 1 shl Po;
    PerPart := ACount shr Po;
    Total := 0;
    Kmax := 0;
    for P := 0 to Parts - 1 do
    begin
      N := PerPart;
      if P = 0 then Dec(N, AOrder);
      Sum := FSums[P];
      BestK := 0;
      BestCost := High(QWord);
      for K := 0 to RICE2_MAX do
      begin
        Cost := QWord(N) * QWord(K + 1) + (Sum shr K);
        if Cost < BestCost then
        begin
          BestCost := Cost;
          BestK := K;
        end
        else if (Sum shr K) = 0 then Break;
      end;
      Params[P] := BestK;
      if BestK > Kmax then Kmax := BestK;
      Total := Total + BestCost;
    end;
    if Kmax > RICE_MAX then Total := Total + QWord(Parts) * 5 else Total := Total + QWord(Parts) * 4;
    if Total < BestTotal then
    begin
      BestTotal := Total;
      APlan.PartOrder := Po;
      APlan.Rice2 := Kmax > RICE_MAX;
      Move(Params[0], APlan.Params[0], Parts);
    end;
    { the sums of the next coarser split }
    if Po > 0 then
      for P := 0 to (Parts shr 1) - 1 do
        FSums[P] := FSums[2 * P] + FSums[2 * P + 1];
  end;
  Result := Int64(BestTotal) + 6;
end;

{ A linear predictor of AOrder with the coefficients ALp, rounded to whole
  numbers: what it leaves goes into FRes and its cost into APlan. False when
  the coefficients cannot be stored or what is left does not fit. }
function TFlacWriter.TryLpc(const S: array of Integer; ACount, ABps, AOrder: Integer; const ALp: array of Double;
  var APlan: TSubPlan): Boolean;
var
  I, J, Prec, Shift, Exp, Q, Lo, Hi: Integer;
  CMax, Err, Mant: Double;
  Pred, R: Int64;
begin
  Result := False;
  Prec := LPC_PRECISION;
  { up to 17 bits a sample: kept where 32-bit arithmetic is enough to decode }
  if ABps <= 17 then
  begin
    I := 0;
    while (1 shl (I + 1)) <= AOrder do Inc(I);
    Prec := Min(Prec, 32 - ABps - I);
  end;
  if Prec < 5 then Exit;
  CMax := 0;
  for I := 0 to AOrder - 1 do
    if Abs(ALp[I]) > CMax then CMax := Abs(ALp[I]);
  if CMax <= 0 then Exit;
  Frexp(CMax, Mant, Exp);
  Shift := Prec - Exp - 1;
  if Shift > MAX_SHIFT then Shift := MAX_SHIFT;
  if Shift < 0 then Exit;
  Hi := (1 shl (Prec - 1)) - 1;
  Lo := -(1 shl (Prec - 1));
  { the rounding error of one coefficient is carried into the next }
  Err := 0;
  for I := 0 to AOrder - 1 do
  begin
    Err := Err + ALp[I] * (1 shl Shift);
    Q := EnsureRange(Round(Err), Lo, Hi);
    Err := Err - Q;
    APlan.Coefs[I] := Q;
  end;
  for I := AOrder to ACount - 1 do
  begin
    Pred := 0;
    for J := 0 to AOrder - 1 do
      Pred := Pred + Int64(APlan.Coefs[J]) * S[I - J - 1];
    R := Int64(S[I]) - SarInt64By(Pred, Shift);
    if (R > High(Integer)) or (R <= Low(Integer)) then Exit;
    FRes[I - AOrder] := Integer(R);
  end;
  APlan.Kind := skLpc;
  APlan.Order := AOrder;
  APlan.Precision := Prec;
  APlan.Shift := Shift;
  APlan.Bits := RiceCost(FRes, ACount, AOrder, APlan) + Int64(AOrder) * (ABps + Prec) + 9;
  Result := True;
end;

{ The smallest form of one channel of a frame }
procedure TFlacWriter.Analyse(const ASamples: array of Integer; ACount, ABps: Integer; out APlan: TSubPlan);
var
  I, J, Order, BestOrder, MaxOrder, Wasted: Integer;
  AnyBits: Cardinal;
  Same: Boolean;
  SumAbs: array[0..MAX_FIXED] of QWord;
  D: array[0..MAX_FIXED] of Int64;
  Prev: array[0..MAX_FIXED] of Int64;
  Plan: TSubPlan;
  Auto: array[0..MAX_LPC] of Double;
  Lpc: array[0..MAX_LPC - 1] of Double;
  Tmp: array[0..MAX_LPC - 1] of Double;
  LpOf: array[0..MAX_LPC - 1, 0..MAX_LPC - 1] of Double;
  ErrOf: array[0..MAX_LPC - 1] of Double;
  Err, R, V, BitsEst, BestEst: Double;
  Orders, Limit: Integer;

  procedure Keep(const P: TSubPlan);
  begin
    if P.Bits < APlan.Bits then APlan := P;
  end;

  procedure FixedOrder(AOrder: Integer);
  var
    K: Integer;
    A, B, C, E, F: Int64;
  begin
    for K := AOrder to ACount - 1 do
    begin
      A := FWork[K];
      case AOrder of
        0: F := A;
        1: F := A - FWork[K - 1];
        2: begin B := FWork[K - 1]; C := FWork[K - 2]; F := A - 2 * B + C; end;
        3: begin B := FWork[K - 1]; C := FWork[K - 2]; E := FWork[K - 3]; F := A - 3 * B + 3 * C - E; end;
      else
        F := A - 4 * Int64(FWork[K - 1]) + 6 * Int64(FWork[K - 2]) - 4 * Int64(FWork[K - 3]) + FWork[K - 4];
      end;
      FRes[K - AOrder] := Integer(F);
    end;
  end;

begin
  APlan := Default(TSubPlan);
  if Length(FWork) < ACount then
  begin
    SetLength(FWork, ACount);
    SetLength(FRes, ACount);
    SetLength(FWindowed, ACount);
  end;

  { all the same? and the low bits that are zero in every sample }
  Same := True;
  AnyBits := 0;
  for I := 0 to ACount - 1 do
  begin
    AnyBits := AnyBits or Cardinal(ASamples[I]);
    if ASamples[I] <> ASamples[0] then Same := False;
  end;
  if Same then
  begin
    APlan.Kind := skConstant;
    APlan.Bps := ABps;
    APlan.Bits := ABps + 8;
    Exit;
  end;
  Wasted := 0;
  while ((AnyBits shr Wasted) and 1) = 0 do Inc(Wasted);
  for I := 0 to ACount - 1 do FWork[I] := SarLongint(ASamples[I], Wasted);
  Dec(ABps, Wasted);

  APlan.Kind := skVerbatim;
  APlan.Bps := ABps;
  APlan.Wasted := Wasted;
  APlan.Bits := Int64(ACount) * ABps + 8 + Wasted;
  if ACount <= MAX_FIXED then Exit;

  { the fixed predictors: the order that leaves the least }
  for Order := 0 to MAX_FIXED do
  begin
    SumAbs[Order] := 0;
    Prev[Order] := 0;
  end;
  for I := 0 to ACount - 1 do
  begin
    D[0] := FWork[I];
    for Order := 1 to MAX_FIXED do
      D[Order] := D[Order - 1] - Prev[Order - 1];
    for Order := 0 to MAX_FIXED do
    begin
      Prev[Order] := D[Order];
      if I >= MAX_FIXED then SumAbs[Order] := SumAbs[Order] + QWord(Abs(D[Order]));
    end;
  end;
  BestOrder := 0;
  for Order := 1 to MAX_FIXED do
    if SumAbs[Order] < SumAbs[BestOrder] then BestOrder := Order;
  { what a predictor of order 4 leaves of samples of 25 bits has 29 }
  Plan := APlan;
  Plan.Kind := skFixed;
  Plan.Order := BestOrder;
  FixedOrder(BestOrder);
  Plan.Bits := RiceCost(FRes, ACount, BestOrder, Plan) + Int64(BestOrder) * ABps + 8 + Wasted;
  Keep(Plan);

  { the linear predictors }
  MaxOrder := Min(FMaxLpc, MAX_LPC);
  if (MaxOrder = 0) or (ACount <= 4 * MaxOrder) then Exit;
  MakeWindow(ACount);
  FillChar(Auto, SizeOf(Auto), 0);
  FillChar(Tmp, SizeOf(Tmp), 0);
  FillChar(ErrOf, SizeOf(ErrOf), 0);
  FillChar(LpOf, SizeOf(LpOf), 0);
  for I := 0 to ACount - 1 do FWindowed[I] := FWork[I] * FWindow[I];
  for J := 0 to MaxOrder do
  begin
    V := 0;
    for I := J to ACount - 1 do V := V + FWindowed[I] * FWindowed[I - J];
    Auto[J] := V;
  end;
  if Auto[0] <= 0 then Exit;
  Err := Auto[0];
  FillChar(Lpc, SizeOf(Lpc), 0);
  Orders := 0;
  for I := 0 to MaxOrder - 1 do
  begin
    R := -Auto[I + 1];
    for J := 0 to I - 1 do R := R - Lpc[J] * Auto[I - J];
    R := R / Err;
    Lpc[I] := R;
    for J := 0 to I - 1 do Tmp[J] := Lpc[J];
    for J := 0 to I - 1 do Lpc[J] := Tmp[J] + R * Tmp[I - 1 - J];
    Err := Err * (1.0 - R * R);
    for J := 0 to I do LpOf[I, J] := -Lpc[J];
    ErrOf[I] := Err;
    Orders := I + 1;
    if Err <= 0 then Break;
  end;

  { the order that is expected to give the least }
  BestOrder := 1;
  BestEst := 1e300;
  for Order := 1 to Orders do
  begin
    if ErrOf[Order - 1] > 0 then
      BitsEst := Max(0.0, 0.5 * Log2(0.5 * ErrOf[Order - 1] / ACount))
    else
      BitsEst := 0;
    BitsEst := BitsEst * (ACount - Order) + Order * (ABps + LPC_PRECISION);
    if BitsEst < BestEst then
    begin
      BestEst := BitsEst;
      BestOrder := Order;
    end;
  end;
  if FEveryOrder then
  begin
    for Order := 1 to Orders do
    begin
      Plan := APlan;
      Plan.Wasted := Wasted;
      Plan.Bps := ABps;
      if TryLpc(FWork, ACount, ABps, Order, LpOf[Order - 1], Plan) then
      begin
        Plan.Bits := Plan.Bits + Wasted;
        Keep(Plan);
      end;
    end;
  end
  else
  begin
    Limit := 1;
    if FLevel >= 6 then Limit := 2;
    for I := 1 to Limit do
    begin
      Order := BestOrder;
      if I = 2 then
      begin
        if Orders = BestOrder then Break;
        Order := Orders;
      end;
      Plan := APlan;
      Plan.Wasted := Wasted;
      Plan.Bps := ABps;
      if TryLpc(FWork, ACount, ABps, Order, LpOf[Order - 1], Plan) then
      begin
        Plan.Bits := Plan.Bits + Wasted;
        Keep(Plan);
      end;
    end;
  end;
end;

{ One channel of a frame, in the form APlan names }
procedure TFlacWriter.PutSubframe(const ASamples: array of Integer; ACount: Integer; const APlan: TSubPlan);
var
  I, J, P, Parts, N, K, Idx, ParamBits: Integer;
  U: Cardinal;
  Pred: Int64;
  A, B, C, E, F: Int64;
begin
  PutBits(0, 1);
  case APlan.Kind of
    skConstant: PutBits(0, 6);
    skVerbatim: PutBits(1, 6);
    skFixed: PutBits(8 + APlan.Order, 6);
    skLpc: PutBits(32 + APlan.Order - 1, 6);
  end;
  if APlan.Wasted > 0 then
  begin
    PutBits(1, 1);
    PutUnary(APlan.Wasted - 1);
  end
  else
    PutBits(0, 1);

  if APlan.Kind = skConstant then
  begin
    PutSigned(ASamples[0], APlan.Bps);
    Exit;
  end;
  if Length(FWork) < ACount then
  begin
    SetLength(FWork, ACount);
    SetLength(FRes, ACount);
  end;
  for I := 0 to ACount - 1 do FWork[I] := SarLongint(ASamples[I], APlan.Wasted);
  if APlan.Kind = skVerbatim then
  begin
    for I := 0 to ACount - 1 do PutSigned(FWork[I], APlan.Bps);
    Exit;
  end;

  for I := 0 to APlan.Order - 1 do PutSigned(FWork[I], APlan.Bps);
  if APlan.Kind = skLpc then
  begin
    PutBits(APlan.Precision - 1, 4);
    PutSigned(APlan.Shift, 5);
    for I := 0 to APlan.Order - 1 do PutSigned(APlan.Coefs[I], APlan.Precision);
    for I := APlan.Order to ACount - 1 do
    begin
      Pred := 0;
      for J := 0 to APlan.Order - 1 do
        Pred := Pred + Int64(APlan.Coefs[J]) * FWork[I - J - 1];
      FRes[I - APlan.Order] := Integer(Int64(FWork[I]) - SarInt64By(Pred, APlan.Shift));
    end;
  end
  else
    for I := APlan.Order to ACount - 1 do
    begin
      A := FWork[I];
      case APlan.Order of
        0: F := A;
        1: F := A - FWork[I - 1];
        2: begin B := FWork[I - 1]; C := FWork[I - 2]; F := A - 2 * B + C; end;
        3: begin B := FWork[I - 1]; C := FWork[I - 2]; E := FWork[I - 3]; F := A - 3 * B + 3 * C - E; end;
      else
        F := A - 4 * Int64(FWork[I - 1]) + 6 * Int64(FWork[I - 2]) - 4 * Int64(FWork[I - 3]) + FWork[I - 4];
      end;
      FRes[I - APlan.Order] := Integer(F);
    end;

  { what the predictor left, in Rice codes }
  if APlan.Rice2 then
  begin
    PutBits(1, 2);
    ParamBits := 5;
  end
  else
  begin
    PutBits(0, 2);
    ParamBits := 4;
  end;
  PutBits(APlan.PartOrder, 4);
  Parts := 1 shl APlan.PartOrder;
  Idx := 0;
  for P := 0 to Parts - 1 do
  begin
    N := ACount shr APlan.PartOrder;
    if P = 0 then Dec(N, APlan.Order);
    K := APlan.Params[P];
    PutBits(K, ParamBits);
    for I := 1 to N do
    begin
      U := Fold(FRes[Idx]);
      Inc(Idx);
      PutUnary(U shr K);
      if K > 0 then PutBits(U and ((Cardinal(1) shl K) - 1), K);
    end;
  end;
end;

procedure TFlacWriter.EncodeFrame(ACount: Integer);
var
  C, I, P, Step, V, Code, RateCode, RateExtra, RateBits, Assign: Integer;
  Plans: array[0..FLAC_MAX_CHANNELS + 1] of TSubPlan;
  L, R: Integer;
  CostLR, CostLS, CostSR, CostMS, Best: Int64;
  Crc8: Byte;
  Crc16: Word;
  StartPos: Int64;
  N: Cardinal;
  First, Second: Integer;
begin
  if ACount <= 0 then Exit;
  FillChar(Plans, SizeOf(Plans), 0);
  Step := FBits div 8;
  for C := 0 to FChannels + 1 do
    if Length(FChan[C]) < ACount then SetLength(FChan[C], BLOCK_SIZE);
  P := 0;
  for I := 0 to ACount - 1 do
    for C := 0 to FChannels - 1 do
    begin
      if Step = 2 then
        V := SmallInt(FPending[P] or (FPending[P + 1] shl 8))
      else
      begin
        V := FPending[P] or (FPending[P + 1] shl 8) or (FPending[P + 2] shl 16);
        if V >= $800000 then Dec(V, $1000000);
      end;
      FChan[C][I] := V;
      Inc(P, Step);
    end;

  { what each channel costs, and for two channels how they are stored }
  Assign := FChannels - 1;
  First := 0;
  Second := 1;
  for C := 0 to FChannels - 1 do Analyse(FChan[C], ACount, FBits, Plans[C]);
  if (FChannels = 2) and FMidSide then
  begin
    for I := 0 to ACount - 1 do
    begin
      L := FChan[0][I];
      R := FChan[1][I];
      FChan[2][I] := SarLongint(L + R, 1);
      FChan[3][I] := L - R;
    end;
    Analyse(FChan[2], ACount, FBits, Plans[2]);
    Analyse(FChan[3], ACount, FBits + 1, Plans[3]);
    CostLR := Plans[0].Bits + Plans[1].Bits;
    CostLS := Plans[0].Bits + Plans[3].Bits;
    CostSR := Plans[3].Bits + Plans[1].Bits;
    CostMS := Plans[2].Bits + Plans[3].Bits;
    Best := Min(Min(CostLR, CostLS), Min(CostSR, CostMS));
    if Best = CostLR then begin end
    else if Best = CostLS then begin Assign := 8; Second := 3; end
    else if Best = CostSR then begin Assign := 9; First := 3; Second := 1; end
    else begin Assign := 10; First := 2; Second := 3; end;
  end;

  { a seek point about every ten seconds, at the start of a frame }
  if (FSamplesDone >= FNextPoint) and (FPointCount < FSlots) then
  begin
    FPoints[FPointCount].Sample := FSamplesDone;
    FPoints[FPointCount].Offset := FStream.Position - FFirstFrame;
    FPoints[FPointCount].Frames := ACount;
    Inc(FPointCount);
    FNextPoint := FSamplesDone + Int64(SEEK_SECONDS) * FRate;
  end;

  FOutLen := 0;
  FAcc := 0;
  FAccBits := 0;
  PutBits($FFF8, 16);
  if ACount = BLOCK_SIZE then Code := 12
  else if ACount <= 256 then Code := 6
  else Code := 7;
  PutBits(Code, 4);
  RateExtra := 0;
  RateBits := 0;
  case FRate of
    88200: RateCode := 1;
    176400: RateCode := 2;
    192000: RateCode := 3;
    8000: RateCode := 4;
    16000: RateCode := 5;
    22050: RateCode := 6;
    24000: RateCode := 7;
    32000: RateCode := 8;
    44100: RateCode := 9;
    48000: RateCode := 10;
    96000: RateCode := 11;
  else
    if (FRate mod 10 = 0) and (FRate div 10 <= 65535) then
    begin
      RateCode := 14;
      RateExtra := FRate div 10;
      RateBits := 16;
    end
    else if FRate <= 65535 then
    begin
      RateCode := 13;
      RateExtra := FRate;
      RateBits := 16;
    end
    else
      RateCode := 0;   // the rate of the STREAMINFO block
  end;
  PutBits(RateCode, 4);
  PutBits(Assign, 4);
  if FBits = 16 then PutBits(4, 3) else PutBits(6, 3);
  PutBits(0, 1);
  { the number of the frame, in the way UTF-8 stores a number }
  N := FFrameNo;
  if N < $80 then PutBits(N, 8)
  else if N < $800 then begin PutBits($C0 or (N shr 6), 8); PutBits($80 or (N and $3F), 8); end
  else if N < $10000 then
  begin
    PutBits($E0 or (N shr 12), 8); PutBits($80 or ((N shr 6) and $3F), 8); PutBits($80 or (N and $3F), 8);
  end
  else if N < $200000 then
  begin
    PutBits($F0 or (N shr 18), 8); PutBits($80 or ((N shr 12) and $3F), 8);
    PutBits($80 or ((N shr 6) and $3F), 8); PutBits($80 or (N and $3F), 8);
  end
  else if N < $4000000 then
  begin
    PutBits($F8 or (N shr 24), 8); PutBits($80 or ((N shr 18) and $3F), 8); PutBits($80 or ((N shr 12) and $3F), 8);
    PutBits($80 or ((N shr 6) and $3F), 8); PutBits($80 or (N and $3F), 8);
  end
  else
  begin
    PutBits($FC or (N shr 30), 8); PutBits($80 or ((N shr 24) and $3F), 8); PutBits($80 or ((N shr 18) and $3F), 8);
    PutBits($80 or ((N shr 12) and $3F), 8); PutBits($80 or ((N shr 6) and $3F), 8); PutBits($80 or (N and $3F), 8);
  end;
  if Code = 6 then PutBits(ACount - 1, 8)
  else if Code = 7 then PutBits(ACount - 1, 16);
  if RateBits > 0 then PutBits(RateExtra, RateBits);
  Crc8 := 0;
  for I := 0 to FOutLen - 1 do Crc8 := Crc8Table[Crc8 xor FOut[I]];
  PutBits(Crc8, 8);

  if FChannels = 2 then
  begin
    PutSubframe(FChan[First], ACount, Plans[First]);
    PutSubframe(FChan[Second], ACount, Plans[Second]);
  end
  else
    for C := 0 to FChannels - 1 do PutSubframe(FChan[C], ACount, Plans[C]);
  FlushBits;
  Crc16 := 0;
  for I := 0 to FOutLen - 1 do
    Crc16 := Word((Crc16 shl 8) and $FFFF) xor Crc16Table[(Crc16 shr 8) xor FOut[I]];
  PutBits(Crc16, 16);

  StartPos := FStream.Position;
  Put(FOut[0], FOutLen);
  if StartPos < 0 then Exit;
  if Cardinal(FOutLen) < FMinFrame then FMinFrame := FOutLen;
  if Cardinal(FOutLen) > FMaxFrame then FMaxFrame := FOutLen;
  Inc(FFrameNo);
  Inc(FSamplesDone, ACount);
end;

initialization
  MakeCrcTables;

end.
