unit ALReaderOpus;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaderOpus
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Reads Ogg Opus files (RFC 7845): the packets come from ALOgg, the samples
  from ALDecOpus. The samples come out as the engine takes them from every
  PCM reader: interleaved, little-endian, 24 bit signed, always at 48 kHz -
  the rate Opus works at, whatever the rate of the sound it was made from.

  The head of the file says how many samples at the start are the encoder's
  run-in and are left out, and a gain that belongs to the sound and is
  applied here. The positions of the pages count the samples up to the end
  of the last packet a page completes; the last page's position cuts the
  end. So the length is exact to the sample and tracks that belong together
  play without a gap.

  A file with more than two channels holds several streams of one or two
  channels; each packet carries one packet of every stream, one behind the
  other, and a table in the head says which channel of which stream is which
  channel of the file. The channels are in the order of Ogg Vorbis.

  A frame builds on the frames before it, so after a seek the reader starts
  a second in front of the target and drops what it decodes up to it. With
  frames of the music codec the sound is by then that of a straight read.
  Frames of the speech codec keep a trace of where decoding began for much
  longer, so there the sound after a seek can differ slightly from a
  straight read.

  A part of the file that is lost (a damaged page, a packet that cannot be
  decoded) is silence of its length; DamagedFrames counts such places.

  Samples above full scale (a lossy format can hold them) are limited to
  full scale. Of a file with several Ogg streams the first one is played.
  The file name is UTF-8.
  =============================================================================}

interface

uses
  SysUtils, Classes, ALOgg, ALDecOpus;

const
  OPUS_MAX_CHANNELS = 8;
  OPUS_RATE = 48000;

type
  EOpusError = class(Exception);

  { TOpusReader }

  TOpusReader = class
  private
    FOgg: TOggReader;
    FDecoders: array[0..OPUS_MAX_CHANNELS - 1] of TOpusDecoder;
    FPcm: array[0..OPUS_MAX_CHANNELS - 1] of array of Double;
    FStreams, FCoupled: Integer;
    FMapStream, FMapChannel: array[0..OPUS_MAX_CHANNELS - 1] of Integer;   // -1: a silent channel
    FChannels: Word;
    FPreSkip: Integer;
    FGain: Double;
    FDecodedPackets: Int64;
    FSkipTo: Int64;        // packets that end at or in front of it are not decoded (0: none)
    FGainDB: Double;
    FInputRate: Cardinal;
    FBitrateKbps: Integer;
    FHeaderBytes: Int64;
    FOrigin: Int64;        // the position of the first sample the decoder hands out
    FFirstPos: Int64;      // the position of the first sample of the music
    FEndPos: Int64;        // the position behind the last one
    FTotalFrames: Int64;
    FFramesRead: Int64;
    FDamaged, FDrifts: Integer;
    { where the decoder is }
    FPos: Int64;           // the position behind the last packet
    FPosKnown, FEnded: Boolean;
    FLostFrom: Int64;      // >= 0: sound is missing from this position on
    FTarget: Int64;        // samples before this position are dropped
    { the samples of the last packet that are still to hand out }
    FHave, FHavePos: Integer;
    FHaveStart: Int64;
    FSilence: Int64;       // frames of silence to hand out before them
    procedure Open(AStream: TStream);
    procedure ReadHead(AData: PByte; ASize: Integer);
    procedure Restart;
    procedure Lost;
    procedure ResetDecoders;
    function DecodePacket(AData: PByte; ASize: Integer): Integer;
    function DecodeNext: Boolean;
  public
    constructor Create(const FileName: string);
    { AStream is freed with the reader }
    constructor CreateOnStream(AStream: TStream);
    destructor Destroy; override;

    function ReadData(Buffer: Pointer; Count: Integer): Integer;
    function GetProgress: Double;
    procedure Seek(Percent: Double);
    { the next sample read is the AFrame-th of the music }
    procedure SeekFrame(AFrame: Int64);
    function DataSize: Int64;
    function BitsPerSample: Word;

    property SampleRate: Cardinal read FInputRate;
    property Channels: Word read FChannels;
    property BitrateKbps: Integer read FBitrateKbps;
    property TotalFrames: Int64 read FTotalFrames;
    { the samples left out at the start, and the gain of the head in dB }
    property PreSkip: Integer read FPreSkip;
    property HeadGainDB: Double read FGainDB;
    { places where sound was lost and replaced by silence }
    property DamagedFrames: Integer read FDamaged;
    { the packets decoded since the file was opened }
    property PacketsDecoded: Int64 read FDecodedPackets;
    { pages whose position was not the one counted up to them (none in a
      sound file) }
    property PositionDrifts: Integer read FDrifts;
  end;

{ True for an Ogg file whose sound is Opus (whatever its name ends with).
  False also for a file that cannot be read. }
function OggHoldsOpus(const FileName: string): Boolean;

implementation

uses
  Math, AuAudioTypes;

const
  OUT_BYTES = 3;
  MAX_KBPS = 100000;
  { what is decoded in front of the target of a seek }
  SEEK_RUN_IN = OPUS_RATE;
  { the most a packet of one byte can stand for }
  MOST_PER_BYTE = 2880;
  ERR_NOT_OPUS = 'This Ogg file holds %s, not Opus.';
  ERR_NO_HEADERS = 'Could not find audio data in Ogg Opus file.';
  ERR_VERSION = 'This Opus file is of a version that is not supported.';
  ERR_LAYOUT = 'This Opus file has a channel layout that is not supported (mapping family %d).';
  ERR_HEAD = 'The head of this Opus file is damaged.';

function OggHoldsOpus(const FileName: string): Boolean;
var
  Ogg: TOggReader;
begin
  Result := False;
  try
    Ogg := TOggReader.Create(AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite), True);
    try
      Result := Ogg.Kind = okOpus;
    finally
      Ogg.Free;
    end;
  except
    on Exception do
      Result := False;
  end;
end;

constructor TOpusReader.Create(const FileName: string);
begin
  inherited Create;
  Open(AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite));
end;

constructor TOpusReader.CreateOnStream(AStream: TStream);
begin
  inherited Create;
  Open(AStream);
end;

destructor TOpusReader.Destroy;
var
  I: Integer;
begin
  for I := 0 to OPUS_MAX_CHANNELS - 1 do
    FDecoders[I].Free;
  FOgg.Free;
  inherited Destroy;
end;

procedure TOpusReader.ReadHead(AData: PByte; ASize: Integer);
var
  Family, I, Ix: Integer;
  Q8: SmallInt;
begin
  if (ASize < 19) or (CompareByte(AData^, PChar('OpusHead')^, 8) <> 0) then
    raise EOpusError.Create(ERR_NO_HEADERS);
  if AData[8] > 15 then
    raise EOpusError.Create(ERR_VERSION);
  FChannels := AData[9];
  FPreSkip := AData[10] or (AData[11] shl 8);
  Q8 := SmallInt(Word(AData[16] or (AData[17] shl 8)));
  FGainDB := Q8 / 256.0;
  FGain := Power(10.0, FGainDB / 20.0);
  Family := AData[18];
  if FChannels < 1 then
    raise EOpusError.Create(ERR_HEAD);
  if Family = 0 then
  begin
    if FChannels > 2 then
      raise EOpusError.Create(ERR_HEAD);
    FStreams := 1;
    FCoupled := FChannels - 1;
    for I := 0 to FChannels - 1 do
    begin
      FMapStream[I] := 0;
      FMapChannel[I] := I;
    end;
  end
  else if Family = 1 then
  begin
    if (FChannels > OPUS_MAX_CHANNELS) or (ASize < 21 + FChannels) then
      raise EOpusError.Create(ERR_HEAD);
    FStreams := AData[19];
    FCoupled := AData[20];
    if (FStreams < 1) or (FStreams > OPUS_MAX_CHANNELS) or (FCoupled > FStreams) then
      raise EOpusError.Create(ERR_HEAD);
    for I := 0 to FChannels - 1 do
    begin
      Ix := AData[21 + I];
      if Ix = 255 then
      begin
        FMapStream[I] := -1;
        FMapChannel[I] := 0;
      end
      else if Ix < 2 * FCoupled then
      begin
        FMapStream[I] := Ix div 2;
        FMapChannel[I] := Ix and 1;
      end
      else if Ix < FStreams + FCoupled then
      begin
        FMapStream[I] := Ix - FCoupled;
        FMapChannel[I] := 0;
      end
      else
        raise EOpusError.Create(ERR_HEAD);
    end;
  end
  else
    raise EOpusError.CreateFmt(ERR_LAYOUT, [Family]);
  for I := 0 to FStreams - 1 do
  begin
    FDecoders[I] := TOpusDecoder.Create(1 + Ord(I < FCoupled));
    SetLength(FPcm[I], OPUS_MAX_PACKET_SAMPLES * FDecoders[I].Channels);
  end;
end;

procedure TOpusReader.Open(AStream: TStream);
var
  Pk: TOggPacket;
  Sum, Most, At: Int64;
  Rate: Double;
begin
  { the Ogg reader frees the stream, also when it refuses the file }
  FOgg := TOggReader.Create(AStream, True);
  if FOgg.Kind <> okOpus then
    raise EOpusError.CreateFmt(ERR_NOT_OPUS, [OggKindName(FOgg.Kind)]);
  FInputRate := OPUS_RATE;
  if not FOgg.ReadPacket(Pk) then
    raise EOpusError.Create(ERR_NO_HEADERS);
  ReadHead(Pk.Data, Pk.Size);
  FHeaderBytes := Pk.Size;
  { the tags }
  if (not FOgg.ReadPacket(Pk)) or (Pk.Size < 8) or (CompareByte(Pk.Data^, PChar('OpusTags')^, 8) <> 0) then
    raise EOpusError.Create(ERR_NO_HEADERS);
  Inc(FHeaderBytes, Pk.Size);

  { the position of the first sample: what the first page with sound says,
    less the samples of its packets }
  FOrigin := 0;
  Sum := 0;
  while FOgg.ReadPacket(Pk) do
  begin
    Inc(Sum, OpusHeadSamples(Pk.Data, Pk.Size));
    if (Pk.Granule >= 0) and (Pk.Granule < OGG_MAX_GRANULE) then
    begin
      FOrigin := Pk.Granule - Sum;
      { a file of one page: its position cuts the end, not the start }
      if (FOrigin < 0) and Pk.Last then
        FOrigin := 0;
      Break;
    end;
  end;
  if FOrigin < 0 then
    FOrigin := 0;
  FFirstPos := FOrigin + FPreSkip;
  FEndPos := Max(FOgg.LastGranule, FFirstPos);
  { a last position beyond what the bytes of the file can hold is not
    believed: the end is then where the packets lead, counted from the last
    position that can be }
  Most := Max(FOgg.DataEnd, 0) * MOST_PER_BYTE;
  if FEndPos - FFirstPos > Most then
  begin
    FOgg.Rewind;
    FOgg.ReadPacket(Pk);
    FOgg.ReadPacket(Pk);
    At := FOrigin;
    while FOgg.ReadPacket(Pk) do
    begin
      Inc(At, OpusHeadSamples(Pk.Data, Pk.Size));
      if (Pk.Granule >= At) and (Pk.Granule - FFirstPos <= Most) then
        At := Pk.Granule;
    end;
    FEndPos := Max(At, FFirstPos);
  end;
  FTotalFrames := FEndPos - FFirstPos;
  FBitrateKbps := 0;
  if FTotalFrames > 0 then
  begin
    Rate := (FOgg.DataEnd - FHeaderBytes) * 8.0 * OPUS_RATE / FTotalFrames / 1000.0;
    if (Rate > 0) and (Rate < MAX_KBPS) then
      FBitrateKbps := Round(Rate);
  end;
  FLostFrom := -1;
  FTarget := FFirstPos;
  Restart;
end;

procedure TOpusReader.ResetDecoders;
var
  I: Integer;
begin
  for I := 0 to FStreams - 1 do
    FDecoders[I].Lost;
end;

{ Back to the first sound packet }
procedure TOpusReader.Restart;
var
  Pk: TOggPacket;
begin
  FOgg.Rewind;
  FOgg.ReadPacket(Pk);
  FOgg.ReadPacket(Pk);
  ResetDecoders;
  FPos := FOrigin;
  FPosKnown := True;
  FSkipTo := 0;
  FEnded := False;
  FHave := 0;
  FHavePos := 0;
  FSilence := 0;
end;

{ Sound is missing from here on: the place is taken from the stream again }
procedure TOpusReader.Lost;
begin
  ResetDecoders;
  if FPosKnown and (FLostFrom < 0) and (FTarget <= FPos) then
    FLostFrom := FPos;
  FPosKnown := False;
end;

{ One packet of the file: a packet of every stream. The samples per
  channel, or -1. }
function TOpusReader.DecodePacket(AData: PByte; ASize: Integer): Integer;
var
  I, N, Used: Integer;
begin
  Result := -1;
  Inc(FDecodedPackets);
  for I := 0 to FStreams - 1 do
  begin
    if ASize <= 0 then
      Exit(-1);
    N := FDecoders[I].DecodePart(AData, ASize, I < FStreams - 1, @FPcm[I][0], Used);
    if (N <= 0) or ((I > 0) and (N <> Result)) then
      Exit(-1);
    Result := N;
    Inc(AData, Used);
    Dec(ASize, Used);
  end;
end;

{ Decodes the next packet and keeps what of its samples is to hand out.
  False at the end of the stream. }
function TOpusReader.DecodeNext: Boolean;
var
  Pk: TOggPacket;
  N, Front: Integer;
  Start, Gap: Int64;
  Known: Boolean;
begin
  FHave := 0;
  FHavePos := 0;
  repeat
    if FEnded or not FOgg.ReadPacket(Pk) then
    begin
      FEnded := True;
      { sound was lost and the stream never said its place again: silence
        up to the end }
      if FLostFrom >= 0 then
      begin
        FSilence := Max(FEndPos - FLostFrom, 0);
        FLostFrom := -1;
        Inc(FDamaged);
      end;
      Exit(False);
    end;
    { after a seek that had to begin at the start of the file, the packets
      far in front of the target are passed over by their length alone }
    if (not FPosKnown) or Pk.AfterGap or (Pk.Start >= 0) or (FPos >= FSkipTo) then
      Break;
    N := OpusHeadSamples(Pk.Data, Pk.Size);
    if (N <= 0) or (FPos + N > FSkipTo) then
      Break;
    FPos := FPos + N;
    if (Pk.Granule >= 0) and (not Pk.Last) and (Pk.Granule <= FEndPos) then
      FPos := Pk.Granule;
  until False;
  FSkipTo := 0;
  Result := True;
  if Pk.AfterGap then
    Lost;
  if Pk.Start >= 0 then
  begin
    FPos := Pk.Start;
    FPosKnown := True;
  end;

  N := DecodePacket(Pk.Data, Pk.Size);
  if N <= 0 then
  begin
    N := 0;
    Lost;
  end;
  Start := FPos;
  if FPosKnown then
    FPos := FPos + N;

  { the position of the stream's last page is where the music ends, which
    may lie in front of the end of its last packet: no place is taken
    from it }
  if (Pk.Granule >= 0) and (FPosKnown or not Pk.Last) and (Pk.Last or (Pk.Granule < OGG_MAX_GRANULE)) then
  begin
    Known := FPosKnown;
    if not FPosKnown then
    begin
      Start := Pk.Granule - N;
      FPosKnown := True;
    end
    else if (FPos <> Pk.Granule) and not ((FPos > Pk.Granule) and (Pk.Last or (Pk.Granule >= FEndPos))) then
      Inc(FDrifts);
    { a page in the middle of the file that says a place behind its end is
      not followed: the packets after it would be cut away as sound behind
      the end. The place is counted on from the packets. }
    if (not Known) or Pk.Last or (Pk.Granule <= FEndPos) then
      FPos := Pk.Granule;
  end;
  if not FPosKnown then
    Exit;

  FHaveStart := Start;
  Front := 0;
  if FLostFrom >= 0 then
  begin
    Gap := Start - FLostFrom;
    if Gap > 0 then
      FSilence := Min(Gap, Max(FEndPos - FLostFrom, 0))
    else if -Gap < N then
      Front := Integer(-Gap)
    else
      Front := N;
    FLostFrom := -1;
    Inc(FDamaged);
  end;
  if Start + Front < FTarget then
    Front := Integer(Min(FTarget - Start, Int64(N)));
  if Start + N > FEndPos then
    N := Integer(Max(FEndPos - Start, 0));
  if Front >= N then
    Exit;
  FHave := N;
  FHavePos := Front;
end;

function TOpusReader.ReadData(Buffer: Pointer; Count: Integer): Integer;
const
  FULL_POS = 8388607;
  FULL_NEG = -8388608;
var
  OutFrame, Wanted, N, I, C, V, S, Step: Integer;
  X, Scale: Double;
  POut: PByte;
begin
  Result := 0;
  OutFrame := OUT_BYTES * FChannels;
  if (Count <= 0) or (OutFrame <= 0) then
    Exit;
  Wanted := Count div OutFrame;
  if FFramesRead + Wanted > FTotalFrames then
    Wanted := Integer(Max(FTotalFrames - FFramesRead, 0));
  POut := PByte(Buffer);
  Scale := 8388608.0 * FGain;

  while Wanted > 0 do
  begin
    if FSilence > 0 then
    begin
      N := Integer(Min(FSilence, Int64(Wanted)));
      FillChar(POut^, N * OutFrame, 0);
      Inc(POut, N * OutFrame);
      Dec(FSilence, N);
    end
    else
    begin
      if FHavePos >= FHave then
      begin
        if (not DecodeNext) and (FSilence = 0) then
          Break;
        Continue;
      end;
      N := Min(Wanted, FHave - FHavePos);
      for I := FHavePos to FHavePos + N - 1 do
        for C := 0 to FChannels - 1 do
        begin
          S := FMapStream[C];
          if S < 0 then
            V := 0
          else
          begin
            Step := FDecoders[S].Channels;
            X := FPcm[S][I * Step + FMapChannel[C]] * Scale;
            if X >= FULL_POS then
              V := FULL_POS
            else if X <= FULL_NEG then
              V := FULL_NEG
            else
              V := Round(X);
          end;
          POut[0] := Byte(V);
          POut[1] := Byte(V shr 8);
          POut[2] := Byte(V shr 16);
          Inc(POut, 3);
        end;
      Inc(FHavePos, N);
    end;
    Dec(Wanted, N);
    Inc(FFramesRead, N);
    Inc(Result, N * OutFrame);
  end;
end;

procedure TOpusReader.SeekFrame(AFrame: Int64);
var
  Target, Margin, Found: Int64;
begin
  if AFrame > FTotalFrames then
    AFrame := FTotalFrames;
  if AFrame < 0 then
    AFrame := 0;
  Target := FFirstPos + AFrame;
  FTarget := Target;
  FLostFrom := -1;
  FFramesRead := AFrame;
  Margin := SEEK_RUN_IN;
  repeat
    if (Target - Margin <= FFirstPos) or not FOgg.SeekGranule(Target - Margin, Found) then
    begin
      Restart;
      FSkipTo := Target - SEEK_RUN_IN;
      Break;
    end;
    ResetDecoders;
    FPosKnown := False;
    FEnded := False;
    FHave := 0;
    FHavePos := 0;
    FSilence := 0;
    while (not FPosKnown) and DecodeNext do
      ;
    FLostFrom := -1;
    FSilence := 0;
    if FPosKnown and (FHaveStart <= Target) then
      Break;
    if Margin > FTotalFrames then
    begin
      Restart;
      FSkipTo := Target - SEEK_RUN_IN;
      Break;
    end;
    Margin := Margin * 4;
  until False;
end;

procedure TOpusReader.Seek(Percent: Double);
begin
  SeekFrame(Round(EnsureRange(Percent, 0.0, 1.0) * FTotalFrames));
end;

function TOpusReader.GetProgress: Double;
begin
  if FTotalFrames <= 0 then
    Result := 0.0
  else
    Result := Double(FFramesRead) / Double(FTotalFrames);
  if Result > 1.0 then
    Result := 1.0;
end;

function TOpusReader.DataSize: Int64;
begin
  Result := FTotalFrames * FChannels * OUT_BYTES;
end;

function TOpusReader.BitsPerSample: Word;
begin
  Result := 24;
end;

end.
