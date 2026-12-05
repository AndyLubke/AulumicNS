unit ALReaderMP3;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaderMP3
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Used by ALReaders to read MP3 files (MPEG audio Layer III), decoded by
  ALDecMp3. The samples come out as the engine takes them from every PCM
  reader: interleaved, little-endian, 24 bit signed.

  An MP3 file is a row of frames with tags before and behind it. When the
  file is opened every frame is looked up once, so the length is exact and a
  seek lands on the sample asked for, also with a variable bit rate.

  Gapless: an encoder adds silence at the start and fills the last frame; a
  header frame at the start of the file ('Xing' / 'Info' with the encoder's
  own part) says how much. That is cut off, and the decoder's own delay with
  it. A file without such a frame loses only the decoder's delay.

  After a seek the frames before the target are decoded and dropped: a frame
  needs bits of the frames before it, and the filters need their past.

  Samples above full scale (an MP3 can hold them) are limited to full scale.
  The file name is UTF-8.
==============================================================================}

interface

uses
  SysUtils, Classes, ALDecMp3;

type
  // What a look at the start of an MP3 file tells (for the library: without
  // walking through the file)
  TMp3QuickInfo = record
    Valid: boolean;
    SampleRate: integer;
    Channels: integer;
    BitrateKbps: integer;   // the average when the file names its length
    DurationMs: int64;      // exact with a header frame, else from the bit rate
  end;

  TMp3Reader = class
  private
    FFile: TStream;
    FBuf: array of byte;
    FBufPos: int64;
    FBufLen: integer;
    FAudioStart, FAudioEnd: int64;
    FOffsets: array of int64;      // where each sound frame begins
    FFrameCount: integer;
    FFreeFormat: integer;          // the frame length of a free format file
    FFirstHdr: array[0..3] of byte;
    FSampleRate: cardinal;
    FChannels: word;
    FSpf: integer;                 // samples per frame and channel
    FBitrateKbps: integer;
    FStartSkip: integer;           // samples before the first one of the music
    FTotalFrames: int64;           // samples per channel of the music
    FFramesRead: int64;
    FDecoder: TMp3Decoder;
    FWork: array[0..MP3_MAX_FRAME_SAMPLES * 2 - 1] of double;
    FPcm: array[0..MP3_MAX_FRAME_SAMPLES * 2 - 1] of double;
    FHave: integer;                // decoded samples per channel waiting in FPcm
    FHavePos: integer;             // the first of them not handed out yet
    FNextFrame: integer;           // the frame to decode next
    FSkip: int64;                  // samples to drop before the next one counts
    // The music ends behind the samples the decoder hands out for the frames
    // of the file (it hands out each sample MP3_DECODER_DELAY late): one
    // frame without sound follows the last one and brings the rest out
    FFlush: boolean;
    function Window(APos: int64; AWant: integer; out AAvail: integer): PByte;
    procedure ScanFrames;
    function DecodeNext: boolean;
    function SeekStart(AFrame: integer): integer;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;

    function ReadData(Buffer: Pointer; Count: integer): integer;
    function GetProgress: double;
    procedure Seek(Percent: double);
    function DataSize: int64;

    property SampleRate: cardinal read FSampleRate;
    property Channels: word read FChannels;
    function BitsPerSample: word;
    property BitrateKbps: integer read FBitrateKbps;
    property TotalFrames: int64 read FTotalFrames;
  end;

// Where the frames of an MP3 file lie: behind the ID3v2 tags at its start and
// before the ID3v1, APE and Lyrics3 tags at its end
procedure Mp3AudioRange(AStream: TStream; out AStart, AEnd: int64);

// Sample rate, channels, bit rate and length from the start of the file
function Mp3ReadQuickInfo(AStream: TStream): TMp3QuickInfo;

implementation

uses
  Math, uAppStrings,
  AuAudioTypes;  // AuOpenFile (paths of 260 characters and more)

const
  BUF_SIZE     = 256 * 1024;
  SCAN_WANT    = 64 * 1024;   // enough for a frame and the ten behind it
  SCAN_KEEP    = 32 * 1024;   // kept of a window in which no frame was found
  SEEK_PREROLL = 10;          // frames decoded and dropped before a seek target, at least
  OUT_BYTES    = 3;

procedure Mp3AudioRange(AStream: TStream; out AStart, AEnd: int64);
var
  B: array[0..31] of byte;
  Size, TagSize: int64;
  I, Guard: integer;
  Digits: boolean;
begin
  Size   := AStream.Size;
  AStart := 0;
  AEnd   := Size;

  // ID3v2 at the start (more than one is allowed)
  Guard := 0;
  while (AStart + 10 <= Size) and (Guard < 8) do
  begin
    AStream.Position := AStart;
    if AStream.Read(B, 10) < 10 then
      Break;
    if not ((B[0] = Ord('I')) and (B[1] = Ord('D')) and (B[2] = Ord('3')) and
            (B[3] <> $FF) and (B[4] <> $FF) and
            ((B[6] or B[7] or B[8] or B[9]) and $80 = 0)) then
      Break;
    TagSize := (int64(B[6]) shl 21) or (int64(B[7]) shl 14) or (int64(B[8]) shl 7) or B[9];
    Inc(TagSize, 10);
    if (B[5] and $10) <> 0 then
      Inc(TagSize, 10);
    if AStart + TagSize > Size then
      Break;
    Inc(AStart, TagSize);
    Inc(Guard);
  end;

  // ID3v1 at the very end
  if AEnd - AStart >= 128 then
  begin
    AStream.Position := AEnd - 128;
    if (AStream.Read(B, 3) = 3) and (B[0] = Ord('T')) and (B[1] = Ord('A')) and (B[2] = Ord('G')) then
      Dec(AEnd, 128);
  end;

  // an APE tag before it: its footer names the size
  if AEnd - AStart >= 32 then
  begin
    AStream.Position := AEnd - 32;
    if (AStream.Read(B, 32) = 32) and CompareMem(@B[0], PAnsiChar('APETAGEX'), 8) then
    begin
      TagSize := int64(B[12]) or (int64(B[13]) shl 8) or (int64(B[14]) shl 16) or (int64(B[15]) shl 24);
      if (B[23] and $80) <> 0 then
        Inc(TagSize, 32);
      if (TagSize >= 32) and (TagSize <= AEnd - AStart) then
        Dec(AEnd, TagSize);
    end;
  end;

  // a Lyrics3 tag: six digits with its size, then 'LYRICS200'
  if AEnd - AStart >= 15 then
  begin
    AStream.Position := AEnd - 15;
    if (AStream.Read(B, 15) = 15) and CompareMem(@B[6], PAnsiChar('LYRICS200'), 9) then
    begin
      TagSize := 0;
      Digits  := True;
      for I := 0 to 5 do
        if B[I] in [Ord('0')..Ord('9')] then
          TagSize := TagSize * 10 + (B[I] - Ord('0'))
        else
          Digits := False;
      if Digits and (TagSize + 15 <= AEnd - AStart) then
        Dec(AEnd, TagSize + 15);
    end;
  end;
end;

function Mp3ReadQuickInfo(AStream: TStream): TMp3QuickInfo;
var
  Buf: array of byte;
  AudioStart, AudioEnd, AudioBytes, Samples: int64;
  N, I, Fs, FreeFormat, Spf, Kbps: integer;
  P: PByte;
  Tag: TMp3VbrTag;
begin
  Result := Default(TMp3QuickInfo);
  Mp3AudioRange(AStream, AudioStart, AudioEnd);
  if AudioEnd - AudioStart < MP3_HDR_SIZE then
    Exit;
  Buf := nil;
  SetLength(Buf, Min(int64(SCAN_WANT), AudioEnd - AudioStart));
  AStream.Position := AudioStart;
  N := AStream.Read(Buf[0], Length(Buf));
  if N < MP3_HDR_SIZE then
    Exit;

  FreeFormat := 0;
  I := Mp3FindFrame(@Buf[0], N, FreeFormat, Fs);
  if (Fs = 0) or (I + Fs > N) then
    Exit;
  P := @Buf[I];
  if Mp3HdrLayer(P) <> 3 then
    Exit;

  Result.Valid      := True;
  Result.SampleRate := Mp3HdrSampleRate(P);
  Result.Channels   := Mp3HdrChannels(P);
  Spf        := Mp3HdrFrameSamples(P);
  Kbps       := Mp3HdrBitrateKbps(P);
  AudioBytes := AudioEnd - (AudioStart + I);

  Tag := Mp3ReadVbrTag(P, Fs);
  if Tag.Found then
    Dec(AudioBytes, Fs);
  if Tag.Found and (Tag.Frames > 0) then
  begin
    Samples := int64(Tag.Frames) * Spf;
    if Tag.HasDelay then
      Dec(Samples, Tag.Delay + Tag.Padding)
    else
      Dec(Samples, MP3_DECODER_DELAY);
    if Samples < 0 then
      Samples := 0;
    Result.DurationMs := Samples * 1000 div Result.SampleRate;
    if Result.DurationMs > 0 then
      Result.BitrateKbps := Round(AudioBytes * 8.0 / Result.DurationMs);
  end
  else
  begin
    // a constant bit rate is assumed: every frame as long as the first
    if Kbps > 0 then
      Result.DurationMs := AudioBytes * 8 div Kbps
    else if Fs > 0 then
      Result.DurationMs := (AudioBytes div Fs) * Spf * 1000 div Result.SampleRate;
    if Kbps > 0 then
      Result.BitrateKbps := Kbps
    else if Result.DurationMs > 0 then
      Result.BitrateKbps := Round(AudioBytes * 8.0 / Result.DurationMs);
  end;
end;

{ TMp3Reader }

constructor TMp3Reader.Create(const FileName: string);
begin
  inherited Create;
  if not AuFileExists(FileName) then
    raise Exception.Create(ERR_FILE_NOT_FOUND + ' ' + FileName);

  FFile := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
  SetLength(FBuf, BUF_SIZE);
  FBufPos := -1;
  Mp3AudioRange(FFile, FAudioStart, FAudioEnd);
  ScanFrames;

  FDecoder := TMp3Decoder.Create;
  FSkip    := FStartSkip;
end;

destructor TMp3Reader.Destroy;
begin
  FDecoder.Free;
  FFile.Free;
  inherited;
end;

function TMp3Reader.BitsPerSample: word;
begin
  Result := OUT_BYTES * 8;
end;

function TMp3Reader.DataSize: int64;
begin
  Result := FTotalFrames * OUT_BYTES * FChannels;
end;

// The bytes of the file from APos on, AWant of them when the sound goes that
// far: a pointer into the buffer and how many there are (nil and 0 at the end)
function TMp3Reader.Window(APos: int64; AWant: integer; out AAvail: integer): PByte;
var
  N: int64;
begin
  if (FBufPos < 0) or (APos < FBufPos) or (APos >= FBufPos + FBufLen) or
     ((APos + AWant > FBufPos + FBufLen) and (FBufPos + FBufLen < FAudioEnd)) then
  begin
    FBufPos := APos;
    FBufLen := 0;
    N := FAudioEnd - APos;
    if N > BUF_SIZE then
      N := BUF_SIZE;
    if N > 0 then
    begin
      FFile.Position := APos;
      FBufLen := FFile.Read(FBuf[0], N);
      if FBufLen < 0 then
        FBufLen := 0;
    end;
  end;
  AAvail := FBufPos + FBufLen - APos;
  if AAvail <= 0 then
  begin
    AAvail := 0;
    Result := nil;
  end
  else
    Result := @FBuf[APos - FBufPos];
end;

// Every sound frame of the file into FOffsets, and what the file is
procedure TMp3Reader.ScanFrames;
var
  Pos: int64;
  P: PByte;
  Avail, Fs, I, EndPad: integer;
  HaveFirst, Contiguous: boolean;
  Tag: TMp3VbrTag;
  Samples: int64;
begin
  FFrameCount := 0;
  HaveFirst   := False;
  Contiguous  := False;
  Tag         := Default(TMp3VbrTag);
  Pos         := FAudioStart;

  while Pos + MP3_HDR_SIZE <= FAudioEnd do
  begin
    P := Window(Pos, SCAN_WANT, Avail);
    if Avail < MP3_HDR_SIZE then
      Break;

    // a frame right behind the one before, of the same kind: it is one
    Fs := 0;
    if Contiguous and Mp3HdrCompare(@FFirstHdr[0], P) then
    begin
      Fs := Mp3HdrFrameBytes(P, FFreeFormat) + Mp3HdrPadding(P);
      if (Fs <= MP3_HDR_SIZE) or (Fs > MP3_MAX_FRAME_BYTES) or (Pos + Fs > FAudioEnd) then
        Fs := 0;
    end;

    // else: the next header that the headers behind it confirm
    if Fs = 0 then
    begin
      I := Mp3FindFrame(P, Avail, FFreeFormat, Fs);
      if Fs = 0 then
      begin
        if Pos + Avail >= FAudioEnd then
          Break;
        Inc(Pos, Max(1, Avail - SCAN_KEEP));
        Contiguous := False;
        Continue;
      end;
      Inc(Pos, I);
      Inc(P, I);
      if Pos + Fs > FAudioEnd then
        Break;
      if HaveFirst and not Mp3HdrCompare(@FFirstHdr[0], P) then
      begin
        // another kind of stream in the middle of the file: passed over
        Inc(Pos, Fs);
        Contiguous := False;
        Continue;
      end;
      if Fs > MP3_MAX_FRAME_BYTES then
      begin
        Inc(Pos, Fs);
        Contiguous := False;
        Continue;
      end;
    end;

    if not HaveFirst then
    begin
      if Mp3HdrLayer(P) <> 3 then
        raise Exception.Create(ERR_DECODE_MP3_LAYER);
      Move(P^, FFirstHdr[0], MP3_HDR_SIZE);
      HaveFirst   := True;
      FSampleRate := Mp3HdrSampleRate(P);
      FChannels   := Mp3HdrChannels(P);
      FSpf        := Mp3HdrFrameSamples(P);
      // the header frame of an encoder holds no sound
      Tag := Mp3ReadVbrTag(P, Fs);
      if Tag.Found then
      begin
        Inc(Pos, Fs);
        Contiguous := True;
        Continue;
      end;
    end;

    if FFrameCount >= Length(FOffsets) then
      SetLength(FOffsets, Max(4096, Length(FOffsets) * 2));
    FOffsets[FFrameCount] := Pos;
    Inc(FFrameCount);
    Inc(Pos, Fs);
    Contiguous := True;
  end;

  if (not HaveFirst) or (FFrameCount = 0) then
    raise Exception.Create(ERR_DECODE_MP3_INVALID);

  Samples := int64(FFrameCount) * FSpf;
  if Tag.HasDelay then
  begin
    // the frames hold the encoder's delay, the music and its padding; what
    // of the padding the decoder's own delay does not cover is cut at the
    // end, and what of the music it pushes behind the last frame is fetched
    FStartSkip := Tag.Delay + MP3_DECODER_DELAY;
    EndPad     := Tag.Padding - MP3_DECODER_DELAY;
    FFlush     := EndPad < 0;
  end
  else
  begin
    FStartSkip := MP3_DECODER_DELAY;
    EndPad     := 0;
  end;
  FTotalFrames := Samples - FStartSkip - EndPad;
  if FTotalFrames < 0 then
    FTotalFrames := 0;

  if FTotalFrames > 0 then
    FBitrateKbps := Round((FAudioEnd - FOffsets[0]) * 8.0 * FSampleRate / (FTotalFrames * 1000.0))
  else
    FBitrateKbps := Mp3HdrBitrateKbps(@FFirstHdr[0]);
end;

// The next frame into FPcm. False at the end of the file. A frame that
// cannot be decoded gives silence of its length, so the time stays right.
function TMp3Reader.DecodeNext: boolean;
var
  P: PByte;
  Avail, Fs, N, Nch, I: integer;
  Empty: array[0..MP3_MAX_FRAME_BYTES + 7] of byte;
begin
  Result   := False;
  FHave    := 0;
  FHavePos := 0;
  if FNextFrame > FFrameCount then
    Exit;
  if FNextFrame = FFrameCount then
  begin
    if not FFlush then
      Exit;
    // a frame of the file's kind with nothing in it: no checksum, side
    // information and sound all zero
    FillChar(Empty, SizeOf(Empty), 0);
    Move(FFirstHdr[0], Empty[0], MP3_HDR_SIZE);
    Empty[1] := Empty[1] or 1;
    P     := @Empty[0];
    Avail := Mp3HdrFrameBytes(P, FFreeFormat) + Mp3HdrPadding(P);
    if Avail > MP3_MAX_FRAME_BYTES then
      Avail := 0;
  end
  else
    P := Window(FOffsets[FNextFrame], MP3_MAX_FRAME_BYTES + 8, Avail);
  Inc(FNextFrame);

  N   := 0;
  Nch := FChannels;
  if (P <> nil) and (Avail >= MP3_HDR_SIZE) and Mp3HdrValid(P) and
     (Mp3HdrLayer(P) = 3) and (Mp3HdrFrameSamples(P) = FSpf) then
  begin
    Fs := Mp3HdrFrameBytes(P, FFreeFormat) + Mp3HdrPadding(P);
    if (Fs > MP3_HDR_SIZE) and (Fs <= Avail) then
    begin
      Nch := Mp3HdrChannels(P);
      N   := FDecoder.DecodeFrame(P, Fs, @FWork[0]);
    end;
  end;

  if N = 0 then
    FillChar(FPcm, SizeOf(FPcm), 0)
  else if Nch = FChannels then
    Move(FWork[0], FPcm[0], FSpf * FChannels * SizeOf(double))
  else if Nch = 1 then
    // a mono frame in a stereo file: on both channels
    for I := 0 to FSpf - 1 do
    begin
      FPcm[2 * I]     := FWork[I];
      FPcm[2 * I + 1] := FWork[I];
    end
  else
    // a stereo frame in a mono file
    for I := 0 to FSpf - 1 do
      FPcm[I] := (FWork[2 * I] + FWork[2 * I + 1]) * 0.5;

  FHave  := FSpf;
  Result := True;
end;

function TMp3Reader.ReadData(Buffer: Pointer; Count: integer): integer;
const
  FULL_POS = 8388607;
  FULL_NEG = -8388608;
var
  OutFrame, FramesWanted, N, I, C, V: integer;
  X: double;
  POut: pbyte;
begin
  Result   := 0;
  OutFrame := OUT_BYTES * FChannels;
  if (Count <= 0) or (OutFrame <= 0) then
    Exit;
  FramesWanted := Count div OutFrame;
  if FFramesRead + FramesWanted > FTotalFrames then
    FramesWanted := FTotalFrames - FFramesRead;
  POut := pbyte(Buffer);

  while FramesWanted > 0 do
  begin
    if FHavePos >= FHave then
      if not DecodeNext then
        Break;

    // the samples before the music, or before the target of a seek
    if FSkip > 0 then
    begin
      N := Min(FSkip, int64(FHave - FHavePos));
      Inc(FHavePos, N);
      Dec(FSkip, N);
      Continue;
    end;

    N := Min(FramesWanted, FHave - FHavePos);
    for I := FHavePos to FHavePos + N - 1 do
      for C := 0 to FChannels - 1 do
      begin
        // from the scale of 16 bit samples to 24 bit
        X := FPcm[I * FChannels + C] * 256.0;
        if X >= FULL_POS then
          V := FULL_POS
        else if X <= FULL_NEG then
          V := FULL_NEG
        else
          V := Round(X);
        POut[0] := byte(V);
        POut[1] := byte(V shr 8);
        POut[2] := byte(V shr 16);
        Inc(POut, OUT_BYTES);
      end;
    Inc(FHavePos, N);
    Inc(FFramesRead, N);
    Dec(FramesWanted, N);
    Inc(Result, N * OutFrame);
  end;
end;

// The frame to begin with so that frame AFrame comes out as in a straight
// read. A frame takes part of its sound from the bytes of the frames before
// it - up to 511 bytes back, 255 in a file with half the samples per frame -,
// and its samples lean on the two frames before it. So the two frames before
// AFrame must find all they can ask for: the walk goes back from the third
// frame before it until the frames passed hold that many bytes of sound. A
// frame is counted with the least it can hold (the longest side information
// and a checksum taken off), and at very low bit rates that is far more than
// SEEK_PREROLL frames.
function TMp3Reader.SeekStart(AFrame: integer): integer;
var
  Need, Have, Overhead: integer;
  Size: int64;
begin
  if FSpf = 1152 then
  begin
    Need     := 511;
    Overhead := MP3_HDR_SIZE + 2 + 32;
  end
  else
  begin
    Need     := 255;
    Overhead := MP3_HDR_SIZE + 2 + 17;
  end;
  if AFrame > FFrameCount then
    AFrame := FFrameCount;
  Result := AFrame - 2;
  Have   := 0;
  while (Result > 0) and (Have < Need) do
  begin
    Dec(Result);
    if Result + 1 < FFrameCount then
      Size := FOffsets[Result + 1] - FOffsets[Result]
    else
      Size := FAudioEnd - FOffsets[Result];
    if Size > MP3_MAX_FRAME_BYTES then
      Size := MP3_MAX_FRAME_BYTES;
    Inc(Have, Max(1, integer(Size) - Overhead));
  end;
  if Result > AFrame - SEEK_PREROLL then
    Result := AFrame - SEEK_PREROLL;
  if Result < 0 then
    Result := 0;
end;

procedure TMp3Reader.Seek(Percent: double);
var
  Target, InDecoder: int64;
  Frame, Start: integer;
begin
  Target := Round(EnsureRange(Percent, 0.0, 1.0) * FTotalFrames);
  if Target > FTotalFrames then
    Target := FTotalFrames;
  if Target < 0 then
    Target := 0;

  // the sample in the decoder's count, the frame that holds it, and the
  // frames before that to decode and drop
  InDecoder := Target + FStartSkip;
  Frame := InDecoder div FSpf;
  Start := SeekStart(Frame);

  FDecoder.Reset;
  FNextFrame  := Start;
  FSkip       := InDecoder - int64(Start) * FSpf;
  FHave       := 0;
  FHavePos    := 0;
  FFramesRead := Target;
end;

function TMp3Reader.GetProgress: double;
begin
  if FTotalFrames <= 0 then
    Result := 0.0
  else
    Result := double(FFramesRead) / double(FTotalFrames);
  if Result > 1.0 then
    Result := 1.0;
end;

end.
