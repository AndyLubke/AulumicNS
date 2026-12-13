unit ALReaderVorbis;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaderVorbis
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Reads Ogg Vorbis files: the packets come from ALOgg, the samples from
  ALDecVorbis. The samples come out as the engine takes them from every PCM
  reader: interleaved, little-endian, 24 bit signed.

  Where the music begins and ends is said by the positions of the pages (the
  count of samples at the end of the last packet a page completes): a first
  page whose position is smaller than the samples of its packets cuts the
  start, the last page's position cuts the end. So the length is exact to
  the sample, and tracks that belong together play without a gap.

  A packet needs the packet before it (the two blocks overlap), and nothing
  older. After a seek the reader starts a little in front of the target and
  takes its place from the stream: from the first packet that begins behind
  the page it landed on when the packet before it was decoded, else from the
  next page's position. Only when it knows its place at or before the target
  does it hand out samples, so a seek gives the samples of a straight read.

  A part of the file that is lost (a damaged page, a packet that cannot be
  decoded) is silence of its length; DamagedFrames counts such places.

  Samples above full scale (a lossy format can hold them) are limited to
  full scale. Of a file with several streams the first one is played. The
  file name is UTF-8.
  =============================================================================}

interface

uses
  SysUtils, Classes, ALOgg, ALDecVorbis;

type

  { TVorbisReader }

  TVorbisReader = class
  private
    FOgg: TOggReader;
    FDecoder: TVorbisDecoder;
    FSampleRate: Cardinal;
    FChannels: Word;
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
    FPosKnown, FHavePrev, FAtStart, FEnded: Boolean;
    FLostFrom: Int64;      // >= 0: sound is missing from this position on
    FTarget: Int64;        // samples before this position are dropped
    { the samples of the last packet that are still to hand out }
    FSrc: array[0..VORBIS_MAX_CHANNELS - 1] of PDouble;
    FHave, FHavePos: Integer;
    FHaveStart: Int64;     // the position of the first of them as decoded
    FSilence: Int64;       // frames of silence to hand out before them
    procedure Open(AStream: TStream);
    procedure Restart;
    procedure Lost;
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

    property SampleRate: Cardinal read FSampleRate;
    property Channels: Word read FChannels;
    property BitrateKbps: Integer read FBitrateKbps;
    property TotalFrames: Int64 read FTotalFrames;
    { places where sound was lost and replaced by silence }
    property DamagedFrames: Integer read FDamaged;
    { pages whose position was not the one counted up to them (none in a
      sound file) }
    property PositionDrifts: Integer read FDrifts;
  end;

implementation

uses
  Math, AuAudioTypes;

const
  OUT_BYTES = 3;
  { a bit rate above this is no bit rate of a sound file }
  MAX_KBPS = 100000;
  ERR_NOT_VORBIS = 'This Ogg file holds %s, not Vorbis.';
  ERR_NO_HEADERS = 'Could not find audio data in Ogg Vorbis file.';

constructor TVorbisReader.Create(const FileName: string);
begin
  inherited Create;
  Open(AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite));
end;

constructor TVorbisReader.CreateOnStream(AStream: TStream);
begin
  inherited Create;
  Open(AStream);
end;

destructor TVorbisReader.Destroy;
begin
  FDecoder.Free;
  FOgg.Free;
  inherited Destroy;
end;

procedure TVorbisReader.Open(AStream: TStream);
var
  Pk: TOggPacket;
  Block, PrevBlock: Integer;
  Sum, Last, Most, At: Int64;
  Rate: Double;
begin
  { the Ogg reader frees the stream, also when it refuses the file }
  FOgg := TOggReader.Create(AStream, True);
  if FOgg.Kind <> okVorbis then
    raise EVorbisError.CreateFmt(ERR_NOT_VORBIS, [OggKindName(FOgg.Kind)]);
  FDecoder := TVorbisDecoder.Create;

  if not FOgg.ReadPacket(Pk) then
    raise EVorbisError.Create(ERR_NO_HEADERS);
  FDecoder.ReadIdHeader(Pk.Data, Pk.Size);
  FHeaderBytes := Pk.Size;
  { the tags }
  if (not FOgg.ReadPacket(Pk)) or (Pk.Size < 7) or (Pk.Data[0] <> 3) then
    raise EVorbisError.Create(ERR_NO_HEADERS);
  Inc(FHeaderBytes, Pk.Size);
  if not FOgg.ReadPacket(Pk) then
    raise EVorbisError.Create(ERR_NO_HEADERS);
  FDecoder.ReadSetupHeader(Pk.Data, Pk.Size);
  Inc(FHeaderBytes, Pk.Size);
  FSampleRate := FDecoder.SampleRate;
  FChannels := FDecoder.Channels;

  { the position of the first sample: what the first page with sound says,
    less the samples of its packets }
  FOrigin := 0;
  Sum := 0;
  PrevBlock := 0;
  while FOgg.ReadPacket(Pk) do
  begin
    Block := FDecoder.PacketBlock(Pk.Data, Pk.Size);
    if Block > 0 then
    begin
      if PrevBlock > 0 then
        Inc(Sum, (PrevBlock + Block) div 4);
      PrevBlock := Block;
    end;
    if (Pk.Granule >= 0) and (Pk.Granule < OGG_MAX_GRANULE) then
    begin
      FOrigin := Pk.Granule - Sum;
      { a file of one page: its position cuts the end, not the start }
      if (FOrigin < 0) and Pk.Last then
        FOrigin := 0;
      Break;
    end;
  end;
  FFirstPos := Max(FOrigin, 0);
  Last := FOgg.LastGranule;
  FEndPos := Max(Last, FFirstPos);
  { a packet has at least one byte in its page and stands for half a long
    block at most: a last position beyond what the bytes of the file can
    hold is not believed. The end is then where the packets lead, counted
    from the last position that can be. }
  Most := Max(FOgg.DataEnd, 0) * (FDecoder.BlockSize(True) div 2);
  if FEndPos - FFirstPos > Most then
  begin
    FOgg.Rewind;
    FOgg.ReadPacket(Pk);
    FOgg.ReadPacket(Pk);
    FOgg.ReadPacket(Pk);
    At := FOrigin;
    PrevBlock := 0;
    while FOgg.ReadPacket(Pk) do
    begin
      Block := FDecoder.PacketBlock(Pk.Data, Pk.Size);
      if Block > 0 then
      begin
        if PrevBlock > 0 then
          Inc(At, (PrevBlock + Block) div 4);
        PrevBlock := Block;
      end;
      if (Pk.Granule >= At) and (Pk.Granule - FFirstPos <= Most) then
        At := Pk.Granule;
    end;
    FEndPos := Max(At, FFirstPos);
  end;
  FTotalFrames := FEndPos - FFirstPos;
  FBitrateKbps := 0;
  if FTotalFrames > 0 then
  begin
    Rate := (FOgg.DataEnd - FHeaderBytes) * 8.0 * FSampleRate / FTotalFrames / 1000.0;
    if (Rate > 0) and (Rate < MAX_KBPS) then
      FBitrateKbps := Round(Rate);
  end;
  if (FBitrateKbps <= 0) and (FDecoder.NominalBitrate > 0) then
    FBitrateKbps := FDecoder.NominalBitrate div 1000;
  FLostFrom := -1;
  FTarget := FFirstPos;
  Restart;
end;

{ Back to the first sound packet }
procedure TVorbisReader.Restart;
var
  Pk: TOggPacket;
  I: Integer;
begin
  FOgg.Rewind;
  for I := 1 to 3 do
    FOgg.ReadPacket(Pk);
  FDecoder.Reset;
  FHavePrev := False;
  FAtStart := True;
  FPos := FOrigin;
  FPosKnown := True;
  FEnded := False;
  FHave := 0;
  FHavePos := 0;
  FSilence := 0;
end;

{ Sound is missing from here on: the place is taken from the stream again }
procedure TVorbisReader.Lost;
begin
  FDecoder.Reset;
  FHavePrev := False;
  if FPosKnown and (FLostFrom < 0) and (FTarget <= FPos) then
    FLostFrom := FPos;
  FPosKnown := False;
end;

{ Decodes the next packet and keeps what of its samples is to hand out.
  False at the end of the stream. }
function TVorbisReader.DecodeNext: Boolean;
var
  Pk: TOggPacket;
  N, Ch, Front: Integer;
  Ok, HadPrev, WasStart: Boolean;
  Start, Gap: Int64;
  Known: Boolean;
begin
  FHave := 0;
  FHavePos := 0;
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
  Result := True;
  if Pk.AfterGap then
    Lost;
  if Pk.Start >= 0 then
  begin
    FPos := Pk.Start;
    FPosKnown := True;
  end;

  HadPrev := FHavePrev;
  WasStart := FAtStart;
  FAtStart := False;
  Ok := FDecoder.Decode(Pk.Data, Pk.Size, N);
  if Ok then
    FHavePrev := True
  else
  begin
    N := 0;
    Lost;
  end;
  { how many samples a packet stands for is known only with the packet
    before it; the first packet of the stream stands for none }
  if FPosKnown and Ok and (HadPrev or WasStart) then
  begin
    Start := FPos;
    FPos := FPos + N;
  end
  else
  begin
    if FPosKnown then
      Lost;
    Start := 0;
  end;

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
  for Ch := 0 to FChannels - 1 do
    FSrc[Ch] := FDecoder.Samples(Ch);
  FHave := N;
  FHavePos := Front;
end;

function TVorbisReader.ReadData(Buffer: Pointer; Count: Integer): Integer;
const
  FULL_POS = 8388607;
  FULL_NEG = -8388608;
var
  OutFrame, Wanted, N, I, C, V: Integer;
  X: Double;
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
          X := FSrc[C][I] * 8388608.0;
          if X >= FULL_POS then
            V := FULL_POS
          else if X <= FULL_NEG then
            V := FULL_NEG
          else
            V := Round(X);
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

procedure TVorbisReader.SeekFrame(AFrame: Int64);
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
  Margin := FDecoder.BlockSize(True) * 2;
  repeat
    if (Target - Margin <= FFirstPos) or not FOgg.SeekGranule(Target - Margin, Found) then
    begin
      Restart;
      Break;
    end;
    FDecoder.Reset;
    FHavePrev := False;
    FAtStart := False;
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
      Break;
    end;
    Margin := Margin * 4;
  until False;
end;

procedure TVorbisReader.Seek(Percent: Double);
begin
  SeekFrame(Round(EnsureRange(Percent, 0.0, 1.0) * FTotalFrames));
end;

function TVorbisReader.GetProgress: Double;
begin
  if FTotalFrames <= 0 then
    Result := 0.0
  else
    Result := Double(FFramesRead) / Double(FTotalFrames);
  if Result > 1.0 then
    Result := 1.0;
end;

function TVorbisReader.DataSize: Int64;
begin
  Result := FTotalFrames * FChannels * OUT_BYTES;
end;

function TVorbisReader.BitsPerSample: Word;
begin
  Result := 24;
end;

end.
