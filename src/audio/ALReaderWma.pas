{ =============================================================================
  AulumicNS - ALReaderWma
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The reader of Windows Media Audio Lossless files (.wma): the samples of the
  file as they were stored, 16 or 24 bit, interleaved, the low byte first.

  The file's header says its length only to the millisecond, and a packet of
  sound says neither how many frames it holds nor which sample it begins
  with. What a packet does carry is a time: that of the first frame that
  begins in it (or, where none begins in it, of the next one to begin).
  Every frame but the stream's last has the same number of samples, so a
  time names a frame exactly.

  The decoder can begin only at a frame that brings its own filters. The
  encoder writes one about every tenth frame, and always as the first frame
  of a packet. So the reader begins at a packet whose first frame is such a
  one, and then knows its place from the packet's time; from a packet whose
  first frame is another one nothing comes, and the reader tries the packet
  before. That is how a seek works, how the reader finds its place again
  behind a damaged part, and how the length of the file is found when it is
  opened: from one of its last packets to the end.

  A seek gives exactly the samples a read from the start gives: a frame the
  decoder can begin at carries everything the decoder starts from.

  The stream has no checksums. A part that cannot be decoded (a packet that
  is missing or makes no sense) is silence of its length; and because bytes
  that are wrong may still decode, the reader compares its place with the
  time of every packet it passes: a place that no longer fits is treated as
  a lost part, so the music behind it stays where it belongs. DamagedFrames
  counts such places.

  A file that holds another kind of Windows Media Audio, is protected or has
  no sound is refused with a message that names what it holds.
  =============================================================================}
unit ALReaderWma;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, ALAsf, ALDecWmaLossless;

type
  EWmaFileError = class(Exception);

  TWmaReader = class
  private
    FAsf: TAsfReader;
    FDec: TWmaLosslessDecoder;
    FInputRate: Cardinal;
    FChannels: Word;
    FBits: Integer;
    FBytes: Integer;             // of one sample
    FFrameLen: Integer;          // the samples of a frame
    FTotalFrames: Int64;
    FBitrateKbps: Integer;
    FDamaged: Integer;
    FPacketsDecoded: Int64;
    FBase: Int64;                // the place the first packet's time names
    { where the reader is }
    FPos: Int64;                 // the place behind the frame the decoder handed out last
    FFramesRead: Int64;          // handed out so far
    FInPacket: Boolean;          // the decoder may hold more frames of its packet
    FNextPacket: Int64;          // the packet behind the one the decoder has
    FAtEnd: Boolean;             // the file has no further packet
    FDrained, FEnded: Boolean;
    FHave, FHavePos: Integer;    // of the decoder's frame: its samples, and those handed out
    FSilence: Int64;             // samples of silence to hand out first
    FPending: Integer;           // a frame the decoder holds that was not taken yet
    FRecoveredAt: Int64;         // the packet the reader last began at after a loss (-1: none)
    { the place the first frame behind the next packet must have }
    FExpect: Int64;              // -1: not known
    FFedPlace: Int64;            // what the time of the packet fed last names
    FFirstOfFeed: Boolean;
    FSyncReach: Integer;
    procedure Open(AStream: TStream);
    procedure Restart;
    function PlaceOf(const AObject: TAsfObject): Int64;
    function SyncAtPacket(AIndex: Int64; out APos: Int64): Boolean;
    function NextFrame(out ASamples: Integer; out ALost: Boolean): Boolean;
    procedure Recover;
    procedure MeasureLength;
    function GetChannelMask: Cardinal;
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
    { the speakers the stream names for its channels (0: it names none) }
    property ChannelMask: Cardinal read GetChannelMask;
    { places where sound was lost and replaced by silence }
    property DamagedFrames: Integer read FDamaged;
    { the packets handed to the decoder since the file was opened }
    property PacketsDecoded: Int64 read FPacketsDecoded;
    { the packets read from the file since it was opened }
    function PacketsRead: Int64;
    { how many packets in front of a seek's target a place to begin at is
      looked for (tests make it smaller) }
    property SyncReach: Integer read FSyncReach write FSyncReach;
  end;

{ The file is a Windows Media file whose first audio stream is WMA Lossless.
  False for any other file and for one that cannot be read. }
function WmaHoldsLossless(const FileName: string): Boolean;

implementation

uses
  Math, AuAudioTypes;

const
  { how many packets back a place to begin at is looked for }
  SYNC_REACH = 512;
  MAX_KBPS = 100000;
  { the highest sample rate a file may have: far above any real one, low
    enough that no product of a rate and a time can leave 64 bits }
  MAX_RATE = 1536000;
  { places to begin at near the end whose count to the end is not believed,
    before the length is taken from the header }
  LENGTH_TRIES = 4;
  ERR_RATE = 'This Windows Media file names a sample rate of %d Hz, which is not supported.';  ERR_PROTECTED = 'This Windows Media file is copy-protected and cannot be played.';
  ERR_NO_AUDIO = 'This Windows Media file holds no audio.';
  ERR_OTHER_CODEC = 'This file holds %s, not WMA Lossless.';
  ERR_SPREAD = 'This Windows Media file spreads its sound over several packets, which is not supported.';

function WmaHoldsLossless(const FileName: string): Boolean;
var
  R: TAsfReader;
begin
  Result := False;
  try
    R := TAsfReader.Create(AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite), True);
    try
      Result := (R.Audio.StreamNumber <> 0) and (R.Audio.FormatTag = ASF_TAG_WMA_LOSSLESS);
    finally
      R.Free;
    end;
  except
    Result := False;
  end;
end;

{ ---- TWmaReader ---- }

constructor TWmaReader.Create(const FileName: string);
begin
  inherited Create;
  Open(AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite));
end;

constructor TWmaReader.CreateOnStream(AStream: TStream);
begin
  inherited Create;
  Open(AStream);
end;

destructor TWmaReader.Destroy;
begin
  FDec.Free;
  FAsf.Free;
  inherited Destroy;
end;

procedure TWmaReader.Open(AStream: TStream);
var
  Rate: Double;
  O: TAsfObject;
  First: Int64;
begin
  { the container frees the stream, also when it cannot be read }
  FAsf := TAsfReader.Create(AStream, True);
  if FAsf.Protected_ or FAsf.Audio.Encrypted then
    raise EWmaFileError.Create(ERR_PROTECTED);
  if FAsf.Audio.StreamNumber = 0 then
    raise EWmaFileError.Create(ERR_NO_AUDIO);
  if FAsf.Audio.FormatTag <> ASF_TAG_WMA_LOSSLESS then
    raise EWmaFileError.CreateFmt(ERR_OTHER_CODEC, [AsfCodecName(FAsf.Audio.FormatTag)]);
  if FAsf.Audio.Interleaved then
    raise EWmaFileError.Create(ERR_SPREAD);
  if (FAsf.Audio.SampleRate <= 0) or (FAsf.Audio.SampleRate > MAX_RATE) then
    raise EWmaFileError.CreateFmt(ERR_RATE, [FAsf.Audio.SampleRate]);
  try
    FDec := TWmaLosslessDecoder.Create(FAsf.Audio.Channels, FAsf.Audio.SampleRate, FAsf.Audio.BitsPerSample,
      FAsf.Audio.BlockAlign, FAsf.Audio.Extra);
  except
    on E: EWmaError do
      raise EWmaFileError.Create(E.Message);
  end;
  FInputRate := Cardinal(FAsf.Audio.SampleRate);
  FChannels := Word(FDec.Channels);
  FBits := FDec.BitsPerSample;
  FBytes := FBits div 8;
  FFrameLen := FDec.SamplesPerFrame;
  FSyncReach := SYNC_REACH;
  { the time the stream begins with - not believed when it lies behind that
    of the object after it: one wrong byte there would put every other
    packet in front of the music }
  FBase := 0;
  FAsf.Rewind;
  if FAsf.ReadObject(O) and (O.Packet = 0) and not O.AfterGap then
  begin
    First := PlaceOf(O);
    if FAsf.ReadObject(O) and (not O.AfterGap) and (PlaceOf(O) < First) then
      First := 0;
    FBase := First;
  end;
  MeasureLength;
  FBitrateKbps := 0;
  if FTotalFrames > 0 then
  begin
    Rate := (FAsf.DataEnd - FAsf.DataStart) * 8.0 * FInputRate / FTotalFrames / 1000.0;
    if (Rate > 0) and (Rate < MAX_KBPS) then
      FBitrateKbps := Round(Rate);
  end;
  FDamaged := 0;
  FPacketsDecoded := 0;
  FFramesRead := 0;
  Restart;
end;

function TWmaReader.PacketsRead: Int64;
begin
  Result := FAsf.PacketsLoaded;
end;

function TWmaReader.GetChannelMask: Cardinal;
begin
  Result := FDec.ChannelMask;
end;

function TWmaReader.BitsPerSample: Word;
begin
  Result := Word(FBits);
end;

function TWmaReader.DataSize: Int64;
begin
  Result := FTotalFrames * FChannels * FBytes;
end;

{ The frame a packet's time names, counted from the stream's first }
function TWmaReader.PlaceOf(const AObject: TAsfObject): Int64;
begin
  Result := Round(AObject.TimeMs * Int64(FInputRate) / 1000.0 / FFrameLen) * FFrameLen - FBase;
end;

{ Back to the first packet }
procedure TWmaReader.Restart;
begin
  FAsf.Rewind;
  FDec.Reset;
  FNextPacket := 0;
  FPos := 0;
  FExpect := 0;
  FFirstOfFeed := False;
  FInPacket := False;
  FAtEnd := False;
  FDrained := False;
  FEnded := False;
  FHave := 0;
  FHavePos := 0;
  FSilence := 0;
  FPending := 0;
  FRecoveredAt := -1;
end;

{ Begins at packet AIndex. True: the decoder holds the first frame that
  begins in that packet (FPending samples of it), APos is its place and
  FPos the place behind it. False: nothing can be begun there. }
function TWmaReader.SyncAtPacket(AIndex: Int64; out APos: Int64): Boolean;
var
  O: TAsfObject;
  N: Integer;
  Lost, Got: Boolean;
begin
  Result := False;
  APos := 0;
  FPending := 0;
  if (AIndex < 0) or (AIndex >= FAsf.PacketCount) then
    Exit;
  FAsf.SeekPacket(AIndex);
  { the object must begin in this packet: the read goes no further than the
    next one (for an object that ends there). Walking on to the next audio
    object would read the rest of the file at every try where packets hold
    none. }
  FAsf.ReadLimit := AIndex + 1;
  try
    Got := FAsf.ReadObject(O);
  finally
    FAsf.ReadLimit := High(Int64);
  end;
  if (not Got) or O.AfterGap or (O.Packet <> AIndex) or (O.Size > FDec.BlockAlign) then
    Exit;
  APos := PlaceOf(O);
  if APos < 0 then
    Exit;
  FDec.Reset;
  FDec.Feed(O.Data, O.Size);
  Inc(FPacketsDecoded);
  FNextPacket := AIndex + 1;
  FInPacket := True;
  FAtEnd := False;
  FDrained := False;
  FEnded := False;
  FHave := 0;
  FHavePos := 0;
  FSilence := 0;
  FPos := APos;
  FExpect := APos;
  FFedPlace := APos;
  FFirstOfFeed := False;
  { the decoder begins only with a frame that brings its own filters. Is the
    packet's first frame not such a one, nothing comes of it: a later frame
    would be at a place the packet's time does not give }
  if (not NextFrame(N, Lost)) or Lost then
    Exit;
  { the time of the packet after this one names a place in front of this
    one's: this packet's time is wrong, and nothing can be begun here }
  if FFedPlace < APos then
    Exit;
  { frames with a length of their own can be passed over one by one }
  if FDec.FramesSkipped > 0 then
  begin
    Inc(APos, FDec.FramesSkipped * FFrameLen);
    FPos := APos + N;
  end;
  FPending := N;
  Result := True;
end;

{ The next frame of the stream, in the decoder's buffers; FPos is then the
  place behind it. False with ALost: the place is lost; False without: the
  stream has ended. }
function TWmaReader.NextFrame(out ASamples: Integer; out ALost: Boolean): Boolean;
var
  O: TAsfObject;
  Got: Boolean;
begin
  ASamples := 0;
  ALost := False;
  Result := False;
  repeat
    Got := False;
    if FInPacket then
    begin
      Got := FDec.NextFrame(ASamples);
      if not Got then
      begin
        FInPacket := False;
        if FDec.PacketLost then
        begin
          ALost := True;
          Exit;
        end;
      end;
    end;
    if Got then
    begin
      { the first frame that comes out behind a packet began in the packet
        before, whose time says where it belongs }
      if FFirstOfFeed then
      begin
        FFirstOfFeed := False;
        if (FExpect >= 0) and (FPos <> FExpect) then
        begin
          ALost := True;
          ASamples := 0;
          Exit;
        end;
        FExpect := FFedPlace;
      end;
      Inc(FPos, ASamples);
      Exit(True);
    end;
    if FDrained then
      Exit;
    if FAtEnd or not FAsf.ReadObject(O) then
    begin
      { what the decoder still holds: the stream's last frames, one a call }
      FAtEnd := True;
      if FDec.Drain(ASamples) then
      begin
        Inc(FPos, ASamples);
        Exit(True);
      end;
      FDrained := True;
      if FDec.PacketLost then
        ALost := True;
      Exit;
    end;
    FNextPacket := O.Packet + 1;
    if O.AfterGap or (O.Size > FDec.BlockAlign) then
    begin
      ALost := True;
      Exit;
    end;
    FDec.Feed(O.Data, O.Size);
    Inc(FPacketsDecoded);
    FInPacket := True;
    FFedPlace := PlaceOf(O);
    { frames with a length of their own come out with their own packet:
      their places are not compared }
    FFirstOfFeed := not FDec.FramesHaveLength;
  until False;
end;

{ The place was lost: the reader begins again at the first packet that can
  be begun at }
procedure TWmaReader.Recover;
var
  Q, Lost, Pos: Int64;
begin
  Inc(FDamaged);
  Lost := FPos;
  { the packet fed last may be one to begin at - but never the packet the
    reader began at after the loss before: what follows it was lost again,
    and every loss must leave the reader further on }
  Q := Max(Max(FNextPacket - 1, 0), FRecoveredAt + 1);
  while Q < FAsf.PacketCount do
  begin
    if SyncAtPacket(Q, Pos) and (Pos <= FTotalFrames) then
    begin
      { the read fills the way to the frame held with silence, or leaves out
        what of it was handed out already }
      FRecoveredAt := Q;
      Exit;
    end;
    Inc(Q);
  end;
  { nothing to begin at: silence to the end }
  FRecoveredAt := FAsf.PacketCount;
  FSilence := Max(FTotalFrames - Lost, 0);
  FPos := FTotalFrames;
  FPending := 0;
  FInPacket := False;
  FAtEnd := True;
  FDrained := True;
  FEnded := True;
end;

{ The length of the music: from a packet near the end that can be begun at,
  its place and the samples from there to the end. A length is believed only
  as far as the file's bytes can hold sound - sixteen samples of every
  channel to a bit is more than silence takes - and, where the header says
  how long the music is, up to a second beyond that: one wrong byte in the
  time of a packet near the end would otherwise make a track last for days.
  The count also stops there, so a small file made to give many samples
  cannot keep it going. }
procedure TWmaReader.MeasureLength;
var
  Q, Pos, Most: Int64;
  Said, Limit: Double;
  N, Tries: Integer;
  Lost, Found: Boolean;
begin
  Found := False;
  FTotalFrames := 0;
  Limit := (FAsf.DataEnd - FAsf.DataStart) * 8.0 * 16.0;
  if Limit > 1e15 then
    Limit := 1e15;
  Most := Trunc(Limit);
  Said := FAsf.Duration100ns / 10000000.0 * FInputRate;
  if (Said > 0) and (Said + FInputRate + 2.0 * FFrameLen < Limit) then
    Limit := Said + FInputRate + 2.0 * FFrameLen;
  Tries := 0;
  Q := FAsf.PacketCount - 1;
  while (Q >= 0) and (Q >= FAsf.PacketCount - FSyncReach) and not Found do
  begin
    if SyncAtPacket(Q, Pos) then
    begin
      Lost := False;
      while NextFrame(N, Lost) do
        if FPos > Limit then
        begin
          Lost := True;
          Break;
        end;
      if (not Lost) and (FPos <= Limit) then
      begin
        FTotalFrames := FPos;
        Found := True;
      end
      else
      begin
        Inc(Tries);
        if Tries >= LENGTH_TRIES then
          Break;
      end;
    end;
    Dec(Q);
  end;
  { nothing near the end to count from: what the header says, to the
    millisecond }
  if not Found then
  begin
    if Said > Most then
      FTotalFrames := Most
    else
      FTotalFrames := Round(Said);
  end;
  if FTotalFrames < 0 then
    FTotalFrames := 0;
end;

function TWmaReader.ReadData(Buffer: Pointer; Count: Integer): Integer;
var
  OutFrame, Wanted, N, I, C, V, Front: Integer;
  POut: PByte;
  Lost: Boolean;
  Start: Int64;
  Src: array[0..WMALL_MAX_CHANNELS - 1] of PInteger;
begin
  Src[0] := nil;
  FillChar(Src, SizeOf(Src), 0);
  Result := 0;
  OutFrame := FBytes * FChannels;
  if (Count <= 0) or (OutFrame <= 0) then
    Exit;
  Wanted := Count div OutFrame;
  POut := Buffer;
  while Wanted > 0 do
  begin
    if FFramesRead >= FTotalFrames then
      Break;
    if FSilence > 0 then
    begin
      N := Integer(Min(Int64(Wanted), Min(FSilence, FTotalFrames - FFramesRead)));
      FillChar(POut^, N * OutFrame, 0);
      Inc(POut, N * OutFrame);
      Dec(FSilence, N);
      Dec(Wanted, N);
      Inc(FFramesRead, N);
      Inc(Result, N * OutFrame);
      Continue;
    end;
    if FHavePos < FHave then
    begin
      N := Min(Wanted, FHave - FHavePos);
      N := Integer(Min(Int64(N), FTotalFrames - FFramesRead));
      for C := 0 to FChannels - 1 do
        Src[C] := FDec.Samples[C] + FHavePos;
      if FBytes = 2 then
        for I := 0 to N - 1 do
          for C := 0 to FChannels - 1 do
          begin
            V := Src[C][I];
            POut[0] := Byte(V and $FF);
            POut[1] := Byte((V shr 8) and $FF);
            Inc(POut, 2);
          end
      else
        for I := 0 to N - 1 do
          for C := 0 to FChannels - 1 do
          begin
            V := Src[C][I];
            POut[0] := Byte(V and $FF);
            POut[1] := Byte((V shr 8) and $FF);
            POut[2] := Byte((V shr 16) and $FF);
            Inc(POut, 3);
          end;
      Inc(FHavePos, N);
      Dec(Wanted, N);
      Inc(FFramesRead, N);
      Inc(Result, N * OutFrame);
      Continue;
    end;
    if FEnded then
    begin
      { the stream ended in front of the length found: the rest is silence }
      FSilence := FTotalFrames - FFramesRead;
      Inc(FDamaged);
      Continue;
    end;
    FHave := 0;
    FHavePos := 0;
    if FPending > 0 then
    begin
      N := FPending;
      FPending := 0;
    end
    else if not NextFrame(N, Lost) then
    begin
      if Lost then
        Recover
      else
        FEnded := True;
      Continue;
    end;
    Start := FPos - N;
    { samples in front of the place reached are left out: those in front of
      the target of a seek, and those handed out already }
    Front := 0;
    if Start < FFramesRead then
      Front := Integer(Min(FFramesRead - Start, Int64(N)));
    { a frame behind the place reached: silence up to it }
    if Start > FFramesRead then
      FSilence := Start - FFramesRead;
    if Front < N then
    begin
      FHave := N;
      FHavePos := Front;
    end;
  end;
end;

procedure TWmaReader.SeekFrame(AFrame: Int64);
var
  O: TAsfObject;
  P, Q, Pos: Int64;
  Found: Boolean;
begin
  if AFrame > FTotalFrames then
    AFrame := FTotalFrames;
  if AFrame < 0 then
    AFrame := 0;
  FFramesRead := AFrame;
  FRecoveredAt := -1;
  { the last packet whose time is not behind the target: the frame the
    target lies in begins in it or in front of it }
  FAsf.SeekTime((AFrame + FBase) * 1000 div FInputRate);
  P := 0;
  if FAsf.ReadObject(O) then
    P := O.Packet;
  Found := False;
  Q := P;
  while (Q >= 0) and (Q > P - FSyncReach) and not Found do
  begin
    Found := SyncAtPacket(Q, Pos) and (Pos <= AFrame);
    Dec(Q);
  end;
  { nowhere to begin in front of the target: at the first place behind it,
    with silence up to there, as after a lost part - decoding from the start
    of the file could take many seconds inside one read }
  if not Found then
  begin
    FPos := AFrame;
    FNextPacket := P + 1;
    FRecoveredAt := P;
    FHave := 0;
    FHavePos := 0;
    FSilence := 0;
    FPending := 0;
    Recover;
  end;
end;

procedure TWmaReader.Seek(Percent: Double);
begin
  SeekFrame(Round(EnsureRange(Percent, 0.0, 1.0) * FTotalFrames));
end;

function TWmaReader.GetProgress: Double;
begin
  if FTotalFrames <= 0 then
    Result := 0.0
  else
    Result := Double(FFramesRead) / Double(FTotalFrames);
  if Result > 1.0 then
    Result := 1.0;
end;

end.
