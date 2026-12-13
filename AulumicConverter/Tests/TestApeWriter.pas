unit TestApeWriter;

{ ==============================================================================
  Aulumic Converter tests - TestApeWriter
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The writer of Monkey's Audio files: what it writes is decoded again by the
  decoder of the engine and must be the samples that went in, at every level
  and for every kind of signal; the head must say what the file is and hold
  its MD5; the table must say where each frame begins.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, md5, ACWriters, ACApeWriter, ALDecApe, ALReaderAPE;

type
  TApeSignal = (asMusic, asNoise, asSilence, asConstant, asExtremes, asSameBoth, asFirstOnly, asSecondOnly, asSine);
  TApeBytes = array of Byte;

  TTestApeWriter = class(TTestCase)
  private
    FDir: string;
    function Make(ASignal: TApeSignal; AFrames, AChannels, ABits: Integer): TApeBytes;
    function Encode(const ASound: TApeBytes; ARate, AChannels, ABits, ALevel: Integer; const AName: string;
      AChunk: Integer = 0; AExpected: Int64 = -2): string;
    function Decode(const AFile: string; out ARate, AChannels, ABits: Integer): TApeBytes;
    procedure RoundTrip(ASignal: TApeSignal; AFrames, ARate, AChannels, ABits, ALevel: Integer; const AWhat: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EveryLevelGivesTheSamplesBack;
    procedure EveryKindOfSignalComesBack;
    procedure EveryLengthAroundAFrameComesBack;
    procedure UnusualRatesComeBack;
    procedure TheSameFileWhateverTheSizeOfTheWrites;
    procedure TheLoopsInAssemblerGiveThePascalBytes;
    procedure TheHeadSaysWhatTheFileIsAndHoldsItsMd5;
    procedure TheTableSaysWhereEachFrameBegins;
    procedure ALittleMoreSoundThanExpectedMovesNothing;
    procedure MoreSoundThanExpectedStillFits;
    procedure MusicBecomesSmaller;
    procedure WhatAnApeFileCannotHoldIsRefused;
    procedure AFileIsConvertedToApe;
    procedure ThirtyTwoBitsBecomeTwentyFourInAnApeFile;
    procedure MoreThanTwoChannelsBecomeStereoInAnApeFile;
  end;

implementation

uses
  ALReaders, ALSourceFactory, ACConvert;

const
  LEVELS: array[0..3] of Integer = (APE_LEVEL_FAST, APE_LEVEL_NORMAL, APE_LEVEL_HIGH, APE_LEVEL_EXTRA_HIGH);
  LEVEL_NAMES: array[0..3] of string = ('Fast', 'Normal', 'High', 'Extra High');
  FRAME = 73728;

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

procedure TTestApeWriter.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-ape-' + IntToStr(GetProcessID) +
    PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
end;

procedure TTestApeWriter.TearDown;
begin
  DeleteTree(FDir);
end;

function TTestApeWriter.Make(ASignal: TApeSignal; AFrames, AChannels, ABits: Integer): TApeBytes;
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
      { the two channels of the music differ, so the stereo path is used }
      Phase := I * (0.031 + 0.007 * C);
      case ASignal of
        asMusic: V := Round(Full * (0.45 * Sin(Phase) + 0.2 * Sin(Phase * 3.7 + C) + 0.05 * Sin(Phase * 11.3))) +
                      Integer(NextSeed(Seed) shr 26) - 32;
        asNoise: V := Integer(NextSeed(Seed) shr (32 - ABits)) - Full - 1;
        asSilence: V := 0;
        asConstant: V := -1234 * (C + 1);
        asExtremes: if ((I div 7) + C) mod 2 = 0 then V := Full else V := -Full - 1;
        asSameBoth: V := Round(Full * 0.6 * Sin(I * 0.02));
        asFirstOnly: if C = 0 then V := Round(Full * 0.6 * Sin(I * 0.02)) else V := 0;
        asSecondOnly: if C = 1 then V := Round(Full * 0.6 * Sin(I * 0.02)) else V := 0;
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

function TTestApeWriter.Encode(const ASound: TApeBytes; ARate, AChannels, ABits, ALevel: Integer;
  const AName: string; AChunk: Integer; AExpected: Int64): string;
var
  F: TFileStream;
  W: TApeWriter;
  FrameBytes, Pos, Take: Integer;
begin
  Result := FDir + AName;
  FrameBytes := AChannels * (ABits div 8);
  if AExpected = -2 then AExpected := Length(ASound) div FrameBytes;
  F := TFileStream.Create(Result, fmCreate);
  try
    W := TApeWriter.Create(F, ARate, AChannels, ABits, ALevel, AExpected);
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

function TTestApeWriter.Decode(const AFile: string; out ARate, AChannels, ABits: Integer): TApeBytes;
var
  Src: TAudioSource;
  Buf: array of Byte;
  Got, Len, Ask: Integer;
begin
  Result := nil;
  Src := CreatePcmFileSource(AFile);
  AssertNotNull('the decoder opens the file', Src);
  try
    ARate := Src.GetSampleRate;
    AChannels := Src.GetChannels;
    ABits := Src.GetBitsPerSample;
    Buf := nil;
    SetLength(Buf, 1 shl 20);
    Ask := Length(Buf) - Length(Buf) mod (AChannels * (ABits div 8));
    Len := 0;
    repeat
      Got := Src.ReadData(@Buf[0], Ask);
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

procedure TTestApeWriter.RoundTrip(ASignal: TApeSignal; AFrames, ARate, AChannels, ABits, ALevel: Integer;
  const AWhat: string);
var
  Sound, Back: TApeBytes;
  Name: string;
  R, C, B: Integer;
begin
  Sound := Make(ASignal, AFrames, AChannels, ABits);
  Name := Encode(Sound, ARate, AChannels, ABits, ALevel, 'a.ape');
  Back := Decode(Name, R, C, B);
  AssertEquals(AWhat + ': rate', ARate, R);
  AssertEquals(AWhat + ': channels', AChannels, C);
  AssertEquals(AWhat + ': bits', ABits, B);
  AssertEquals(AWhat + ': length', Length(Sound), Length(Back));
  AssertTrue(AWhat + ': the samples', CompareMem(@Sound[0], @Back[0], Length(Sound)));
  DeleteFile(Name);
end;

procedure TTestApeWriter.EveryLevelGivesTheSamplesBack;
var
  L, C: Integer;
begin
  for L := 0 to High(LEVELS) do
    for C := 1 to 2 do
    begin
      RoundTrip(asMusic, 30000, 44100, C, 16, LEVELS[L], Format('16 bit, %d channels, %s', [C, LEVEL_NAMES[L]]));
      RoundTrip(asMusic, 30000, 96000, C, 24, LEVELS[L], Format('24 bit, %d channels, %s', [C, LEVEL_NAMES[L]]));
    end;
end;

procedure TTestApeWriter.EveryKindOfSignalComesBack;
const
  NAMES: array[TApeSignal] of string = ('music', 'noise', 'silence', 'constant', 'extremes',
    'the same in both channels', 'the first channel only', 'the second channel only', 'sine');
var
  S: TApeSignal;
  L, Bits, C: Integer;
begin
  for S := Low(TApeSignal) to High(TApeSignal) do
    for L := 0 to High(LEVELS) do
      for Bits := 2 to 3 do
        for C := 1 to 2 do
          RoundTrip(S, 12000, 48000, C, Bits * 8, LEVELS[L],
            Format('%s, %d bit, %d channels, %s', [NAMES[S], Bits * 8, C, LEVEL_NAMES[L]]));
end;

procedure TTestApeWriter.EveryLengthAroundAFrameComesBack;
const
  LENGTHS: array[0..9] of Integer = (1, 2, 5, 33, FRAME - 1, FRAME, FRAME + 1, 2 * FRAME - 1, 2 * FRAME, 2 * FRAME + 7);
var
  I: Integer;
begin
  for I := 0 to High(LENGTHS) do
  begin
    RoundTrip(asMusic, LENGTHS[I], 44100, 2, 16, APE_LEVEL_NORMAL, Format('%d frames', [LENGTHS[I]]));
    RoundTrip(asNoise, LENGTHS[I], 44100, 1, 24, APE_LEVEL_FAST, Format('%d frames of noise', [LENGTHS[I]]));
  end;
  { the longer frames of Extra High }
  for I := -1 to 1 do
    RoundTrip(asMusic, 4 * FRAME + I, 44100, 2, 16, APE_LEVEL_EXTRA_HIGH, Format('%d frames, Extra High', [4 * FRAME + I]));
end;

procedure TTestApeWriter.UnusualRatesComeBack;
const
  RATES: array[0..6] of Integer = (8000, 11025, 37800, 88200, 176400, 352800, 705600);
var
  I: Integer;
begin
  for I := 0 to High(RATES) do
    RoundTrip(asMusic, 6000, RATES[I], 2, 24, APE_LEVEL_NORMAL, Format('%d Hz', [RATES[I]]));
end;

procedure TTestApeWriter.TheSameFileWhateverTheSizeOfTheWrites;
var
  Sound: TApeBytes;
  A, B: TMemoryStream;
begin
  Sound := Make(asMusic, FRAME + 20000, 2, 16);
  A := TMemoryStream.Create;
  B := TMemoryStream.Create;
  try
    A.LoadFromFile(Encode(Sound, 44100, 2, 16, APE_LEVEL_NORMAL, 'big.ape', 200000));
    B.LoadFromFile(Encode(Sound, 44100, 2, 16, APE_LEVEL_NORMAL, 'small.ape', 7));
    AssertEquals('the same size', A.Size, B.Size);
    AssertTrue('the same bytes', CompareMem(A.Memory, B.Memory, A.Size));
  finally
    A.Free;
    B.Free;
  end;
end;

procedure TTestApeWriter.TheLoopsInAssemblerGiveThePascalBytes;
const
  KINDS: array[0..2] of TApeSignal = (asMusic, asNoise, asExtremes);
var
  Sound: TApeBytes;
  A, B: TMemoryStream;
  Was: Boolean;
  L, Bits, K: Integer;
  What: string;
begin
  Was := ApeEncSimdInUse;
  A := TMemoryStream.Create;
  B := TMemoryStream.Create;
  try
    SetApeEncSimd(True);
    if not ApeEncSimdInUse then Exit;   // no assembler loops in this build
    { Normal, High and Extra High have filters; loud noise and full-scale
      steps make their sums and weights wrap }
    for L := 1 to High(LEVELS) do
      for Bits := 2 to 3 do
        for K := 0 to High(KINDS) do
        begin
          What := Format('%s, %d bit, kind %d', [LEVEL_NAMES[L], Bits * 8, K]);
          Sound := Make(KINDS[K], 40000, 2, Bits * 8);
          SetApeEncSimd(False);
          A.LoadFromFile(Encode(Sound, 48000, 2, Bits * 8, LEVELS[L], 'pascal.ape'));
          SetApeEncSimd(True);
          B.LoadFromFile(Encode(Sound, 48000, 2, Bits * 8, LEVELS[L], 'asm.ape'));
          AssertEquals(What + ': the same size', A.Size, B.Size);
          AssertTrue(What + ': the same bytes', CompareMem(A.Memory, B.Memory, A.Size));
        end;
  finally
    SetApeEncSimd(Was);
    A.Free;
    B.Free;
  end;
end;

procedure TTestApeWriter.TheHeadSaysWhatTheFileIsAndHoldsItsMd5;
var
  Sound: TApeBytes;
  M: TMemoryStream;
  P: PByte;
  Info: TApeInfo;
  Ctx: TMDContext;
  Digest: TMDDigest;
  TableBytes, FrameBytes: Cardinal;
  I: Integer;
begin
  Sound := Make(asMusic, FRAME + 1000, 2, 24);
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(Encode(Sound, 96000, 2, 24, APE_LEVEL_HIGH, 'h.ape'));
    ApeReadInfo(M, Info);
    AssertEquals('version', 3990, Info.Version);
    AssertEquals('level', APE_LEVEL_HIGH, Info.Level);
    AssertEquals('samples of a frame', FRAME, Info.BlocksPerFrame);
    AssertEquals('frames', 2, Info.Frames);
    AssertEquals('samples of the last frame', 1000, Info.FinalBlocks);
    AssertEquals('samples', FRAME + 1000, Info.TotalBlocks);
    AssertEquals('bits', 24, Info.Bits);
    AssertEquals('channels', 2, Info.Channels);
    AssertEquals('rate', 96000, Info.SampleRate);
    AssertTrue('the head says where the frames end', Info.DataEndKnown);
    AssertEquals('and that is the end of the file', M.Size, Info.DataEnd);

    P := M.Memory;
    AssertTrue('begins with "MAC "', (P[0] = Ord('M')) and (P[1] = Ord('A')) and (P[2] = Ord('C')) and (P[3] = Ord(' ')));
    AssertEquals('descriptor bytes', 52, PCardinal(P + 8)^);
    AssertEquals('header bytes', 24, PCardinal(P + 12)^);
    TableBytes := PCardinal(P + 16)^;
    AssertTrue('a place in the table for each frame', TableBytes >= 8);
    AssertEquals('no bytes of an original file', 0, PCardinal(P + 20)^);
    FrameBytes := PCardinal(P + 24)^;
    AssertEquals('the frames fill the rest of the file', M.Size - 76 - TableBytes, FrameBytes);
    AssertEquals('whole words', 0, FrameBytes mod 4);

    { the MD5 of the frames, the header and the table }
    MDInit(Ctx, MD_VERSION_5);
    MDUpdate(Ctx, (P + 76 + TableBytes)^, FrameBytes);
    MDUpdate(Ctx, (P + 52)^, 24);
    MDUpdate(Ctx, (P + 76)^, TableBytes);
    MDFinal(Ctx, Digest);
    for I := 0 to 15 do
      AssertEquals(Format('MD5 byte %d', [I]), Digest[I], P[36 + I]);
  finally
    M.Free;
  end;
end;

procedure TTestApeWriter.TheTableSaysWhereEachFrameBegins;
var
  Sound, Pcm, Buf: TApeBytes;
  M: TMemoryStream;
  Info: TApeInfo;
  Dec: TApeDecoder;
  F, Rem, Blocks: Integer;
  Start, Size, Count: Int64;
begin
  Sound := Make(asMusic, 3 * FRAME + 500, 2, 16);
  M := TMemoryStream.Create;
  Dec := TApeDecoder.Create(APE_LEVEL_FAST, 16, 2);
  try
    M.LoadFromFile(Encode(Sound, 44100, 2, 16, APE_LEVEL_FAST, 't.ape'));
    ApeReadInfo(M, Info);
    AssertEquals('frames', 4, Info.Frames);
    Pcm := nil;
    Buf := nil;
    SetLength(Pcm, FRAME * 4);
    { each frame by itself, the last one first }
    for F := Info.Frames - 1 downto 0 do
    begin
      Start := Info.Seek[F];
      if F > 0 then AssertTrue(Format('frame %d begins behind frame %d', [F, F - 1]), Start > Info.Seek[F - 1]);
      if F < Info.Frames - 1 then
      begin
        Size := Info.Seek[F + 1] - Start;
        Blocks := FRAME;
      end
      else
      begin
        Size := Info.DataEnd - Start;
        Blocks := Info.FinalBlocks;
      end;
      Rem := Integer((Start - Info.Seek[0]) and 3);
      Count := Size + Rem + 4;
      SetLength(Buf, Count + APE_FRAME_PADDING);
      FillChar(Buf[0], Length(Buf), 0);
      M.Position := Start - Rem;
      M.Read(Buf[0], Count);
      AssertTrue(Format('frame %d decodes by itself', [F]), Dec.DecodeFrame(@Buf[0], Integer(Count), Rem, Blocks, @Pcm[0]));
      AssertTrue(Format('frame %d holds its samples', [F]), CompareMem(@Pcm[0], @Sound[F * FRAME * 4], Blocks * 4));
    end;
  finally
    Dec.Free;
    M.Free;
  end;
end;

procedure TTestApeWriter.ALittleMoreSoundThanExpectedMovesNothing;

  { True when a file of AFrames samples, announced as AExpected, had its
    frames moved at the end }
  function Moved(AFrames: Integer; AExpected: Int64): Boolean;
  var
    Sound: TApeBytes;
    M: TMemoryStream;
    W: TApeWriter;
  begin
    Sound := Make(asMusic, AFrames, 2, 16);
    M := TMemoryStream.Create;
    try
      W := TApeWriter.Create(M, 44100, 2, 16, APE_LEVEL_FAST, AExpected);
      try
        W.Write(@Sound[0], Length(Sound));
        W.Finish;
        Result := W.FramesMoved;
      finally
        W.Free;
      end;
    finally
      M.Free;
    end;
  end;

begin
  AssertFalse('as long as expected', Moved(2 * FRAME, 2 * FRAME));
  { a length that was a little short: the sound ends in the next frame }
  AssertFalse('ten samples more, in a frame of their own', Moved(FRAME + 10, FRAME));
  AssertFalse('a frame and a half more', Moved(2 * FRAME + FRAME div 2, FRAME));
  { a length that is not known: -1, and 0 as well }
  AssertFalse('not known', Moved(3 * FRAME + 5, -1));
  AssertFalse('given as nothing', Moved(3 * FRAME + 5, 0));
  { far more than expected: then the frames move }
  AssertTrue('five frames where one was expected', Moved(4 * FRAME + 123, 1));
end;

procedure TTestApeWriter.MoreSoundThanExpectedStillFits;var
  Sound, Back: TApeBytes;
  Name: string;
  M: TMemoryStream;
  Info: TApeInfo;
  R, C, B: Integer;
begin
  { five frames where one sample was expected: the table had no room for them }
  Sound := Make(asMusic, 4 * FRAME + 123, 2, 16);
  Name := Encode(Sound, 44100, 2, 16, APE_LEVEL_FAST, 'more.ape', 0, 1);
  Back := Decode(Name, R, C, B);
  AssertEquals('length', Length(Sound), Length(Back));
  AssertTrue('the samples', CompareMem(@Sound[0], @Back[0], Length(Sound)));
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(Name);
    ApeReadInfo(M, Info);
    AssertEquals('frames', 5, Info.Frames);
    AssertEquals('a table of five places', 20, PCardinal(PByte(M.Memory) + 16)^);
    AssertEquals('the first frame right behind the table', 52 + 24 + 20, Info.Seek[0]);
    AssertEquals('the frames end with the file', M.Size, Info.DataEnd);
  finally
    M.Free;
  end;
  { and with the length not known at all }
  Name := Encode(Sound, 44100, 2, 16, APE_LEVEL_FAST, 'unknown.ape', 0, -1);
  Back := Decode(Name, R, C, B);
  AssertEquals('length not known: length', Length(Sound), Length(Back));
  AssertTrue('length not known: the samples', CompareMem(@Sound[0], @Back[0], Length(Sound)));
end;

procedure TTestApeWriter.MusicBecomesSmaller;
var
  Sound: TApeBytes;
  Sizes: array[0..3] of Int64;
  L: Integer;
  F: TFileStream;
begin
  Sound := Make(asMusic, 60000, 2, 16);
  for L := 0 to High(LEVELS) do
  begin
    F := TFileStream.Create(Encode(Sound, 44100, 2, 16, LEVELS[L], Format('s%d.ape', [L])), fmOpenRead);
    try
      Sizes[L] := F.Size;
    finally
      F.Free;
    end;
    AssertTrue(LEVEL_NAMES[L] + ': smaller than the samples', Sizes[L] < Length(Sound) * 3 div 4);
  end;
  AssertTrue('Normal is not larger than Fast', Sizes[1] <= Sizes[0]);
end;

procedure TTestApeWriter.WhatAnApeFileCannotHoldIsRefused;

  procedure Refused(AChannels, ABits, ALevel: Integer; const AWhat: string);
  var
    M: TMemoryStream;
    W: TApeWriter;
    Raised: Boolean;
  begin
    M := TMemoryStream.Create;
    try
      Raised := False;
      W := nil;
      try
        W := TApeWriter.Create(M, 44100, AChannels, ABits, ALevel, 1000);
      except
        on EWriterError do Raised := True;
      end;
      W.Free;
      AssertTrue(AWhat, Raised);
    finally
      M.Free;
    end;
  end;

var
  M: TMemoryStream;
  W: TApeWriter;
  Raised: Boolean;
begin
  Refused(3, 16, APE_LEVEL_NORMAL, 'three channels');
  Refused(0, 16, APE_LEVEL_NORMAL, 'no channel');
  Refused(2, 8, APE_LEVEL_NORMAL, '8 bit');
  Refused(2, 32, APE_LEVEL_NORMAL, '32 bit');
  Refused(2, 16, APE_LEVEL_INSANE, 'Insane');
  Refused(2, 16, 0, 'no level');
  { a file without sound }
  M := TMemoryStream.Create;
  W := TApeWriter.Create(M, 44100, 2, 16, APE_LEVEL_NORMAL, 0);
  try
    Raised := False;
    try
      W.Finish;
    except
      on EWriterError do Raised := True;
    end;
    AssertTrue('no sound', Raised);
  finally
    W.Free;
    M.Free;
  end;
end;

procedure TTestApeWriter.AFileIsConvertedToApe;
var
  Sound, Back: TApeBytes;
  Opt: TConvertOptions;
  Res: TConvertResult;
  R, C, B, L: Integer;
begin
  { a Monkey's Audio file made here is the source; its copies at every level
    and as a WAV file hold the same samples }
  Res := Default(TConvertResult);
  Sound := Make(asMusic, 90000, 2, 24);
  Encode(Sound, 88200, 2, 24, APE_LEVEL_FAST, 'source.ape');
  Opt := DefaultConvertOptions;
  Opt.Target := ctApe;
  for L := 0 to High(LEVELS) do
  begin
    Opt.ApeLevel := LEVELS[L];
    AssertTrue(LEVEL_NAMES[L] + ': converted: ' + Res.Message,
      ConvertFile(FDir + 'source.ape', FDir + Format('copy%d.ape', [L]), Opt, nil, Res));
    AssertEquals(LEVEL_NAMES[L] + ': frames', 90000, Res.Frames);
    AssertFalse(LEVEL_NAMES[L] + ': nothing is rounded', Res.Dithered);
    Back := Decode(FDir + Format('copy%d.ape', [L]), R, C, B);
    AssertEquals(LEVEL_NAMES[L] + ': rate', 88200, R);
    AssertEquals(LEVEL_NAMES[L] + ': length', Length(Sound), Length(Back));
    AssertTrue(LEVEL_NAMES[L] + ': the samples', CompareMem(@Sound[0], @Back[0], Length(Sound)));
    AssertFalse(LEVEL_NAMES[L] + ': no temporary file is left', FileExists(FDir + Format('copy%d.~.tmp.ape', [L])));
  end;
  Opt.Target := ctWav;
  AssertTrue('to WAV: ' + Res.Message, ConvertFile(FDir + 'source.ape', FDir + 'copy.wav', Opt, nil, Res));
  Back := Decode(FDir + 'copy.wav', R, C, B);
  AssertTrue('WAV: the samples', (Length(Sound) = Length(Back)) and CompareMem(@Sound[0], @Back[0], Length(Sound)));
  { one channel stays one channel }
  Sound := Make(asMusic, 20000, 1, 16);
  Encode(Sound, 44100, 1, 16, APE_LEVEL_NORMAL, 'mono.ape');
  Opt.Target := ctApe;
  Opt.ApeLevel := APE_LEVEL_NORMAL;
  AssertTrue('mono: ' + Res.Message, ConvertFile(FDir + 'mono.ape', FDir + 'mono2.ape', Opt, nil, Res));
  AssertEquals('mono: channels', 1, Res.OutChannels);
  Back := Decode(FDir + 'mono2.ape', R, C, B);
  AssertTrue('mono: the samples', (Length(Sound) = Length(Back)) and CompareMem(@Sound[0], @Back[0], Length(Sound)));
  { the name must end with .ape, and the level must be one of the four }
  AssertFalse('a wrong ending is refused', ConvertFile(FDir + 'source.ape', FDir + 'copy.flac', Opt, nil, Res));
  AssertTrue('as a refusal', Res.Status = csRefused);
  Opt.ApeLevel := APE_LEVEL_INSANE;
  AssertFalse('Insane is refused', ConvertFile(FDir + 'source.ape', FDir + 'insane.ape', Opt, nil, Res));
  AssertTrue('as a refusal too', Res.Status = csRefused);
  AssertFalse('and no file is made', FileExists(FDir + 'insane.ape'));
end;

procedure TTestApeWriter.ThirtyTwoBitsBecomeTwentyFourInAnApeFile;
var
  Sound: TApeBytes;
  Opt: TConvertOptions;
  Res: TConvertResult;
begin
  Res := Default(TConvertResult);
  Sound := Make(asMusic, 20000, 2, 24);
  Encode(Sound, 48000, 2, 24, APE_LEVEL_NORMAL, 'source.ape');
  Opt := DefaultConvertOptions;
  { a WAV file with 32 bits from it, then that file to Monkey's Audio }
  Opt.Bits := 32;
  AssertTrue('32 bit WAV: ' + Res.Message, ConvertFile(FDir + 'source.ape', FDir + 'wide.wav', Opt, nil, Res));
  Opt.Bits := 0;
  Opt.Target := ctApe;
  AssertTrue('to APE: ' + Res.Message, ConvertFile(FDir + 'wide.wav', FDir + 'narrow.ape', Opt, nil, Res));
  AssertEquals('24 bits', 24, Res.OutBits);
  AssertTrue('rounded with dither', Res.Dithered);
  Opt.Bits := 32;
  AssertFalse('32 bits asked for', ConvertFile(FDir + 'wide.wav', FDir + 'no.ape', Opt, nil, Res));
  AssertTrue('is refused', Res.Status = csRefused);
  { 16 bits from 24 }
  Opt.Bits := 16;
  AssertTrue('to 16 bit: ' + Res.Message, ConvertFile(FDir + 'source.ape', FDir + 'small.ape', Opt, nil, Res));
  AssertEquals('16 bits', 16, Res.OutBits);
end;

procedure TTestApeWriter.MoreThanTwoChannelsBecomeStereoInAnApeFile;
var
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
  I, C, V, P: Integer;
  Opt: TConvertOptions;
  Res: TConvertResult;
  Back: TApeBytes;
  R, Ch, B: Integer;
begin
  { 5.1 in a WAV file with the usual layout: copied into a WAV file, mixed
    for a Monkey's Audio file }
  Res := Default(TConvertResult);
  Buf := nil;
  SetLength(Buf, 12000 * 6 * 2);
  P := 0;
  for I := 0 to 11999 do
    for C := 0 to 5 do
    begin
      V := Round(5000 * Sin(2 * Pi * (200 + 90 * C) * I / 48000));
      Buf[P] := V and $FF;
      Buf[P + 1] := (V shr 8) and $FF;
      Inc(P, 2);
    end;
  F := TFileStream.Create(FDir + 'six.wav', fmCreate);
  try
    W := TWavWriter.Create(F, 48000, 6, 16, UsualChannelMask(6), Length(Buf));
    try
      W.Write(@Buf[0], Length(Buf));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
  Opt := DefaultConvertOptions;
  Opt.Target := ctApe;
  AssertTrue('converted: ' + Res.Message, ConvertFile(FDir + 'six.wav', FDir + 'two.ape', Opt, nil, Res));
  AssertTrue('mixed', Res.Mixed);
  AssertEquals('two channels', 2, Res.OutChannels);
  Back := Decode(FDir + 'two.ape', R, Ch, B);
  AssertEquals('the file has two channels', 2, Ch);
  AssertEquals('and every frame', 12000 * 2 * (B div 8), Length(Back));
end;

initialization
  RegisterTest(TTestApeWriter);

end.
