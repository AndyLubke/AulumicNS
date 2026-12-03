unit ALReaderAAC;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaderAAC
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Used by ALReaders to read AAC files, decoded by ALDecAac: AAC in an MP4
  file (.m4a; the packets from ALMp4) and raw AAC (.aac: a row of frames,
  each with a header of its own). The samples come out as the engine takes
  them from every PCM reader: interleaved, little-endian, 24 bit signed.

  Only AAC Low Complexity is played. The other kinds are refused when the
  file is opened, each with its own message: the high efficiency kinds
  (HE-AAC, HE-AAC v2), also when a file only shows in its first frame that
  it is one; Main, SSR and LTP; frames of 960 samples; more than two
  channels.

  Gapless: an encoder adds silence at the start and fills the last frame.
  An .m4a file says how much in a tag of iTunes ('iTunSMPB') or in its edit
  list; that is cut off. A raw .aac file cannot say it and is played whole.

  After a seek the two frames before the target are decoded and dropped: a
  frame needs the second half of the one before. The decoder draws its noise
  from the number of the frame, so a seek gives the same samples as a
  straight read.

  Samples above full scale are limited to full scale.
  The file name is UTF-8.
==============================================================================}

interface

uses
  SysUtils, Classes, ALDecAac, ALMp4;

type
  // What an AAC stream in an MP4 file is and which part of it is played
  TAacMp4Info = record
    Config: TAacConfig;
    Skip: int64;          // samples before the first one of the music
    Total: int64;         // samples of the music
    BitrateKbps: integer;
  end;

  TAacReader = class
  private
    FFile: TStream;
    FIsMp4: boolean;
    FMp4: TMp4File;
    FOffsets: array of int64;      // raw .aac: where the data of each frame begins
    FSizes: array of integer;      //   and how long it is
    FFrameCount: integer;
    FConfig: TAacConfig;
    FSampleRate: cardinal;
    FChannels: word;
    FBitrateKbps: integer;
    FStartSkip: int64;
    FTotalFrames: int64;
    FFramesRead: int64;
    FDecoder: TAacDecoder;
    FBuf: array of byte;
    FPcm: array[0..AAC_FRAME_LEN * 2 - 1] of double;
    FHave, FHavePos: integer;
    FNextFrame: integer;
    FSkip: int64;
    procedure OpenMp4(const AFileName: string);
    procedure OpenAdts;
    function FrameData(AIndex: integer; out ASize: integer): PByte;
    function DecodeNext: boolean;
    procedure CheckFirstFrame;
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

// The message for a stream that is not played (ACfg.Refusal)
function AacRefusalText(const ACfg: TAacConfig): string;

// The AAC stream of an open MP4 file whose sound is 'mp4a'. ATags: the file
// was opened with its tags (for the gapless tag of iTunes).
function AacInfoOfMp4(AMp4: TMp4File): TAacMp4Info;

// True when the .m4a file holds AAC (and not Apple Lossless or something
// else); False also when it cannot be read
function M4aHoldsAac(const AFileName: string): boolean;

// Where the frames of a raw .aac file lie: behind an ID3v2 tag at its start
// and before an ID3v1 tag at its end
procedure AdtsAudioRange(AStream: TStream; out AStart, AEnd: int64);

// The first frame header of a raw .aac file, and the length of the file from
// the size of its first frames (for the library: without walking through it)
function AdtsQuickInfo(AStream: TStream; out ACfg: TAacConfig; out ADurationMs: int64;
  out ABitrateKbps: integer): boolean;

implementation

uses
  Math, uAppStrings,
  AuAudioTypes;  // AuOpenFile (paths of 260 characters and more)

const
  OUT_BYTES    = 3;
  SEEK_PREROLL = 2;
  MAX_PACKET   = 64 * 1024;    // no frame of two channels is larger than 12 kB
  ADTS_SCAN_BUFFER = 256 * 1024; // the piece of a raw file its frame headers are read from

function AacRefusalText(const ACfg: TAacConfig): string;
begin
  case ACfg.Refusal of
    AAC_HIGH_EFFICIENCY: Result := ERR_DECODE_AAC_HE;
    AAC_KIND:            Result := ERR_DECODE_AAC_KIND;
    AAC_FRAME_960:       Result := ERR_DECODE_AAC_960;
    AAC_CHANNELS:        Result := ERR_DECODE_AAC_CHANNELS;
  else
    Result := ERR_DECODE_AAC_INVALID;
  end;
end;

// The length of a descriptor in an 'esds' box: seven bits per byte
function ReadDescrLen(const A: TBytes; var P: integer): integer;
var
  I: integer;
begin
  Result := 0;
  for I := 1 to 4 do
  begin
    if P >= Length(A) then
      Exit(-1);
    Result := (Result shl 7) or (A[P] and $7F);
    Inc(P);
    if (A[P - 1] and $80) = 0 then
      Break;
  end;
end;

// The description of the stream inside the descriptors of an 'esds' box;
// AKind: what the box says the stream is (0x40 and 0x66 .. 0x68 are AAC)
function ConfigOfEsds(const A: TBytes; out AKind: integer; out ABitrate: integer): TAacConfig;
var
  P, L, Flags: integer;
begin
  Result := Default(TAacConfig);
  Result.Refusal := AAC_NOT_AAC;
  AKind    := 0;
  ABitrate := 0;
  P := 0;
  if (Length(A) < 2) or (A[P] <> 3) then
    Exit;
  Inc(P);
  if ReadDescrLen(A, P) < 0 then
    Exit;
  if P + 3 > Length(A) then
    Exit;
  Flags := A[P + 2];
  Inc(P, 3);
  if (Flags and $80) <> 0 then Inc(P, 2);
  if (Flags and $40) <> 0 then
  begin
    if P >= Length(A) then Exit;
    Inc(P, 1 + A[P]);
  end;
  if (Flags and $20) <> 0 then Inc(P, 2);

  if (P >= Length(A)) or (A[P] <> 4) then
    Exit;
  Inc(P);
  if ReadDescrLen(A, P) < 0 then
    Exit;
  if P + 13 > Length(A) then
    Exit;
  AKind    := A[P];
  ABitrate := (integer(A[P + 9]) shl 24) or (integer(A[P + 10]) shl 16) or (integer(A[P + 11]) shl 8) or A[P + 12];
  Inc(P, 13);

  if (P >= Length(A)) or (A[P] <> 5) then
    Exit;
  Inc(P);
  L := ReadDescrLen(A, P);
  if (L < 2) or (P + L > Length(A)) then
    Exit;
  Result := AacParseConfig(@A[P], L);
end;

function AacInfoOfMp4(AMp4: TMp4File): TAacMp4Info;
var
  Kind, Bitrate, I, K: integer;
  Cookie: TBytes;
  S: string;
  Delay, Padding, Scale, Start, Len, Sound: int64;
  Parts: TStringList;
begin
  Result := Default(TAacMp4Info);
  Result.Config.Refusal := AAC_NOT_AAC;
  Cookie := AMp4.Cookie;
  Result.Config := ConfigOfEsds(Cookie, Kind, Bitrate);
  if Result.Config.Refusal = AAC_NOT_AAC then
    Exit;
  // an 'mp4a' track can hold other sound than AAC (MP3, for one)
  if not (Kind in [$40, $66, $67, $68]) then
  begin
    Result.Config.Refusal := AAC_NOT_AAC;
    Exit;
  end;

  // the whole of it, in samples: the durations of the track in its time scale
  Sound := AMp4.TotalFrames;
  Scale := AMp4.TimeScale;
  if (Scale > 0) and (Scale <> Result.Config.SampleRate) and (Result.Config.SampleRate > 0) then
    Sound := Sound * Result.Config.SampleRate div Scale;
  if (Sound <= 0) or (Sound > int64(AMp4.PacketCount) * AAC_FRAME_LEN) then
    Sound := int64(AMp4.PacketCount) * AAC_FRAME_LEN;
  Result.Skip  := 0;
  Result.Total := Sound;

  // the part that is music: from the tag of iTunes (hexadecimal numbers:
  // a zero, the delay, the padding, the samples of the music) ...
  Delay := -1;
  for I := 0 to High(AMp4.Tags) do
    if AMp4.Tags[I].FreeForm and SameText(AMp4.Tags[I].Name, 'iTunSMPB') and
       (Length(AMp4.Tags[I].Data) > 0) then
    begin
      SetString(S, PAnsiChar(@AMp4.Tags[I].Data[0]), Length(AMp4.Tags[I].Data));
      Parts := TStringList.Create;
      try
        Parts.Delimiter := ' ';
        Parts.StrictDelimiter := True;
        Parts.DelimitedText := Trim(S);
        for K := Parts.Count - 1 downto 0 do
          if Parts[K] = '' then
            Parts.Delete(K);
        if Parts.Count >= 4 then
        begin
          Delay   := StrToInt64Def('$' + Parts[1], -1);
          Padding := StrToInt64Def('$' + Parts[2], -1);
          Len     := StrToInt64Def('$' + Parts[3], -1);
          if (Delay >= 0) and (Padding >= 0) and (Len > 0) and (Delay + Len <= Sound) then
          begin
            Result.Skip  := Delay;
            Result.Total := Len;
          end
          else
            Delay := -1;
        end;
      finally
        Parts.Free;
      end;
      Break;
    end;

  // ... or from the edit list of the track
  if (Delay < 0) and (AMp4.EditStart >= 0) then
  begin
    Start := AMp4.EditStart;
    Len   := AMp4.EditFrames;
    if (Scale > 0) and (Scale <> Result.Config.SampleRate) and (Result.Config.SampleRate > 0) then
    begin
      Start := Start * Result.Config.SampleRate div Scale;
      Len   := Len * Result.Config.SampleRate div Scale;
    end;
    if Start < Sound then
    begin
      Result.Skip := Start;
      if (Len > 0) and (Start + Len <= Sound) then
        Result.Total := Len
      else
        Result.Total := Sound - Start;
    end;
  end;

  if Bitrate > 0 then
    Result.BitrateKbps := (Bitrate + 500) div 1000;
end;

function M4aHoldsAac(const AFileName: string): boolean;
var
  M: TMp4File;
begin
  Result := False;
  try
    M := TMp4File.Create(AFileName);
    try
      Result := M.Codec = 'mp4a';
    finally
      M.Free;
    end;
  except
    on E: Exception do
      Result := False;
  end;
end;

procedure AdtsAudioRange(AStream: TStream; out AStart, AEnd: int64);
var
  B: array[0..9] of byte;
  Size, TagSize: int64;
begin
  Size   := AStream.Size;
  AStart := 0;
  AEnd   := Size;
  if Size >= 10 then
  begin
    AStream.Position := 0;
    if (AStream.Read(B, 10) = 10) and (B[0] = Ord('I')) and (B[1] = Ord('D')) and (B[2] = Ord('3')) and
       (B[3] <> $FF) and (B[4] <> $FF) and (((B[6] or B[7] or B[8] or B[9]) and $80) = 0) then
    begin
      TagSize := (int64(B[6]) shl 21) or (int64(B[7]) shl 14) or (int64(B[8]) shl 7) or B[9];
      Inc(TagSize, 10);
      if (B[5] and $10) <> 0 then
        Inc(TagSize, 10);
      if TagSize <= Size then
        AStart := TagSize;
    end;
  end;
  if AEnd - AStart >= 128 then
  begin
    AStream.Position := AEnd - 128;
    if (AStream.Read(B, 3) = 3) and (B[0] = Ord('T')) and (B[1] = Ord('A')) and (B[2] = Ord('G')) then
      Dec(AEnd, 128);
  end;
end;

// The first frame at or behind APos whose header is followed by another one
// that agrees with it (or by the end of the sound). -1: none.
function FindAdtsFrame(AStream: TStream; APos, AEnd: int64; out AHdr: TAdtsHeader): int64;
var
  Buf: array[0..8191] of byte;
  N, I: integer;
  Next: TAdtsHeader;
  Nb: array[0..8] of byte;
begin
  Result := -1;
  AHdr := Default(TAdtsHeader);
  while APos + 7 <= AEnd do
  begin
    AStream.Position := APos;
    N := AStream.Read(Buf, Min(int64(SizeOf(Buf)), AEnd - APos));
    if N < 7 then
      Exit;
    for I := 0 to N - 7 do
      if (Buf[I] = $FF) and ((Buf[I + 1] and $F6) = $F0) then
      begin
        AHdr := AacParseAdts(@Buf[I], N - I);
        if not AHdr.Valid then
          Continue;
        if APos + I + AHdr.FrameBytes = AEnd then
          Exit(APos + I);
        if APos + I + AHdr.FrameBytes + 7 > AEnd then
          Continue;
        AStream.Position := APos + I + AHdr.FrameBytes;
        if AStream.Read(Nb, 9) < 7 then
          Continue;
        Next := AacParseAdts(@Nb[0], 9);
        if Next.Valid and (Next.Config.SrIndex = AHdr.Config.SrIndex) and
           (Next.Config.ChannelConfig = AHdr.Config.ChannelConfig) and
           (Next.Config.ObjectType = AHdr.Config.ObjectType) then
          Exit(APos + I);
      end;
    Inc(APos, Max(1, N - 6));
  end;
  AHdr := Default(TAdtsHeader);
end;

function AdtsQuickInfo(AStream: TStream; out ACfg: TAacConfig; out ADurationMs: int64;
  out ABitrateKbps: integer): boolean;
var
  AudioStart, AudioEnd, First, Pos, Bytes: int64;
  Hdr, H: TAdtsHeader;
  B: array[0..8] of byte;
  Frames: integer;
begin
  Result := False;
  ACfg := Default(TAacConfig);
  ADurationMs  := 0;
  ABitrateKbps := 0;
  AdtsAudioRange(AStream, AudioStart, AudioEnd);
  First := FindAdtsFrame(AStream, AudioStart, AudioEnd, Hdr);
  if First < 0 then
    Exit;
  ACfg := Hdr.Config;
  // the average size of the first frames stands for all of them
  Pos    := First;
  Frames := 0;
  Bytes  := 0;
  while (Frames < 200) and (Pos + 7 <= AudioEnd) do
  begin
    AStream.Position := Pos;
    if AStream.Read(B, 9) < 7 then
      Break;
    H := AacParseAdts(@B[0], 9);
    if not H.Valid then
      Break;
    Inc(Frames);
    Inc(Bytes, H.FrameBytes);
    Inc(Pos, H.FrameBytes);
  end;
  if (Frames > 0) and (Bytes > 0) and (ACfg.SampleRate > 0) then
  begin
    ADurationMs := Round((AudioEnd - First) / (Bytes / Frames) * AAC_FRAME_LEN * 1000.0 / ACfg.SampleRate);
    ABitrateKbps := Round(Bytes / Frames * 8.0 * ACfg.SampleRate / AAC_FRAME_LEN / 1000.0);
  end;
  Result := True;
end;

{ TAacReader }

constructor TAacReader.Create(const FileName: string);
var
  Head: array[0..7] of byte;
  N: integer;
begin
  inherited Create;
  if not AuFileExists(FileName) then
    raise Exception.Create(ERR_FILE_NOT_FOUND + ' ' + FileName);

  FFile := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
  SetLength(FBuf, MAX_PACKET);
  N := FFile.Read(Head, 8);
  FIsMp4 := (N = 8) and (Head[4] = Ord('f')) and (Head[5] = Ord('t')) and (Head[6] = Ord('y')) and
            (Head[7] = Ord('p'));
  if FIsMp4 then
    OpenMp4(FileName)
  else
    OpenAdts;

  if FConfig.Refusal <> AAC_OK then
    raise Exception.Create(AacRefusalText(FConfig));
  FSampleRate := FConfig.SampleRate;
  FDecoder := TAacDecoder.Create(FConfig);
  CheckFirstFrame;
  // never more than the frames hold
  if FStartSkip > int64(FFrameCount) * AAC_FRAME_LEN then
    FStartSkip := 0;
  if FTotalFrames > int64(FFrameCount) * AAC_FRAME_LEN - FStartSkip then
    FTotalFrames := int64(FFrameCount) * AAC_FRAME_LEN - FStartSkip;
  FSkip := FStartSkip;
end;

destructor TAacReader.Destroy;
begin
  FDecoder.Free;
  FMp4.Free;
  FFile.Free;
  inherited;
end;

procedure TAacReader.OpenMp4(const AFileName: string);
var
  Info: TAacMp4Info;
begin
  try
    FMp4 := TMp4File.Create(AFileName, True, False);
  except
    on E: EMp4Error do
      raise Exception.Create(ERR_DECODE_M4A_INVALID + ' (' + E.Message + ')');
  end;
  if FMp4.Codec <> 'mp4a' then
    raise Exception.Create(ERR_DECODE_M4A_OTHER);
  if FMp4.PacketCount = 0 then
    raise Exception.Create(ERR_DECODE_M4A_INVALID);
  Info := AacInfoOfMp4(FMp4);
  FConfig      := Info.Config;
  FFrameCount  := FMp4.PacketCount;
  FStartSkip   := Info.Skip;
  FTotalFrames := Info.Total;
  FBitrateKbps := Info.BitrateKbps;
end;

// Every frame of a raw .aac file, by its header
procedure TAacReader.OpenAdts;
var
  AudioStart, AudioEnd, Pos, First: int64;
  Hdr, H: TAdtsHeader;
  B: array[0..8] of byte;
  Buf: array of byte;        // a piece of the file, from BufPos on
  BufPos: int64;
  BufLen: integer;

  // Up to 9 bytes at APos into B, through the buffer: a seek and a read per
  // frame would be two system calls each, 43 times per second of music
  function HeaderAt(APos: int64): integer;
  var
    Off: int64;
  begin
    Off := APos - BufPos;
    if (Off < 0) or (Off + 9 > BufLen) then
    begin
      FFile.Position := APos;
      BufPos := APos;
      BufLen := FFile.Read(Buf[0], Length(Buf));
      if BufLen < 0 then BufLen := 0;
      Off := 0;
    end;
    Result := BufLen - integer(Off);
    if Result > 9 then Result := 9;
    if Result > 0 then Move(Buf[Off], B[0], Result);
  end;

begin
  Buf := nil;
  SetLength(Buf, ADTS_SCAN_BUFFER);
  BufPos := 0;
  BufLen := 0;
  AdtsAudioRange(FFile, AudioStart, AudioEnd);
  First := FindAdtsFrame(FFile, AudioStart, AudioEnd, Hdr);
  if First < 0 then
  begin
    FConfig := Default(TAacConfig);
    FConfig.Refusal := AAC_NOT_AAC;
    Exit;
  end;
  FConfig := Hdr.Config;
  if FConfig.Refusal <> AAC_OK then
    Exit;

  Pos := First;
  FFrameCount := 0;
  while Pos + 7 <= AudioEnd do
  begin
    if HeaderAt(Pos) < 7 then
      Break;
    H := AacParseAdts(@B[0], 9);
    if (not H.Valid) or (H.Config.SrIndex <> Hdr.Config.SrIndex) or
       (H.Config.ObjectType <> Hdr.Config.ObjectType) then
    begin
      // bytes that are no frame: the next one that is
      Pos := FindAdtsFrame(FFile, Pos + 1, AudioEnd, H);
      if Pos < 0 then
        Break;
      Continue;
    end;
    if Pos + H.FrameBytes > AudioEnd then
      Break;
    if FFrameCount >= Length(FOffsets) then
    begin
      SetLength(FOffsets, Max(4096, Length(FOffsets) * 2));
      SetLength(FSizes, Length(FOffsets));
    end;
    FOffsets[FFrameCount] := Pos + H.HeaderBytes;
    FSizes[FFrameCount]   := H.FrameBytes - H.HeaderBytes;
    Inc(FFrameCount);
    Inc(Pos, H.FrameBytes);
  end;
  if FFrameCount = 0 then
  begin
    FConfig.Refusal := AAC_NOT_AAC;
    Exit;
  end;
  FStartSkip   := 0;
  FTotalFrames := int64(FFrameCount) * AAC_FRAME_LEN;
  if FConfig.SampleRate > 0 then
    FBitrateKbps := Round((AudioEnd - First) * 8.0 * FConfig.SampleRate / (FTotalFrames * 1000.0));
end;

// The bytes of a frame, read into the buffer (nil: it cannot be read)
function TAacReader.FrameData(AIndex: integer; out ASize: integer): PByte;
var
  Offset: int64;
begin
  Result := nil;
  ASize  := 0;
  if (AIndex < 0) or (AIndex >= FFrameCount) then
    Exit;
  if FIsMp4 then
  begin
    ASize  := FMp4.PacketSize(AIndex);
    Offset := FMp4.PacketOffset(AIndex);
  end
  else
  begin
    ASize  := FSizes[AIndex];
    Offset := FOffsets[AIndex];
  end;
  if (ASize <= 0) or (ASize > MAX_PACKET) or (Offset < 0) then
  begin
    ASize := 0;
    Exit;
  end;
  FFile.Position := Offset;
  if FFile.Read(FBuf[0], ASize) < ASize then
  begin
    ASize := 0;
    Exit;
  end;
  Result := @FBuf[0];
end;

// The first frame says what the stream really is: how many channels it has,
// and whether it is one of the high efficiency kinds without saying so in
// its description
procedure TAacReader.CheckFirstFrame;
var
  P: PByte;
  Size, I: integer;
  Ok: boolean;
begin
  Ok := False;
  for I := 0 to Min(FFrameCount, 8) - 1 do
  begin
    P := FrameData(I, Size);
    if (P <> nil) and FDecoder.DecodeFrame(P, Size, I) then
    begin
      Ok := True;
      Break;
    end;
  end;
  if not Ok then
  begin
    // more channels than two make every frame fail
    if FConfig.ChannelConfig = 0 then
      raise Exception.Create(ERR_DECODE_AAC_CHANNELS);
    raise Exception.Create(ERR_DECODE_AAC_INVALID);
  end;
  if FDecoder.HasSbrData then
    raise Exception.Create(ERR_DECODE_AAC_HE);
  FChannels := FDecoder.Channels;
  FDecoder.Reset;
end;

function TAacReader.BitsPerSample: word;
begin
  Result := OUT_BYTES * 8;
end;

function TAacReader.DataSize: int64;
begin
  Result := FTotalFrames * OUT_BYTES * FChannels;
end;

// The next frame into FPcm. False at the end of the file. A frame that
// cannot be decoded gives silence of its length, so the time stays right.
function TAacReader.DecodeNext: boolean;
var
  P: PByte;
  Size, I, Nch: integer;
  L, R: PDouble;
begin
  Result   := False;
  FHave    := 0;
  FHavePos := 0;
  if FNextFrame >= FFrameCount then
    Exit;

  P := FrameData(FNextFrame, Size);
  if (P <> nil) and FDecoder.DecodeFrame(P, Size, FNextFrame) then
  begin
    Nch := FDecoder.Channels;
    L   := FDecoder.Samples(0);
    if Nch >= 2 then R := FDecoder.Samples(1) else R := L;
    if FChannels = 1 then
    begin
      if Nch = 1 then
        Move(L^, FPcm[0], AAC_FRAME_LEN * SizeOf(double))
      else
        for I := 0 to AAC_FRAME_LEN - 1 do
          FPcm[I] := (L[I] + R[I]) * 0.5;
    end
    else
      for I := 0 to AAC_FRAME_LEN - 1 do
      begin
        FPcm[2 * I]     := L[I];
        FPcm[2 * I + 1] := R[I];
      end;
  end
  else
    FillChar(FPcm, SizeOf(FPcm), 0);

  Inc(FNextFrame);
  FHave  := AAC_FRAME_LEN;
  Result := True;
end;

function TAacReader.ReadData(Buffer: Pointer; Count: integer): integer;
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

procedure TAacReader.Seek(Percent: double);
var
  Target, InStream: int64;
  Frame, Start: integer;
begin
  Target := Round(EnsureRange(Percent, 0.0, 1.0) * FTotalFrames);
  if Target > FTotalFrames then
    Target := FTotalFrames;
  if Target < 0 then
    Target := 0;

  InStream := Target + FStartSkip;
  Frame := InStream div AAC_FRAME_LEN;
  Start := Max(0, Frame - SEEK_PREROLL);

  FDecoder.Reset;
  FNextFrame  := Start;
  FSkip       := InStream - int64(Start) * AAC_FRAME_LEN;
  FHave       := 0;
  FHavePos    := 0;
  FFramesRead := Target;
end;

function TAacReader.GetProgress: double;
begin
  if FTotalFrames <= 0 then
    Result := 0.0
  else
    Result := double(FFramesRead) / double(FTotalFrames);
  if Result > 1.0 then
    Result := 1.0;
end;

end.
