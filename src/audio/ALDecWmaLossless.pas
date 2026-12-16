{ =============================================================================
  AulumicNS - ALDecWmaLossless
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The decoder of Windows Media Audio Lossless, written after the decoder of
  FFmpeg (libavcodec/wmalosslessdec.c, LGPL 2.1 or later; see
  THIRD-PARTY-NOTICES).

  The sound is a row of frames of a fixed number of samples; only the last
  frame of a stream may be shorter. The frames lie in packets of one size,
  and a frame may begin in one packet and end in the next: every packet
  begins with a few bits that say how many of its bits still belong to the
  frame begun before. A frame is one or more tiles. A tile either holds the
  samples as they are, or what is left of them after up to four steps were
  taken away: a cascade of adaptive filters per channel, an adaptive filter
  across the channels, the difference of two channels, and a fixed filter.
  The decoder runs those steps backwards, in whole-number arithmetic that
  wraps as the encoder's did, so the samples are those that went in.

  A tile that says it can be begun at ("seekable") carries everything the
  filters start from. After Reset the decoder hands out nothing until a
  frame that begins with such a tile, and from that frame on the samples
  are those of a decoder that read the stream from its start.

  Feed gives the decoder a packet; NextFrame then hands out the frames it
  can decode now, one per call; Drain hands out what is still held when the
  stream has ended. A frame does not say how long it is (unless the stream
  gives every frame a length): the bits of a packet behind the frame that
  ends in it are kept, and its frames come out when the next packet has
  said where the last of them ends. The samples of a frame are in
  Samples[channel], as whole numbers of the stream's bit depth.

  Not built, as in the decoder this one follows: arithmetic coding of the
  residues, filters of more than 256 values. A frame that needs them is
  refused (LastError names it), as is one whose bits make no sense; the
  decoder then waits for the next packet it can begin at. A tile with the
  inverse LPC filter, which that decoder does not carry out, is refused too.

  The routines that calculate run with range and overflow checks off: their
  sums wrap by design. Every place they write is inside buffers whose sizes
  are fixed when the decoder is made, and guard values behind the buffers
  are looked at after each frame.
  =============================================================================}
unit ALDecWmaLossless;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, AuAudioTypes;

const
  WMALL_MAX_CHANNELS = 8;
  { the most samples a frame can have }
  WMALL_MAX_FRAME = 1 shl 14;
  WMALL_MAX_ORDER = 256;

type
  EWmaError = class(Exception);

  TWmaChannel = record
    NumSubframes: Integer;
    SubframeLen: array[0..31] of Integer;
    CurSubframe: Integer;
    DecodedSamples: Integer;
    TransientCounter: Integer;
  end;

  { one adaptive filter of a channel's cascade }
  TWmaLms = record
    Order, Scaling, Recent: Integer;
    Coefs: array[0..WMALL_MAX_ORDER - 1] of SmallInt;
    Guard0: QWord;
    Prev16: array[0..2 * WMALL_MAX_ORDER - 1] of SmallInt;
    Guard1: QWord;
    Prev32: array[0..2 * WMALL_MAX_ORDER - 1] of Integer;
    Guard2: QWord;
    Updates: array[0..2 * WMALL_MAX_ORDER - 1] of SmallInt;
    Guard3: QWord;
  end;
  PWmaLms = ^TWmaLms;

  { a reader of bits, the first bit of a byte being its highest }
  TWmaBits = record
    Buf: PByte;
    Limit: Integer;        // the bits there are
    Pos: Integer;
  end;

  TWmaLosslessDecoder = class
  private
    FChannels, FBits, FBlockAlign: Integer;
    FChannelMask: Cardinal;
    FFlags: Cardinal;
    FLenPrefix, FDrc, FV3Rtm: Boolean;
    FSamplesPerFrame, FLog2FrameSize: Integer;
    FMaxSubframes, FMinSubframe: Integer;
    FMaxFrameBytes: Integer;
    { the packet }
    FPacket: array of Byte;
    FPgb: TWmaBits;
    FPacketBytes: Integer;
    FFirstCall, FPacketFinished: Boolean;
    FPacketSeq: Integer;
    FPacketLoss, FPacketDone: Boolean;
    { the frame's bits, put together from one or two packets }
    FFrame: array of Byte;
    FGb: TWmaBits;
    FNumSaved, FFrameOffset: Integer;
    FHaveStart: Boolean;   // the bits held begin where a frame begins
    FTailStart: Boolean;   // a frame begins at the end of the packet fed last
    FWaiting: Boolean;     // no frame was decoded since the Reset
    FNotAStart: Boolean;   // the frame in hand cannot be begun at
    FFrameIsStart: Boolean;
    FFresh: Boolean;       // no packet was begun since the Reset
    FLostHere: Boolean;    // something of the packet fed last, or in front of it, was lost
    FSkipped: Int64;
    { the frame }
    FChan: array[0..WMALL_MAX_CHANNELS - 1] of TWmaChannel;
    FParsedAll: Boolean;
    FNb: Integer;
    FBeganHere: Boolean;
    FOut: array[0..WMALL_MAX_CHANNELS - 1] of array of Integer;
    FOutPos: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
    { the tile }
    FSeekable: Boolean;
    FAcFilter, FInterCh, FMclms: Boolean;
    FAcOrder, FAcScaling: Integer;
    FAcCoeffs: array[0..15] of SmallInt;
    FAcPrev: array[0..WMALL_MAX_CHANNELS - 1, 0..15] of Integer;
    FMcOrder, FMcScaling, FMcRecent: Integer;
    FMcCoeffs: array[0..WMALL_MAX_CHANNELS * WMALL_MAX_CHANNELS * 32 - 1] of SmallInt;
    FMcCoeffsCur: array[0..WMALL_MAX_CHANNELS * WMALL_MAX_CHANNELS - 1] of SmallInt;
    FMcPrev: array[0..WMALL_MAX_CHANNELS * 2 * 32 - 1] of Integer;
    FMcUpdates: array[0..WMALL_MAX_CHANNELS * 2 * 32 - 1] of Integer;
    FMovAve, FQuantStep: Integer;
    FLms: array of TWmaLms;                 // nine for each channel
    FLmsCount: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
    FCoded: array[0..WMALL_MAX_CHANNELS - 1] of Boolean;
    FUpdateSpeed: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
    FTransient: array[0..WMALL_MAX_CHANNELS - 1] of Boolean;
    FTransientPos: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
    FAveSum: array[0..WMALL_MAX_CHANNELS - 1] of Cardinal;
    FRes: array[0..WMALL_MAX_CHANNELS - 1] of array of Integer;
    FLastError: string;
    FFramesOut: Int64;
    function Lms(ACh, AIndex: Integer): PWmaLms; inline;
    procedure SetGuards;
    procedure Fail(const AWhat: string);
    function SubframeLength(AOffset: Integer): Integer;
    function GetPacketLost: Boolean;
    function TileHeader: Boolean;
    procedure ReadAcFilter;
    procedure ReadMclms;
    function ReadCdlms: Boolean;
    function ChannelResidues(ACh, ATile: Integer): Boolean;
    procedure ClearCodecBuffers;
    procedure ResetCodec;
    procedure HighUpdateSpeed(ACh: Integer);
    procedure NormalUpdateSpeed(ACh: Integer);
    procedure RevertCdlms16(ACh, ATile: Integer);
    procedure RevertCdlms32(ACh, ATile: Integer);
    procedure RevertMclms(ATile: Integer);
    procedure RevertInterCh(ATile: Integer);
    procedure RevertAcFilter(ATile: Integer);
    function Subframe: Integer;
    function DecodeFrame: Integer;
    procedure SaveBits(ALen: Integer; AAppend: Boolean);
    procedure NewPacket;
    procedure MoreOfPacket;
    function GetSamples(AChannel: Integer): PInteger;
  public
    { AExtra: the bytes of the codec behind the wave format. Raises EWmaError
      for a stream this decoder does not read. }
    constructor Create(AChannels, ASampleRate, ABitsPerSample, ABlockAlign: Integer; const AExtra: TBytes);
    { Forgets everything: the next packet is one to begin at }
    procedure Reset;
    { Takes a packet (at most BlockAlign bytes of it) }
    procedure Feed(AData: PByte; ASize: Integer);
    { The next frame that can be decoded with the packet fed last. False:
      there is none until the next packet. }
    function NextFrame(out ASamples: Integer): Boolean;
    { A frame still held when no packet follows. False: there is none. }
    function Drain(out ASamples: Integer): Boolean;
    { Raises EAuGuard when something was written behind a buffer }
    procedure CheckGuards;
    property Channels: Integer read FChannels;
    property BitsPerSample: Integer read FBits;
    property ChannelMask: Cardinal read FChannelMask;
    property SamplesPerFrame: Integer read FSamplesPerFrame;
    property BlockAlign: Integer read FBlockAlign;
    { the samples of the frame handed out last, one array a channel }
    property Samples[AChannel: Integer]: PInteger read GetSamples;
    { the frame handed out last lay whole in the bits the decoder held: it
      did not need the first bits of the packet fed last }
    property FrameBeganHere: Boolean read FBeganHere;
    { something was lost since the packet fed last was handed over: a frame
      that could not be decoded, or a packet missing in front of it }
    property PacketLost: Boolean read GetPacketLost;
    { once the packet fed last is used up: the decoder holds bits of it
      that begin with a frame, for the next packet to end }
    property HoldsFrameStart: Boolean read FTailStart;
    property LastError: string read FLastError;
    { the decoder waits for a frame whose first tile brings its own filters:
      after a Reset, and after such a tile that could not be read }
    property Waiting: Boolean read FWaiting;
    property FramesOut: Int64 read FFramesOut;
    { whole frames passed over since the Reset because the decoder cannot
      begin at them: frames in front of the first one handed out. Only a
      stream whose frames say their length can be passed over frame by
      frame; in any other, a frame that cannot be begun at is a loss. }
    property FramesSkipped: Int64 read FSkipped;
    { the frame handed out last can be begun at: its first tile brings its
      own filters }
    property FrameIsStart: Boolean read FFrameIsStart;
    { every frame says its own length: a packet's frames are decoded when
      the packet is fed. Without it they are decoded when the next packet
      is fed, which says how much of it ends the frame in progress. }
    property FramesHaveLength: Boolean read FLenPrefix;
  end;

implementation

const
  MAX_FRAME_BYTES = 32768;       // for each channel
  PAD = 8;                       // bytes behind a buffer of bits
  ERR_NO_EXTRA = 'This WMA Lossless stream lacks the data of its codec.';
  ERR_BITS = 'WMA Lossless with %d bits is not supported.';
  ERR_CHANNELS = 'WMA Lossless with %d channels is not supported.';
  ERR_STREAM = 'This WMA Lossless stream cannot be decoded.';

function Log2Floor(V: Cardinal): Integer;
begin
  Result := 0;
  while V > 1 do
  begin
    V := V shr 1;
    Inc(Result);
  end;
end;

function Log2Ceil(V: Cardinal): Integer;
begin
  if V <= 1 then
    Result := 0
  else
    Result := Log2Floor((V - 1) shl 1);
end;

{$push}{$R-}{$Q-}

{ N bits, 0 to 32 of them. Bits behind the end read as zeros. }
function GetBits(var B: TWmaBits; N: Integer): Cardinal;
var
  P: PByte;
  V: QWord;
  I: Integer;
begin
  if N <= 0 then
    Exit(0);
  if (B.Pos >= 0) and (B.Pos + N <= B.Limit) then
  begin
    { five bytes hold every run of 32 bits; the buffer has bytes behind its
      end for that }
    P := B.Buf + (B.Pos shr 3);
    V := (QWord(P[0]) shl 32) or (QWord(P[1]) shl 24) or (QWord(P[2]) shl 16) or (QWord(P[3]) shl 8) or P[4];
    Result := Cardinal((V shr (40 - (B.Pos and 7) - N)) and ((QWord(1) shl N) - 1));
    Inc(B.Pos, N);
  end
  else
  begin
    Result := 0;
    for I := 1 to N do
    begin
      Result := Result shl 1;
      if (B.Pos >= 0) and (B.Pos < B.Limit) then
        Result := Result or ((B.Buf[B.Pos shr 3] shr (7 - (B.Pos and 7))) and 1);
      Inc(B.Pos);
    end;
  end;
end;

function GetBit(var B: TWmaBits): Boolean; inline;
begin
  if (B.Pos >= 0) and (B.Pos < B.Limit) then
    Result := ((B.Buf[B.Pos shr 3] shr (7 - (B.Pos and 7))) and 1) <> 0
  else
    Result := False;
  Inc(B.Pos);
end;

{ N bits as a number with a sign }
function GetSigned(var B: TWmaBits; N: Integer): Integer;
var
  V: Cardinal;
begin
  if N <= 0 then
    Exit(0);
  V := GetBits(B, N);
  if N >= 32 then
    Result := Integer(V)
  else if (V and (Cardinal(1) shl (N - 1))) <> 0 then
    Result := Integer(V or (Cardinal($FFFFFFFF) shl N))
  else
    Result := Integer(V);
end;

function Sign(V: Integer): Integer; inline;
begin
  if V > 0 then Result := 1
  else if V < 0 then Result := -1
  else Result := 0;
end;

{ Copies ACount bits from ASrc at bit ASrcPos to ADst at bit ADstPos }
procedure CopyBits(ADst: PByte; ADstPos: Integer; ASrc: PByte; ASrcPos, ACount: Integer);
var
  Bit: Integer;
begin
  { byte by byte where both lie at a byte's edge }
  while (ACount > 0) and (((ADstPos and 7) <> 0) or ((ASrcPos and 7) <> 0) or (ACount < 8)) do
  begin
    Bit := (ASrc[ASrcPos shr 3] shr (7 - (ASrcPos and 7))) and 1;
    if Bit <> 0 then
      ADst[ADstPos shr 3] := ADst[ADstPos shr 3] or (1 shl (7 - (ADstPos and 7)))
    else
      ADst[ADstPos shr 3] := ADst[ADstPos shr 3] and not (1 shl (7 - (ADstPos and 7)));
    Inc(ASrcPos);
    Inc(ADstPos);
    Dec(ACount);
    if ((ADstPos and 7) = 0) and ((ASrcPos and 7) = 0) and (ACount >= 8) then
    begin
      Move(ASrc[ASrcPos shr 3], ADst[ADstPos shr 3], ACount shr 3);
      Inc(ASrcPos, ACount and not 7);
      Inc(ADstPos, ACount and not 7);
      ACount := ACount and 7;
    end;
  end;
  if ACount >= 8 then
  begin
    Move(ASrc[ASrcPos shr 3], ADst[ADstPos shr 3], ACount shr 3);
    Inc(ASrcPos, ACount and not 7);
    Inc(ADstPos, ACount and not 7);
    ACount := ACount and 7;
    while ACount > 0 do
    begin
      Bit := (ASrc[ASrcPos shr 3] shr (7 - (ASrcPos and 7))) and 1;
      if Bit <> 0 then
        ADst[ADstPos shr 3] := ADst[ADstPos shr 3] or (1 shl (7 - (ADstPos and 7)))
      else
        ADst[ADstPos shr 3] := ADst[ADstPos shr 3] and not (1 shl (7 - (ADstPos and 7)));
      Inc(ASrcPos);
      Inc(ADstPos);
      Dec(ACount);
    end;
  end;
end;

{$pop}

{ ---- TWmaLosslessDecoder ---- }

constructor TWmaLosslessDecoder.Create(AChannels, ASampleRate, ABitsPerSample, ABlockAlign: Integer;
  const AExtra: TBytes);
var
  I, FrameBits, Count: Integer;
  Mask: Cardinal;
begin
  inherited Create;
  if Length(AExtra) < 18 then
    raise EWmaError.Create(ERR_NO_EXTRA);
  if (ABlockAlign <= 0) or (ABlockAlign > 1 shl 21) or (ASampleRate <= 0) then
    raise EWmaError.Create(ERR_STREAM);
  FBits := AExtra[0] or (AExtra[1] shl 8);
  FChannelMask := Cardinal(AExtra[2]) or (Cardinal(AExtra[3]) shl 8) or (Cardinal(AExtra[4]) shl 16) or
    (Cardinal(AExtra[5]) shl 24);
  FFlags := AExtra[14] or (AExtra[15] shl 8);
  if (FBits <> 16) and (FBits <> 24) then
    raise EWmaError.CreateFmt(ERR_BITS, [FBits]);
  { the speakers the stream names are its channels }
  FChannels := AChannels;
  if FChannelMask <> 0 then
  begin
    Count := 0;
    Mask := FChannelMask;
    while Mask <> 0 do
    begin
      Inc(Count, Mask and 1);
      Mask := Mask shr 1;
    end;
    FChannels := Count;
  end;
  if (FChannels < 1) or (FChannels > WMALL_MAX_CHANNELS) then
    raise EWmaError.CreateFmt(ERR_CHANNELS, [FChannels]);
  FBlockAlign := ABlockAlign;
  FLog2FrameSize := Log2Floor(Cardinal(ABlockAlign)) + 4;
  FLenPrefix := (FFlags and $40) <> 0;
  FDrc := (FFlags and $80) <> 0;
  FV3Rtm := (FFlags and $100) <> 0;

  if ASampleRate <= 16000 then FrameBits := 9
  else if ASampleRate <= 22050 then FrameBits := 10
  else if ASampleRate <= 48000 then FrameBits := 11
  else if ASampleRate <= 96000 then FrameBits := 12
  else FrameBits := 13;
  case FFlags and 6 of
    2: Inc(FrameBits);
    4: Dec(FrameBits);
    6: Dec(FrameBits, 2);
  end;
  FSamplesPerFrame := 1 shl FrameBits;
  if FSamplesPerFrame > WMALL_MAX_FRAME then
    raise EWmaError.Create(ERR_STREAM);
  FMaxSubframes := 1 shl ((FFlags and $38) shr 3);
  if FMaxSubframes > 32 then
    raise EWmaError.Create(ERR_STREAM);
  FMinSubframe := FSamplesPerFrame div FMaxSubframes;
  if FMinSubframe < 1 then
    raise EWmaError.Create(ERR_STREAM);

  FMaxFrameBytes := MAX_FRAME_BYTES * FChannels;
  SetLength(FFrame, FMaxFrameBytes + 2 * PAD);
  SetLength(FPacket, FBlockAlign + 2 * PAD);
  SetLength(FLms, FChannels * 9);
  for I := 0 to FChannels - 1 do
  begin
    SetLength(FRes[I], FSamplesPerFrame + 2);
    SetLength(FOut[I], FSamplesPerFrame + 2);
  end;
  SetGuards;
  Reset;
end;

function TWmaLosslessDecoder.Lms(ACh, AIndex: Integer): PWmaLms;
begin
  Result := @FLms[ACh * 9 + AIndex];
end;

procedure TWmaLosslessDecoder.SetGuards;
var
  I: Integer;
begin
  for I := 0 to High(FLms) do
  begin
    FLms[I].Guard0 := AU_GUARD;
    FLms[I].Guard1 := AU_GUARD;
    FLms[I].Guard2 := AU_GUARD;
    FLms[I].Guard3 := AU_GUARD;
  end;
  for I := 0 to FChannels - 1 do
  begin
    PQWord(@FRes[I][FSamplesPerFrame])^ := AU_GUARD;
    PQWord(@FOut[I][FSamplesPerFrame])^ := AU_GUARD;
  end;
  PQWord(@FFrame[FMaxFrameBytes + PAD])^ := AU_GUARD;
  PQWord(@FPacket[FBlockAlign + PAD])^ := AU_GUARD;
end;

procedure TWmaLosslessDecoder.CheckGuards;
var
  I, Which: Integer;
begin
  Which := -1;
  for I := 0 to High(FLms) do
    if (FLms[I].Guard0 <> AU_GUARD) or (FLms[I].Guard1 <> AU_GUARD) or (FLms[I].Guard2 <> AU_GUARD) or
      (FLms[I].Guard3 <> AU_GUARD) then
      Which := 100 + I;
  for I := 0 to FChannels - 1 do
    if (PQWord(@FRes[I][FSamplesPerFrame])^ <> AU_GUARD) or (PQWord(@FOut[I][FSamplesPerFrame])^ <> AU_GUARD) then
      Which := 10 + I;
  if PQWord(@FFrame[FMaxFrameBytes + PAD])^ <> AU_GUARD then Which := 1;
  if PQWord(@FPacket[FBlockAlign + PAD])^ <> AU_GUARD then Which := 2;
  if Which >= 0 then
  begin
    SetGuards;
    Reset;
    raise EAuGuard.CreateFmt('WMA Lossless decoder: buffer %d was overrun', [Which]);
  end;
end;

procedure TWmaLosslessDecoder.Reset;
var
  I: Integer;
begin
  FPacketLoss := True;
  FPacketDone := False;
  FNumSaved := 0;
  FFrameOffset := 0;
  FPacketFinished := True;
  FFirstCall := False;
  FHaveStart := False;
  FTailStart := False;
  FWaiting := True;
  FFresh := True;
  FLostHere := False;
  FNotAStart := False;
  FSkipped := 0;
  FNb := 0;
  FGb.Buf := @FFrame[0];
  FGb.Limit := 0;
  FGb.Pos := 0;
  FPgb.Buf := @FPacket[0];
  FPgb.Limit := 0;
  FPgb.Pos := 0;
  { no filter: nothing is decoded before a tile that brings its own }
  for I := 0 to FChannels - 1 do
    FLmsCount[I] := 0;
  if Length(FLms) > 0 then
    FLms[0].Order := 0;
end;

procedure TWmaLosslessDecoder.Fail(const AWhat: string);
begin
  FLastError := AWhat;
end;

function TWmaLosslessDecoder.GetSamples(AChannel: Integer): PInteger;
begin
  if (AChannel < 0) or (AChannel >= FChannels) then
    raise EWmaError.Create('No such channel');
  Result := @FOut[AChannel][0];
end;

function TWmaLosslessDecoder.SubframeLength(AOffset: Integer): Integer;
var
  Len, Ratio: Integer;
begin
  { where only one length is possible it is not written }
  if AOffset = FSamplesPerFrame - FMinSubframe then
    Exit(FMinSubframe);
  Len := Log2Floor(Cardinal(FMaxSubframes - 1)) + 1;
  Ratio := Integer(GetBits(FGb, Len));
  Result := FMinSubframe * (Ratio + 1);
  if (Result < FMinSubframe) or (Result > FSamplesPerFrame) then
    Result := -1;
end;

{ How the frame is cut into subframes, for every channel }
function TWmaLosslessDecoder.TileHeader: Boolean;
var
  NumSamples: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
  Contains: array[0..WMALL_MAX_CHANNELS - 1] of Boolean;
  ForCur, MinLen, C, SubLen, Rounds: Integer;
  Fixed, InUse: Boolean;
begin
  NumSamples[0] := 0;
  FillChar(NumSamples, SizeOf(NumSamples), 0);
  Contains[0] := False;
  FillChar(Contains, SizeOf(Contains), 0);
  Result := False;
  ForCur := FChannels;
  MinLen := 0;
  for C := 0 to FChannels - 1 do
  begin
    NumSamples[C] := 0;
    Contains[C] := False;
    FChan[C].NumSubframes := 0;
  end;
  Fixed := GetBit(FGb);
  if FMaxSubframes = 1 then
    Fixed := True;
  Rounds := 0;
  repeat
    Inc(Rounds);
    if Rounds > 32 * WMALL_MAX_CHANNELS then
      Exit;
    InUse := False;
    for C := 0 to FChannels - 1 do
      if NumSamples[C] = MinLen then
      begin
        if Fixed or (ForCur = 1) or (MinLen = FSamplesPerFrame - FMinSubframe) then
          Contains[C] := True
        else
          Contains[C] := GetBit(FGb);
        InUse := InUse or Contains[C];
      end
      else
        Contains[C] := False;
    if not InUse then
      Exit;
    SubLen := SubframeLength(MinLen);
    if SubLen <= 0 then
      Exit;
    Inc(MinLen, SubLen);
    for C := 0 to FChannels - 1 do
      if Contains[C] then
      begin
        if FChan[C].NumSubframes >= 32 then
          Exit;
        FChan[C].SubframeLen[FChan[C].NumSubframes] := SubLen;
        Inc(NumSamples[C], SubLen);
        Inc(FChan[C].NumSubframes);
        if NumSamples[C] > FSamplesPerFrame then
          Exit;
      end
      else if NumSamples[C] <= MinLen then
      begin
        if NumSamples[C] < MinLen then
        begin
          ForCur := 0;
          MinLen := NumSamples[C];
        end;
        Inc(ForCur);
      end;
  until MinLen >= FSamplesPerFrame;
  Result := True;
end;

procedure TWmaLosslessDecoder.ReadAcFilter;
var
  I: Integer;
begin
  FAcOrder := Integer(GetBits(FGb, 4)) + 1;
  FAcScaling := Integer(GetBits(FGb, 4));
  for I := 0 to FAcOrder - 1 do
    FAcCoeffs[I] := SmallInt(GetBits(FGb, FAcScaling) + 1);
end;

procedure TWmaLosslessDecoder.ReadMclms;
var
  I, C, CBits, Send: Integer;
begin
  FMcOrder := (Integer(GetBits(FGb, 4)) + 1) * 2;
  FMcScaling := Integer(GetBits(FGb, 4));
  if GetBit(FGb) then
  begin
    CBits := Log2Floor(Cardinal(FMcScaling + 1));
    if (1 shl CBits) < FMcScaling + 1 then
      Inc(CBits);
    Send := Integer(GetBits(FGb, CBits)) + 2;
    {$push}{$R-}{$Q-}
    for I := 0 to FMcOrder * FChannels * FChannels - 1 do
      FMcCoeffs[I] := SmallInt(GetBits(FGb, Send));
    for I := 0 to FChannels - 1 do
      for C := 0 to I - 1 do
        FMcCoeffsCur[I * FChannels + C] := SmallInt(GetBits(FGb, Send));
    {$pop}
  end;
end;

function TWmaLosslessDecoder.ReadCdlms: Boolean;
var
  C, I, J, CBits, ShiftL, ShiftR, CoefSend, BitSend: Integer;
  SendCoef: Boolean;
  L: PWmaLms;
begin
  Result := False;
  SendCoef := GetBit(FGb);
  for C := 0 to FChannels - 1 do
  begin
    FLmsCount[C] := Integer(GetBits(FGb, 3)) + 1;
    for I := 0 to FLmsCount[C] - 1 do
    begin
      L := Lms(C, I);
      L^.Order := (Integer(GetBits(FGb, 7)) + 1) * 8;
      if L^.Order > WMALL_MAX_ORDER then
      begin
        Fail(Format('a filter of %d values', [L^.Order]));
        { nothing is decoded with what was read so far }
        FLms[0].Order := 0;
        L^.Order := 0;
        FLmsCount[C] := I;
        Exit;
      end;
    end;
    for I := 0 to FLmsCount[C] - 1 do
      Lms(C, I)^.Scaling := Integer(GetBits(FGb, 4));
    if SendCoef then
      for I := 0 to FLmsCount[C] - 1 do
      begin
        L := Lms(C, I);
        CBits := Log2Floor(Cardinal(L^.Order));
        if (1 shl CBits) < L^.Order then
          Inc(CBits);
        CoefSend := Integer(GetBits(FGb, CBits)) + 1;
        CBits := Log2Floor(Cardinal(L^.Scaling + 1));
        if (1 shl CBits) < L^.Scaling + 1 then
          Inc(CBits);
        BitSend := Integer(GetBits(FGb, CBits)) + 2;
        ShiftL := 32 - BitSend;
        ShiftR := 32 - L^.Scaling - 2;
        {$push}{$R-}{$Q-}
        for J := 0 to CoefSend - 1 do
          if J < WMALL_MAX_ORDER then
            L^.Coefs[J] := SmallInt((GetBits(FGb, BitSend) shl ShiftL) shr ShiftR)
          else
            GetBits(FGb, BitSend);
        {$pop}
      end;
  end;
  Result := True;
end;

{$push}{$R-}{$Q-}

function TWmaLosslessDecoder.ChannelResidues(ACh, ATile: Integer): Boolean;
var
  I, RemBits: Integer;
  AveMean, Quo, Residue, Rem: Cardinal;
  Res: PInteger;
begin
  Result := True;
  Res := @FRes[ACh][0];
  I := 0;
  FTransient[ACh] := GetBit(FGb);
  if FTransient[ACh] then
  begin
    FTransientPos[ACh] := Integer(GetBits(FGb, Log2Floor(Cardinal(ATile))));
    if FTransientPos[ACh] <> 0 then
      FTransient[ACh] := False;
    if FChan[ACh].TransientCounter < FSamplesPerFrame div 2 then
      FChan[ACh].TransientCounter := FSamplesPerFrame div 2;
  end
  else if FChan[ACh].TransientCounter <> 0 then
    FTransient[ACh] := True;

  if FSeekable then
  begin
    AveMean := GetBits(FGb, FBits);
    FAveSum[ACh] := AveMean shl (FMovAve + 1);
    if FInterCh then
      Res[0] := GetSigned(FGb, FBits + 1)
    else
      Res[0] := GetSigned(FGb, FBits);
    I := 1;
  end;
  while I < ATile do
  begin
    Quo := 0;
    while GetBit(FGb) do
    begin
      Inc(Quo);
      if FGb.Pos >= FGb.Limit then
        Exit(False);
    end;
    if Quo >= 32 then
      Quo := Quo + GetBits(FGb, Integer(GetBits(FGb, 5)) + 1);
    AveMean := (FAveSum[ACh] + (Cardinal(1) shl FMovAve)) shr (FMovAve + 1);
    if AveMean <= 1 then
      Residue := Quo
    else
    begin
      RemBits := Log2Ceil(AveMean);
      Rem := GetBits(FGb, RemBits);
      Residue := (Quo shl RemBits) + Rem;
    end;
    FAveSum[ACh] := Residue + FAveSum[ACh] - (FAveSum[ACh] shr FMovAve);
    Residue := (Residue shr 1) xor Cardinal(-Integer(Residue and 1));
    Res[I] := Integer(Residue);
    Inc(I);
  end;
end;

procedure TWmaLosslessDecoder.ClearCodecBuffers;
var
  C, I: Integer;
  L: PWmaLms;
begin
  FillChar(FAcCoeffs, SizeOf(FAcCoeffs), 0);
  FillChar(FAcPrev, SizeOf(FAcPrev), 0);
  FillChar(FMcCoeffs, SizeOf(FMcCoeffs), 0);
  FillChar(FMcCoeffsCur, SizeOf(FMcCoeffsCur), 0);
  FillChar(FMcPrev, SizeOf(FMcPrev), 0);
  FillChar(FMcUpdates, SizeOf(FMcUpdates), 0);
  for C := 0 to FChannels - 1 do
  begin
    { every filter there can be: the tile may bring more of them than the
      one before had }
    for I := 0 to 8 do
    begin
      L := Lms(C, I);
      FillChar(L^.Coefs, SizeOf(L^.Coefs), 0);
      FillChar(L^.Prev16, SizeOf(L^.Prev16), 0);
      FillChar(L^.Prev32, SizeOf(L^.Prev32), 0);
      FillChar(L^.Updates, SizeOf(L^.Updates), 0);
    end;
    FAveSum[C] := 0;
  end;
end;

{ What begins anew at a tile that can be begun at }
procedure TWmaLosslessDecoder.ResetCodec;
var
  C, I: Integer;
begin
  FMcRecent := FMcOrder * FChannels;
  for C := 0 to FChannels - 1 do
  begin
    for I := 0 to FLmsCount[C] - 1 do
      Lms(C, I)^.Recent := Lms(C, I)^.Order;
    { the first sample of such a tile begins a stretch of a whole frame in
      which the filters learn fast }
    FChan[C].TransientCounter := FSamplesPerFrame;
    FTransient[C] := True;
    FTransientPos[C] := 0;
  end;
end;

procedure TWmaLosslessDecoder.HighUpdateSpeed(ACh: Integer);
var
  I, J, Recent: Integer;
  L: PWmaLms;
begin
  if FUpdateSpeed[ACh] <> 16 then
    for I := FLmsCount[ACh] - 1 downto 0 do
    begin
      L := Lms(ACh, I);
      Recent := L^.Recent;
      if FV3Rtm then
      begin
        for J := 0 to L^.Order - 1 do
          if J + Recent < 2 * WMALL_MAX_ORDER then
            L^.Updates[J + Recent] := SmallInt(L^.Updates[J + Recent] * 2);
      end
      else
        for J := 0 to L^.Order - 1 do
          L^.Updates[J] := SmallInt(L^.Updates[J] * 2);
    end;
  FUpdateSpeed[ACh] := 16;
end;

procedure TWmaLosslessDecoder.NormalUpdateSpeed(ACh: Integer);
var
  I, J, Recent: Integer;
  L: PWmaLms;
begin
  if FUpdateSpeed[ACh] <> 8 then
    for I := FLmsCount[ACh] - 1 downto 0 do
    begin
      L := Lms(ACh, I);
      Recent := L^.Recent;
      { a division, which rounds towards zero }
      if FV3Rtm then
      begin
        for J := 0 to L^.Order - 1 do
          if J + Recent < 2 * WMALL_MAX_ORDER then
            L^.Updates[J + Recent] := SmallInt(L^.Updates[J + Recent] div 2);
      end
      else
        for J := 0 to L^.Order - 1 do
          L^.Updates[J] := SmallInt(L^.Updates[J] div 2);
    end;
  FUpdateSpeed[ACh] := 8;
end;

{ The cascade of a channel's filters, the last one first; each runs over the
  whole tile. The filter says what a sample is from those before it; what
  was stored is how far it was off. With every sample the filter's values
  move a step towards the sign of that error. }
procedure TWmaLosslessDecoder.RevertCdlms16(ACh, ATile: Integer);
var
  ILms, ICoef, K, Order, Recent, Range, Residue, Input, Mul, Speed: Integer;
  Pred: Integer;
  L: PWmaLms;
  Res: PInteger;
  Co, Pv, Up: PSmallInt;
begin
  Res := @FRes[ACh][0];
  Range := 1 shl (FBits - 1);
  Speed := FUpdateSpeed[ACh];
  for ILms := FLmsCount[ACh] - 1 downto 0 do
  begin
    L := Lms(ACh, ILms);
    Order := L^.Order;
    if Order <= 0 then
      Continue;
    Co := @L^.Coefs[0];
    for ICoef := 0 to ATile - 1 do
    begin
      Recent := L^.Recent;
      Residue := Res[ICoef];
      Mul := Sign(Residue);
      Pv := @L^.Prev16[Recent];
      Up := @L^.Updates[Recent];
      Pred := (1 shl L^.Scaling) shr 1;
      if Mul = 0 then
        for K := 0 to Order - 1 do
          Pred := Pred + Co[K] * Pv[K]
      else if Mul > 0 then
        for K := 0 to Order - 1 do
        begin
          Pred := Pred + Co[K] * Pv[K];
          Co[K] := SmallInt(Co[K] + Up[K]);
        end
      else
        for K := 0 to Order - 1 do
        begin
          Pred := Pred + Co[K] * Pv[K];
          Co[K] := SmallInt(Co[K] - Up[K]);
        end;
      Input := Residue + SarLongint(Pred, L^.Scaling);

      { the sample joins those the filter looks back at }
      if Recent > 0 then
        Dec(Recent)
      else
      begin
        Move(L^.Prev16[0], L^.Prev16[Order], Order * SizeOf(SmallInt));
        Move(L^.Updates[0], L^.Updates[Order], Order * SizeOf(SmallInt));
        Recent := Order - 1;
      end;
      if Input < -Range then L^.Prev16[Recent] := SmallInt(-Range)
      else if Input > Range - 1 then L^.Prev16[Recent] := SmallInt(Range - 1)
      else L^.Prev16[Recent] := SmallInt(Input);
      L^.Updates[Recent] := SmallInt(Sign(Input) * Speed);
      L^.Updates[Recent + (Order shr 4)] := SarSmallint(L^.Updates[Recent + (Order shr 4)], 2);
      L^.Updates[Recent + (Order shr 3)] := SarSmallint(L^.Updates[Recent + (Order shr 3)], 1);
      L^.Recent := Recent;
      { the step behind those the filter uses is none }
      L^.Updates[Recent + Order] := 0;
      Res[ICoef] := Input;
    end;
  end;
end;

procedure TWmaLosslessDecoder.RevertCdlms32(ACh, ATile: Integer);
var
  ILms, ICoef, K, Order, Recent, Range, Residue, Input, Mul, Speed: Integer;
  Pred: Integer;
  L: PWmaLms;
  Res, Pv: PInteger;
  Co, Up: PSmallInt;
begin
  Res := @FRes[ACh][0];
  Range := 1 shl (FBits - 1);
  Speed := FUpdateSpeed[ACh];
  for ILms := FLmsCount[ACh] - 1 downto 0 do
  begin
    L := Lms(ACh, ILms);
    Order := L^.Order;
    if Order <= 0 then
      Continue;
    Co := @L^.Coefs[0];
    for ICoef := 0 to ATile - 1 do
    begin
      Recent := L^.Recent;
      Residue := Res[ICoef];
      Mul := Sign(Residue);
      Pv := @L^.Prev32[Recent];
      Up := @L^.Updates[Recent];
      Pred := (1 shl L^.Scaling) shr 1;
      if Mul = 0 then
        for K := 0 to Order - 1 do
          Pred := Pred + Co[K] * Pv[K]
      else if Mul > 0 then
        for K := 0 to Order - 1 do
        begin
          Pred := Pred + Co[K] * Pv[K];
          Co[K] := SmallInt(Co[K] + Up[K]);
        end
      else
        for K := 0 to Order - 1 do
        begin
          Pred := Pred + Co[K] * Pv[K];
          Co[K] := SmallInt(Co[K] - Up[K]);
        end;
      Input := Residue + SarLongint(Pred, L^.Scaling);

      if Recent > 0 then
        Dec(Recent)
      else
      begin
        Move(L^.Prev32[0], L^.Prev32[Order], Order * SizeOf(Integer));
        Move(L^.Updates[0], L^.Updates[Order], Order * SizeOf(SmallInt));
        Recent := Order - 1;
      end;
      if Input < -Range then L^.Prev32[Recent] := -Range
      else if Input > Range - 1 then L^.Prev32[Recent] := Range - 1
      else L^.Prev32[Recent] := Input;
      L^.Updates[Recent] := SmallInt(Sign(Input) * Speed);
      L^.Updates[Recent + (Order shr 4)] := SarSmallint(L^.Updates[Recent + (Order shr 4)], 2);
      L^.Updates[Recent + (Order shr 3)] := SarSmallint(L^.Updates[Recent + (Order shr 3)], 1);
      L^.Recent := Recent;
      L^.Updates[Recent + Order] := 0;
      Res[ICoef] := Input;
    end;
  end;
end;

{ The filter across the channels: a sample is said from the samples before
  it in all channels, and from this one's in the channels in front }
procedure TWmaLosslessDecoder.RevertMclms(ATile: Integer);
var
  ICoef, Ich, I, J, Order, N, Range, PredError, V: Integer;
  Pred: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
begin
  Order := FMcOrder;
  N := Order * FChannels;
  Range := 1 shl (FBits - 1);
  if (N <= 0) or (2 * N > Length(FMcPrev)) then
    Exit;
  FillChar(Pred, SizeOf(Pred), 0);
  for ICoef := 0 to ATile - 1 do
  begin
    for Ich := 0 to FChannels - 1 do
    begin
      Pred[Ich] := 0;
      if not FCoded[Ich] then
        Continue;
      for I := 0 to N - 1 do
        Pred[Ich] := Pred[Ich] + FMcPrev[I + FMcRecent] * FMcCoeffs[I + N * Ich];
      for I := 0 to Ich - 1 do
        Pred[Ich] := Pred[Ich] + FRes[I][ICoef] * FMcCoeffsCur[I + FChannels * Ich];
      Pred[Ich] := Pred[Ich] + Integer((Cardinal(1) shl FMcScaling) shr 1);
      Pred[Ich] := SarLongint(Pred[Ich], FMcScaling);
      FRes[Ich][ICoef] := FRes[Ich][ICoef] + Pred[Ich];
    end;
    for Ich := 0 to FChannels - 1 do
    begin
      PredError := FRes[Ich][ICoef] - Pred[Ich];
      if PredError > 0 then
      begin
        for I := 0 to N - 1 do
          FMcCoeffs[I + Ich * N] := SmallInt(FMcCoeffs[I + Ich * N] + FMcUpdates[FMcRecent + I]);
        for J := 0 to Ich - 1 do
          FMcCoeffsCur[Ich * FChannels + J] := SmallInt(FMcCoeffsCur[Ich * FChannels + J] + Sign(FRes[J][ICoef]));
      end
      else if PredError < 0 then
      begin
        for I := 0 to N - 1 do
          FMcCoeffs[I + Ich * N] := SmallInt(FMcCoeffs[I + Ich * N] - FMcUpdates[FMcRecent + I]);
        for J := 0 to Ich - 1 do
          FMcCoeffsCur[Ich * FChannels + J] := SmallInt(FMcCoeffsCur[Ich * FChannels + J] - Sign(FRes[J][ICoef]));
      end;
    end;
    for Ich := FChannels - 1 downto 0 do
    begin
      Dec(FMcRecent);
      if FMcRecent < 0 then
        FMcRecent := 0;
      V := FRes[Ich][ICoef];
      if V < -Range then FMcPrev[FMcRecent] := -Range
      else if V > Range - 1 then FMcPrev[FMcRecent] := Range - 1
      else FMcPrev[FMcRecent] := V;
      FMcUpdates[FMcRecent] := Sign(V);
    end;
    if FMcRecent = 0 then
    begin
      Move(FMcPrev[0], FMcPrev[N], N * SizeOf(Integer));
      Move(FMcUpdates[0], FMcUpdates[N], N * SizeOf(Integer));
      FMcRecent := N;
    end;
  end;
end;

procedure TWmaLosslessDecoder.RevertInterCh(ATile: Integer);
var
  I: Integer;
begin
  if FChannels <> 2 then
    Exit;
  if FCoded[0] or FCoded[1] then
    for I := 0 to ATile - 1 do
    begin
      FRes[0][I] := FRes[0][I] - SarLongint(FRes[1][I], 1);
      FRes[1][I] := FRes[1][I] + FRes[0][I];
    end;
end;

procedure TWmaLosslessDecoder.RevertAcFilter(ATile: Integer);
var
  Ich, I, J, Pred, Order: Integer;
  Res: PInteger;
begin
  Order := FAcOrder;
  for Ich := 0 to FChannels - 1 do
  begin
    Res := @FRes[Ich][0];
    I := 0;
    while (I < Order) and (I < ATile) do
    begin
      Pred := 0;
      for J := 0 to Order - 1 do
        if I <= J then
          Pred := Pred + FAcCoeffs[J] * FAcPrev[Ich][J - I]
        else
          Pred := Pred + Res[I - J - 1] * FAcCoeffs[J];
      Pred := SarLongint(Pred, FAcScaling);
      Res[I] := Res[I] + Pred;
      Inc(I);
    end;
    for I := Order to ATile - 1 do
    begin
      Pred := 0;
      for J := 0 to Order - 1 do
        Pred := Pred + Res[I - J - 1] * FAcCoeffs[J];
      Pred := SarLongint(Pred, FAcScaling);
      Res[I] := Res[I] + Pred;
    end;
    for J := Order - 1 downto 0 do
      if ATile <= J then
        FAcPrev[Ich][J] := FAcPrev[Ich][J - ATile]
      else
        FAcPrev[Ich][J] := Res[ATile - J - 1];
  end;
end;

{$pop}

{ One tile. 0: done; -1: it cannot be decoded. }
function TWmaLosslessDecoder.Subframe: Integer;
var
  Offset, SubLen, Total, I, J, C, Cur, Padding, Bits, Count: Integer;
  ForCur: array[0..WMALL_MAX_CHANNELS - 1] of Integer;
  RawPcm, DoLpc: Boolean;
  V: Integer;
begin
  ForCur[0] := 0;
  FillChar(ForCur, SizeOf(ForCur), 0);
  Result := -1;
  Offset := FSamplesPerFrame;
  SubLen := FSamplesPerFrame;
  Total := FSamplesPerFrame * FChannels;
  { the next tile is that of the channel with the fewest samples so far }
  for I := 0 to FChannels - 1 do
    if Offset > FChan[I].DecodedSamples then
    begin
      Offset := FChan[I].DecodedSamples;
      if FChan[I].CurSubframe > 31 then
        Exit;
      SubLen := FChan[I].SubframeLen[FChan[I].CurSubframe];
    end;
  Count := 0;
  for I := 0 to FChannels - 1 do
  begin
    Cur := FChan[I].CurSubframe;
    Dec(Total, FChan[I].DecodedSamples);
    if (Cur <= 31) and (Offset = FChan[I].DecodedSamples) and (SubLen = FChan[I].SubframeLen[Cur]) then
    begin
      Dec(Total, FChan[I].SubframeLen[Cur]);
      Inc(FChan[I].DecodedSamples, FChan[I].SubframeLen[Cur]);
      ForCur[Count] := I;
      Inc(Count);
    end;
  end;
  if Total = 0 then
    FParsedAll := True;
  if (SubLen <= 0) or (SubLen > FSamplesPerFrame) or (Count = 0) then
    Exit;

  FSeekable := GetBit(FGb);
  { after a Reset the decoder begins with a frame whose first tile brings
    its own filters; a frame in front of that one is passed over whole }
  if FWaiting and not FSeekable then
  begin
    FNotAStart := True;
    Exit;
  end;
  if FSeekable then
  begin
    { until this tile's filters are read whole the decoder waits for a start
      again: a tile that fails here leaves them cleared or half set }
    FWaiting := True;
    ClearCodecBuffers;
    if GetBit(FGb) then
    begin
      Fail('arithmetic coding');
      Exit;
    end;
    FAcFilter := GetBit(FGb);
    FInterCh := GetBit(FGb);
    FMclms := GetBit(FGb);
    if FAcFilter then
      ReadAcFilter;
    if FMclms then
      ReadMclms;
    if not ReadCdlms then
      Exit;
    FMovAve := Integer(GetBits(FGb, 3));
    FQuantStep := Integer(GetBits(FGb, 8)) + 1;
    ResetCodec;
  end;
  FWaiting := False;

  RawPcm := GetBit(FGb);
  { no filter yet: this tile continues what the decoder never began }
  if (not RawPcm) and (FLms[0].Order = 0) then
    Exit;
  for I := 0 to FChannels - 1 do
    FCoded[I] := True;
  if not RawPcm then
  begin
    for I := 0 to FChannels - 1 do
      FCoded[I] := GetBit(FGb);
    DoLpc := False;
    if FV3Rtm then
      DoLpc := GetBit(FGb);
    if DoLpc then
    begin
      Fail('an inverse LPC filter');
      Exit;
    end;
  end;
  if FGb.Limit - FGb.Pos < 1 then
    Exit;
  if GetBit(FGb) then
    Padding := Integer(GetBits(FGb, 5))
  else
    Padding := 0;

  if RawPcm then
  begin
    Bits := FBits - Padding;
    if Bits <= 0 then
      Exit;
    for I := 0 to FChannels - 1 do
      for J := 0 to SubLen - 1 do
        FRes[I][J] := GetSigned(FGb, Bits);
  end
  else
  begin
    if FBits < Padding then
      Exit;
    for I := 0 to FChannels - 1 do
      if FCoded[I] then
      begin
        if not ChannelResidues(I, SubLen) then
          Exit;                             // its bits end before its residues
        if FSeekable then
          HighUpdateSpeed(I)
        else
          NormalUpdateSpeed(I);
        if FBits > 16 then
          RevertCdlms32(I, SubLen)
        else
          RevertCdlms16(I, SubLen);
      end
      else
        FillChar(FRes[I][0], SubLen * SizeOf(Integer), 0);
    if FMclms then
      RevertMclms(SubLen);
    if FInterCh then
      RevertInterCh(SubLen);
    if FAcFilter then
      RevertAcFilter(SubLen);
    if FQuantStep <> 1 then
    begin
      {$push}{$R-}{$Q-}
      for I := 0 to FChannels - 1 do
        for J := 0 to SubLen - 1 do
          FRes[I][J] := FRes[I][J] * FQuantStep;
      {$pop}
    end;
  end;

  { the samples, at the stream's bit depth }
  for I := 0 to Count - 1 do
  begin
    C := ForCur[I];
    if FOutPos[C] + SubLen > FSamplesPerFrame then
      Exit;
    {$push}{$R-}{$Q-}
    if FBits = 16 then
      for J := 0 to SubLen - 1 do
      begin
        V := SmallInt(FRes[C][J]) * (1 shl Padding);
        FOut[C][FOutPos[C] + J] := SmallInt(V);
      end
    else
      for J := 0 to SubLen - 1 do
      begin
        V := Integer(Cardinal(FRes[C][J]) * (Cardinal(256) shl Padding));
        FOut[C][FOutPos[C] + J] := SarLongint(V, 8);
      end;
    {$pop}
    Inc(FOutPos[C], SubLen);
  end;
  for I := 0 to Count - 1 do
  begin
    C := ForCur[I];
    if FChan[C].CurSubframe >= FChan[C].NumSubframes then
      Exit;
    Inc(FChan[C].CurSubframe);
  end;
  Result := 0;
end;

{ One frame from the bits put together. 1: more frames follow in the
  packet; 0: this was the last, or it could not be decoded; below 0: its
  layout makes no sense. FNb is the count of samples it gave. }
function TWmaLosslessDecoder.DecodeFrame: Integer;
var
  Len, I, Skip, Before, Got: Integer;
begin
  FNb := FSamplesPerFrame;
  Len := 0;
  for I := 0 to FChannels - 1 do
    FOutPos[I] := 0;
  if FLenPrefix then
    Len := Integer(GetBits(FGb, FLog2FrameSize));
  if not TileHeader then
  begin
    FPacketLoss := True;
    FNb := 0;
    Exit(-1);
  end;
  if FDrc then
    GetBits(FGb, 8);
  { samples to leave out at the start or the end of the stream }
  if GetBit(FGb) then
  begin
    if GetBit(FGb) then
      GetBits(FGb, Log2Floor(Cardinal(FSamplesPerFrame * 2)));
    if GetBit(FGb) then
    begin
      Skip := Integer(GetBits(FGb, Log2Floor(Cardinal(FSamplesPerFrame * 2))));
      Dec(FNb, Skip);
      if FNb <= 0 then
      begin
        FNb := 0;
        Exit(-1);
      end;
    end;
  end;
  FParsedAll := False;
  for I := 0 to FChannels - 1 do
  begin
    FChan[I].DecodedSamples := 0;
    FChan[I].CurSubframe := 0;
  end;
  while not FParsedAll do
  begin
    Before := FChan[0].DecodedSamples;
    FNotAStart := False;
    Got := Subframe;
    if Before = 0 then
      FFrameIsStart := FSeekable and (Got >= 0);
    if Got < 0 then
    begin
      if FNotAStart and FLenPrefix and (Len >= 2) and (FFrameOffset + Len <= FGb.Limit) then
      begin
        { to the frame's last bit, which says whether another follows }
        FNotAStart := False;
        FNb := 0;
        Inc(FSkipped);
        FGb.Pos := FFrameOffset + Len - 1;
        if GetBit(FGb) then
          Exit(1)
        else
          Exit(0);
      end;
      { a tile that cannot be decoded: nothing of the frame is handed out -
        the channels whose tiles lag would give what was there before }
      FPacketLoss := True;
      FNb := 0;
      Exit(0);
    end;
  end;
  { tiles that read beyond the frame's bits read zeros: no frame }
  if FGb.Pos > FGb.Limit then
  begin
    FPacketLoss := True;
    FNb := 0;
    Exit(0);
  end;
  if FLenPrefix then
  begin
    if Len <> (FGb.Pos - FFrameOffset) + 2 then
    begin
      FPacketLoss := True;
      FNb := 0;
      Exit(0);
    end;
    Inc(FGb.Pos, Len - (FGb.Pos - FFrameOffset) - 1);
  end;
  if GetBit(FGb) then
    Result := 1
  else
    Result := 0;
end;

{ Bits of the packet join those of the frame. Not AAppend: they begin a
  frame; AAppend: they end the one begun in the packet before. }
procedure TWmaLosslessDecoder.SaveBits(ALen: Integer; AAppend: Boolean);
var
  BufLen: Integer;
begin
  if not AAppend then
  begin
    { the frame's bits keep their place in a byte, so whole bytes move }
    FFrameOffset := FPgb.Pos and 7;
    FNumSaved := FFrameOffset;
    FFrame[0] := 0;
  end;
  BufLen := (FNumSaved + ALen + 8) shr 3;
  if (ALen <= 0) or (BufLen > FMaxFrameBytes) or (FPgb.Pos < 0) or (FPgb.Pos + ALen > FPgb.Limit) then
  begin
    FPacketLoss := True;
    FNumSaved := 0;
    Exit;
  end;
  CopyBits(@FFrame[0], FNumSaved, FPgb.Buf, FPgb.Pos, ALen);
  Inc(FNumSaved, ALen);
  Inc(FPgb.Pos, ALen);
  FGb.Buf := @FFrame[0];
  FGb.Limit := FNumSaved;
  FGb.Pos := FFrameOffset;
end;

{ The start of a packet: its number, and the bits that end the frame begun
  in the packet before }
procedure TWmaLosslessDecoder.NewPacket;
var
  Seq, PrevBits, Remaining: Integer;
begin
  FPacketDone := False;
  Seq := Integer(GetBits(FPgb, 4));
  GetBits(FPgb, 2);
  PrevBits := Integer(GetBits(FPgb, FLog2FrameSize));
  { a packet is missing }
  if (not FPacketLoss) and (((FPacketSeq + 1) and $F) <> Seq) then
    FPacketLoss := True;
  FPacketSeq := Seq;
  if PrevBits > 0 then
  begin
    Remaining := FPgb.Limit - FPgb.Pos;
    if PrevBits >= Remaining then
    begin
      PrevBits := Remaining;
      FPacketDone := True;
    end;
    SaveBits(PrevBits, True);
    if PrevBits < Remaining then
    begin
      { the frame ends here. Only one whose beginning is held is decoded:
        after a Reset the bits in front of this packet are missing }
      if (not FPacketLoss) and FHaveStart then
      begin
        FBeganHere := False;
        DecodeFrame;
      end
      else
        FNumSaved := 0;
      FHaveStart := False;
    end
    else if not FHaveStart then
      FNumSaved := 0;
  end
  else
    FHaveStart := False;
  if FPacketLoss then
  begin
    { nothing of a frame that is not whole is kept: the decoder begins with
      the first frame of this packet }
    FNumSaved := 0;
    FPacketLoss := False;
    FHaveStart := False;
    if not FFresh then
      FLostHere := True;
  end;
  FFresh := False;
end;

function TWmaLosslessDecoder.GetPacketLost: Boolean;
begin
  Result := FPacketLoss or FLostHere;
end;

{ A further frame of the packet }
procedure TWmaLosslessDecoder.MoreOfPacket;
var
  FrameSize, Remaining: Integer;
  Peek: TWmaBits;
begin
  Remaining := FPgb.Limit - FPgb.Pos;
  FrameSize := 0;
  if FLenPrefix and (Remaining > FLog2FrameSize) then
  begin
    Peek := FPgb;
    FrameSize := Integer(GetBits(Peek, FLog2FrameSize));
  end;
  if FLenPrefix and (FrameSize > 0) and (FrameSize <= Remaining) then
  begin
    SaveBits(FrameSize, False);
    if not FPacketLoss then
    begin
      FBeganHere := True;
      FPacketDone := DecodeFrame = 0;
    end;
  end
  else if (not FLenPrefix) and (FNumSaved > FGb.Pos) then
  begin
    FBeganHere := True;
    FPacketDone := DecodeFrame = 0;
  end
  else
    FPacketDone := True;
end;

procedure TWmaLosslessDecoder.Feed(AData: PByte; ASize: Integer);
begin
  if ASize > FBlockAlign then
    ASize := FBlockAlign;
  if (AData = nil) or (ASize <= 0) then
  begin
    FPacketFinished := True;
    Exit;
  end;
  Move(AData^, FPacket[0], ASize);
  FillChar(FPacket[ASize], PAD, 0);
  FPacketBytes := ASize;
  FPgb.Buf := @FPacket[0];
  FPgb.Limit := ASize * 8;
  FPgb.Pos := 0;
  FFirstCall := True;
  FPacketFinished := False;
  FTailStart := False;
  FLostHere := False;
end;

function TWmaLosslessDecoder.NextFrame(out ASamples: Integer): Boolean;
var
  Rounds, Remaining: Integer;
begin
  ASamples := 0;
  Result := False;
  Rounds := 0;
  while not FPacketFinished do
  begin
    Inc(Rounds);
    { every round takes bits of the packet or ends it }
    if Rounds > FBlockAlign * 8 + 16 then
    begin
      FPacketFinished := True;
      FPacketLoss := True;
      Break;
    end;
    FNb := 0;
    if FFirstCall then
    begin
      FFirstCall := False;
      NewPacket;
    end
    else
      MoreOfPacket;
    Remaining := FPgb.Limit - FPgb.Pos;
    if Remaining < 0 then
      FPacketLoss := True;
    { what is left begins a frame that ends in the next packet }
    if FPacketDone and (not FPacketLoss) and (Remaining > 0) then
    begin
      SaveBits(Remaining, False);
      if not FPacketLoss then
      begin
        FTailStart := True;
        FHaveStart := True;
      end;
    end;
    if FPacketLoss then
      FHaveStart := False;
    if FPacketLoss or FPacketDone or ((FPgb.Pos shr 3) >= FPacketBytes) then
      FPacketFinished := True;
    { a frame decoded after something of the packet, or in front of it, was
      lost stands on filters that are not its own: it is not handed out, and
      the packet ends here (the caller learns of the loss) }
    if (FNb > 0) and (FPacketLoss or FLostHere) then
    begin
      FNb := 0;
      FPacketFinished := True;
    end;
    if FNb > 0 then
    begin
      CheckGuards;
      Inc(FFramesOut);
      ASamples := FNb;
      Exit(True);
    end;
  end;
  CheckGuards;
end;

function TWmaLosslessDecoder.Drain(out ASamples: Integer): Boolean;
var
  Rounds: Integer;
begin
  ASamples := 0;
  Result := False;
  Rounds := 0;
  FPacketDone := False;
  while FHaveStart and (FNumSaved > FGb.Pos) and not FPacketLoss do
  begin
    Inc(Rounds);
    if Rounds > 64 then
      Break;
    FNb := 0;
    FBeganHere := True;
    if DecodeFrame <= 0 then
      FNumSaved := 0;
    if FNb > 0 then
    begin
      CheckGuards;
      Inc(FFramesOut);
      ASamples := FNb;
      Exit(True);
    end;
  end;
  CheckGuards;
end;

end.
