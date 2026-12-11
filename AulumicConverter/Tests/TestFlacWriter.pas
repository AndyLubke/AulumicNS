unit TestFlacWriter;

{ ==============================================================================
  Aulumic Converter tests - TestFlacWriter
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The FLAC writer: what it writes is decoded again by the FLAC decoder of the
  engine and must be the samples that went in, at every level and for every
  kind of signal; the header must say how long the sound is and hold its MD5;
  the seek table must point at frames.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, md5, ACWriters, ACFlacWriter, ACConvert;

type
  TSignal = (sgMusic, sgNoise, sgSilence, sgConstant, sgLowBitsZero, sgExtremes, sgSameBoth, sgSine);
  TBytes8 = array of Byte;

  TTestFlacWriter = class(TTestCase)
  private
    FDir: string;
    function Make(ASignal: TSignal; AFrames, AChannels, ABits: Integer): TBytes8;
    function Encode(const ASound: TBytes8; ARate, AChannels, ABits, ALevel: Integer; const AName: string;
      AChunk: Integer = 0): string;
    function Decode(const AFile: string; out ARate, AChannels, ABits: Integer): TBytes8;
    procedure RoundTrip(ASignal: TSignal; AFrames, ARate, AChannels, ABits, ALevel: Integer; const AWhat: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EveryLevelGivesTheSamplesBack;
    procedure EveryKindOfSignalComesBack;
    procedure OneToEightChannelsComeBack;
    procedure EveryLengthAroundABlockComesBack;
    procedure UnusualRatesComeBack;
    procedure TheSameFileWhateverTheSizeOfTheWrites;
    procedure TheHeaderHoldsTheLengthAndTheMd5;
    procedure TheSeekTablePointsAtFrames;
    procedure MusicBecomesSmallerAndMoreSoAtHigherLevels;
    procedure WhatAFlacFileCannotHoldIsRefused;
    procedure AFileIsConvertedToFlac;
    procedure ThirtyTwoBitsBecomeTwentyFourInAFlacFile;
  end;

implementation

uses
  ALReaders, ALSourceFactory;

{$push}{$R-}{$Q-}
function NextSeed(var ASeed: Cardinal): Cardinal;
begin
  ASeed := ASeed * 1664525 + 1013904223;
  Result := ASeed;
end;
{$pop}

procedure DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  D: string;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  if not DirectoryExists(D) then Exit;
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then DeleteTree(D + SR.Name)
      else DeleteFile(D + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

procedure TTestFlacWriter.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-flac-' + IntToStr(GetProcessID) +
    PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
end;

procedure TTestFlacWriter.TearDown;
begin
  DeleteTree(FDir);
end;

function TTestFlacWriter.Make(ASignal: TSignal; AFrames, AChannels, ABits: Integer): TBytes8;
var
  I, C, P, V, Full, Step: Integer;
  Seed: Cardinal;
  Phase: Double;
begin
  Result := nil;
  Step := ABits div 8;
  SetLength(Result, AFrames * AChannels * Step);
  Full := (1 shl (ABits - 1)) - 1;
  Seed := 12345 + Ord(ASignal);
  P := 0;
  for I := 0 to AFrames - 1 do
    for C := 0 to AChannels - 1 do
    begin
      Phase := I * (0.031 + 0.007 * C);
      case ASignal of
        sgMusic: V := Round(Full * (0.45 * Sin(Phase) + 0.2 * Sin(Phase * 3.7 + C) + 0.05 * Sin(Phase * 11.3))) +
                      Integer(NextSeed(Seed) shr 26) - 32;
        sgNoise: V := Integer(NextSeed(Seed) shr (32 - ABits)) - Full - 1;
        sgSilence: V := 0;
        sgConstant: V := -1234 * (C + 1);
        sgLowBitsZero: V := (Round(Full * 0.5 * Sin(Phase)) div 256) * 256;
        sgExtremes: if ((I div 7) + C) mod 2 = 0 then V := Full else V := -Full - 1;
        sgSameBoth: V := Round(Full * 0.6 * Sin(I * 0.02));
      else
        V := Round(Full * 0.7 * Sin(I * 0.05));
      end;
      if V > Full then V := Full;
      if V < -Full - 1 then V := -Full - 1;
      Result[P] := V and $FF;
      Result[P + 1] := (V shr 8) and $FF;
      if Step = 3 then Result[P + 2] := (V shr 16) and $FF;
      Inc(P, Step);
    end;
end;

function TTestFlacWriter.Encode(const ASound: TBytes8; ARate, AChannels, ABits, ALevel: Integer;
  const AName: string; AChunk: Integer): string;
var
  F: TFileStream;
  W: TFlacWriter;
  FrameBytes, Pos, Take: Integer;
begin
  Result := FDir + AName;
  FrameBytes := AChannels * (ABits div 8);
  F := TFileStream.Create(Result, fmCreate);
  try
    W := TFlacWriter.Create(F, ARate, AChannels, ABits, ALevel, Length(ASound) div FrameBytes);
    try
      if AChunk <= 0 then AChunk := 10000;
      Pos := 0;
      while Pos < Length(ASound) do
      begin
        Take := AChunk * FrameBytes;
        if Take > Length(ASound) - Pos then Take := Length(ASound) - Pos;
        W.Write(@ASound[Pos], Take);
        Inc(Pos, Take);
      end;
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

function TTestFlacWriter.Decode(const AFile: string; out ARate, AChannels, ABits: Integer): TBytes8;
var
  Src: TAudioSource;
  Buf: array[0..65535] of Byte;
  Got, Len: Integer;
begin
  Result := nil;
  Src := CreatePcmFileSource(AFile);
  AssertNotNull('the decoder opens the file', Src);
  try
    ARate := Src.GetSampleRate;
    AChannels := Src.GetChannels;
    ABits := Src.GetBitsPerSample;
    Len := 0;
    repeat
      Got := Src.ReadData(@Buf[0], SizeOf(Buf) - SizeOf(Buf) mod (AChannels * (ABits div 8)));
      if Got <= 0 then Break;
      SetLength(Result, Len + Got);
      Move(Buf[0], Result[Len], Got);
      Inc(Len, Got);
    until False;
    AssertEquals('no damaged frame', 0, DamagedFramesOf(Src));
  finally
    Src.Free;
  end;
end;

procedure TTestFlacWriter.RoundTrip(ASignal: TSignal; AFrames, ARate, AChannels, ABits, ALevel: Integer;
  const AWhat: string);
var
  Sound, Back: TBytes8;
  Name: string;
  R, C, B: Integer;
begin
  Sound := Make(ASignal, AFrames, AChannels, ABits);
  Name := Encode(Sound, ARate, AChannels, ABits, ALevel, 'a.flac');
  Back := Decode(Name, R, C, B);
  AssertEquals(AWhat + ': rate', ARate, R);
  AssertEquals(AWhat + ': channels', AChannels, C);
  AssertEquals(AWhat + ': bits', ABits, B);
  AssertEquals(AWhat + ': length', Length(Sound), Length(Back));
  AssertTrue(AWhat + ': the samples', (Length(Sound) = 0) or CompareMem(@Sound[0], @Back[0], Length(Sound)));
  DeleteFile(Name);
end;

procedure TTestFlacWriter.EveryLevelGivesTheSamplesBack;
var
  L: Integer;
begin
  for L := FLAC_LEVEL_MIN to FLAC_LEVEL_MAX do
  begin
    RoundTrip(sgMusic, 30000, 44100, 2, 16, L, Format('16 bit, level %d', [L]));
    RoundTrip(sgMusic, 30000, 96000, 2, 24, L, Format('24 bit, level %d', [L]));
  end;
end;

procedure TTestFlacWriter.EveryKindOfSignalComesBack;
const
  NAMES: array[TSignal] of string = ('music', 'noise', 'silence', 'constant', 'low bits zero', 'extremes',
    'the same in both channels', 'sine');
  LEVELS: array[0..2] of Integer = (0, 5, 8);
var
  S: TSignal;
  I, Bits: Integer;
begin
  for S := Low(TSignal) to High(TSignal) do
    for I := 0 to High(LEVELS) do
      for Bits := 2 to 3 do
        RoundTrip(S, 20000, 48000, 2, Bits * 8, LEVELS[I], Format('%s, %d bit, level %d', [NAMES[S], Bits * 8, LEVELS[I]]));
end;

procedure TTestFlacWriter.OneToEightChannelsComeBack;
var
  C: Integer;
begin
  for C := 1 to 8 do
  begin
    RoundTrip(sgMusic, 9000, 48000, C, 16, 5, Format('%d channels, 16 bit', [C]));
    RoundTrip(sgMusic, 9000, 48000, C, 24, 5, Format('%d channels, 24 bit', [C]));
  end;
end;

procedure TTestFlacWriter.EveryLengthAroundABlockComesBack;
const
  LENGTHS: array[0..12] of Integer = (1, 2, 5, 16, 33, 255, 256, 257, 4095, 4096, 4097, 8192, 12289);
var
  I: Integer;
begin
  for I := 0 to High(LENGTHS) do
  begin
    RoundTrip(sgMusic, LENGTHS[I], 44100, 2, 16, 8, Format('%d frames', [LENGTHS[I]]));
    RoundTrip(sgNoise, LENGTHS[I], 44100, 1, 24, 5, Format('%d frames of noise', [LENGTHS[I]]));
  end;
end;

procedure TTestFlacWriter.UnusualRatesComeBack;
const
  RATES: array[0..8] of Integer = (8000, 11025, 37800, 65535, 88200, 176400, 352800, 384000, 705600);
var
  I: Integer;
begin
  for I := 0 to High(RATES) do
    RoundTrip(sgMusic, 6000, RATES[I], 2, 24, 5, Format('%d Hz', [RATES[I]]));
end;

procedure TTestFlacWriter.TheSameFileWhateverTheSizeOfTheWrites;
var
  Sound: TBytes8;
  A, B: TMemoryStream;
begin
  Sound := Make(sgMusic, 20000, 2, 16);
  A := TMemoryStream.Create;
  B := TMemoryStream.Create;
  try
    A.LoadFromFile(Encode(Sound, 44100, 2, 16, 5, 'big.flac', 20000));
    B.LoadFromFile(Encode(Sound, 44100, 2, 16, 5, 'small.flac', 7));
    AssertEquals('the same size', A.Size, B.Size);
    AssertTrue('the same bytes', CompareMem(A.Memory, B.Memory, A.Size));
  finally
    A.Free;
    B.Free;
  end;
end;

procedure TTestFlacWriter.TheHeaderHoldsTheLengthAndTheMd5;
var
  Sound: TBytes8;
  M: TMemoryStream;
  P: PByte;
  Digest: TMDDigest;
  Total: Int64;
  I: Integer;
begin
  Sound := Make(sgMusic, 10000, 2, 24);
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(Encode(Sound, 96000, 2, 24, 5, 'h.flac'));
    P := M.Memory;
    AssertTrue('begins with fLaC', (P[0] = Ord('f')) and (P[1] = Ord('L')) and (P[2] = Ord('a')) and (P[3] = Ord('C')));
    AssertEquals('the first block is the stream''s description', 0, P[4] and $7F);
    AssertEquals('34 bytes', 34, P[7]);
    { rate: 20 bits from byte 18 }
    AssertEquals('rate', 96000, (P[18] shl 12) or (P[19] shl 4) or (P[20] shr 4));
    AssertEquals('channels', 2, ((P[20] shr 1) and 7) + 1);
    AssertEquals('bits', 24, (((P[20] and 1) shl 4) or (P[21] shr 4)) + 1);
    Total := (Int64(P[21] and $0F) shl 32) or (Int64(P[22]) shl 24) or (P[23] shl 16) or (P[24] shl 8) or P[25];
    AssertEquals('frames', 10000, Total);
    AssertTrue('the smallest frame is known', ((P[12] shl 16) or (P[13] shl 8) or P[14]) > 0);
    AssertTrue('the largest frame is not smaller', ((P[15] shl 16) or (P[16] shl 8) or P[17]) >=
      ((P[12] shl 16) or (P[13] shl 8) or P[14]));
    Digest := MDBuffer(Sound[0], Length(Sound), MD_VERSION_5);
    for I := 0 to 15 do
      AssertEquals(Format('MD5 byte %d', [I]), Digest[I], P[26 + I]);
  finally
    M.Free;
  end;
end;

procedure TTestFlacWriter.TheSeekTablePointsAtFrames;
var
  Sound: TBytes8;
  M: TMemoryStream;
  P: PByte;
  Pos, Len, Kind, Points, I, FirstFrame, TablePos: Integer;
  Last: Boolean;
  Sample, Offset, Before: Int64;

  function BE64(A: PByte): Int64;
  var
    K: Integer;
  begin
    Result := 0;
    for K := 0 to 7 do Result := (Result shl 8) or A[K];
  end;

begin
  { 35 seconds at 8 kHz: points at 0, 10, 20 and 30 seconds }
  Sound := Make(sgMusic, 280000, 1, 16);
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(Encode(Sound, 8000, 1, 16, 2, 's.flac'));
    P := M.Memory;
    Pos := 4;
    TablePos := 0;
    Points := 0;
    repeat
      Last := (P[Pos] and $80) <> 0;
      Kind := P[Pos] and $7F;
      Len := (P[Pos + 1] shl 16) or (P[Pos + 2] shl 8) or P[Pos + 3];
      if Kind = 3 then
      begin
        TablePos := Pos + 4;
        Points := Len div 18;
      end;
      Inc(Pos, 4 + Len);
    until Last;
    FirstFrame := Pos;
    AssertEquals('points', 4, Points);
    Before := -1;
    for I := 0 to Points - 1 do
    begin
      Sample := BE64(P + TablePos + I * 18);
      Offset := BE64(P + TablePos + I * 18 + 8);
      AssertTrue('the points go on', Sample > Before);
      AssertEquals('a point is the start of a block', 0, Sample mod 4096);
      AssertTrue('about every ten seconds', Sample >= Int64(I) * 80000);
      AssertTrue('inside the file', FirstFrame + Offset + 2 < M.Size);
      AssertEquals('a frame begins there', $FF, P[FirstFrame + Offset]);
      AssertEquals('a frame begins there (2)', $F8, P[FirstFrame + Offset + 1]);
      Before := Sample;
    end;
  finally
    M.Free;
  end;
end;

procedure TTestFlacWriter.MusicBecomesSmallerAndMoreSoAtHigherLevels;
var
  Sound: TBytes8;
  S0, S5, S8: Int64;

  function SizeOf_(const AName: string): Int64;
  var
    F: TFileStream;
  begin
    F := TFileStream.Create(AName, fmOpenRead);
    try
      Result := F.Size;
    finally
      F.Free;
    end;
  end;

begin
  Sound := Make(sgMusic, 200000, 2, 16);
  S0 := SizeOf_(Encode(Sound, 44100, 2, 16, 0, '0.flac'));
  S5 := SizeOf_(Encode(Sound, 44100, 2, 16, 5, '5.flac'));
  S8 := SizeOf_(Encode(Sound, 44100, 2, 16, 8, '8.flac'));
  AssertTrue('smaller than the sound itself', S0 < Length(Sound));
  AssertTrue('level 5 is not larger than level 0', S5 <= S0);
  AssertTrue('level 8 is not larger than level 5', S8 <= S5);
  { silence is next to nothing }
  Sound := Make(sgSilence, 200000, 2, 16);
  AssertTrue('silence', SizeOf_(Encode(Sound, 44100, 2, 16, 5, 'z.flac')) < 12000);
end;

procedure TTestFlacWriter.WhatAFlacFileCannotHoldIsRefused;
var
  M: TMemoryStream;

  procedure Refused(ARate, AChannels, ABits: Integer; const AWhat: string);
  var
    W: TFlacWriter;
  begin
    W := nil;
    try
      W := TFlacWriter.Create(M, ARate, AChannels, ABits, 5, -1);
      W.Free;
      Fail(AWhat + ' was taken');
    except
      on E: EWriterError do ;
    end;
  end;

begin
  M := TMemoryStream.Create;
  try
    Refused(44100, 9, 16, 'nine channels');
    Refused(44100, 2, 32, '32 bit');
    Refused(2000000, 2, 16, 'a rate above what the header holds');
  finally
    M.Free;
  end;
end;

procedure TTestFlacWriter.AFileIsConvertedToFlac;
var
  Sound, Back: TBytes8;
  Opt: TConvertOptions;
  Res: TConvertResult;
  R, C, B: Integer;
begin
  { a FLAC file made here is the source; its copy as FLAC and as WAV hold the
    same samples }
  Sound := Make(sgMusic, 50000, 2, 24);
  Encode(Sound, 88200, 2, 24, 3, 'source.flac');
  Opt := DefaultConvertOptions;
  Opt.Target := ctFlac;
  Opt.FlacLevel := 8;
  AssertTrue('converted', ConvertFile(FDir + 'source.flac', FDir + 'copy.flac', Opt, nil, Res));
  AssertEquals('frames', 50000, Res.Frames);
  AssertFalse('nothing is rounded', Res.Dithered);
  Back := Decode(FDir + 'copy.flac', R, C, B);
  AssertEquals('length', Length(Sound), Length(Back));
  AssertTrue('the samples', CompareMem(@Sound[0], @Back[0], Length(Sound)));
  AssertFalse('no temporary file is left', FileExists(FDir + 'copy.~.tmp.flac'));
  { the name must end with .flac }
  AssertFalse('a wrong ending is refused', ConvertFile(FDir + 'source.flac', FDir + 'copy.wav', Opt, nil, Res));
  AssertTrue('as a refusal', Res.Status = csRefused);
end;

procedure TTestFlacWriter.ThirtyTwoBitsBecomeTwentyFourInAFlacFile;
var
  Sound: TBytes8;
  Opt: TConvertOptions;
  Res: TConvertResult;
begin
  Sound := Make(sgMusic, 20000, 2, 24);
  Encode(Sound, 48000, 2, 24, 5, 'source.flac');
  Opt := DefaultConvertOptions;
  { a WAV file with 32 bits from it, then that file to FLAC }
  Opt.Bits := 32;
  AssertTrue('32 bit WAV', ConvertFile(FDir + 'source.flac', FDir + 'wide.wav', Opt, nil, Res));
  Opt.Bits := 0;
  Opt.Target := ctFlac;
  AssertTrue('to FLAC', ConvertFile(FDir + 'wide.wav', FDir + 'narrow.flac', Opt, nil, Res));
  AssertEquals('24 bits', 24, Res.OutBits);
  AssertTrue('rounded with dither', Res.Dithered);
  Opt.Bits := 32;
  AssertFalse('32 bits asked for', ConvertFile(FDir + 'wide.wav', FDir + 'no.flac', Opt, nil, Res));
  AssertTrue('is refused', Res.Status = csRefused);
end;

initialization
  RegisterTest(TTestFlacWriter);

end.
