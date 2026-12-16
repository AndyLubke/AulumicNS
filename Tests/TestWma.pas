{ =============================================================================
  AulumicNS tests - TestWma
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The decoder and the reader of Windows Media Audio Lossless files. The
  fixtures are files made by the encoder of Windows from generated signals;
  their hashes were taken when the samples equalled the WAV files they were
  made from. Files with something wrong are built in memory: the packets of
  a fixture put into a new file, with a packet left out, a time changed or
  bytes overwritten.
  =============================================================================}
unit TestWma;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, fpcunit, testregistry, ALAsf, ALDecWmaLossless, ALReaderWma;

type
  TWmaPackets = record
    Audio: TAsfAudio;
    Data: array of TBytes;
    Times: array of Int64;
    Duration100ns: Int64;
  end;

  TTestWma = class(TTestCase)
  private
    function Fixture(const AParts: array of string): TBytes;
    function StreamOf(const B: TBytes): TMemoryStream;
    function ReadAll(const AFile: TBytes; out ADamaged: Integer; AChunk: Integer = 0): TBytes;
    function Take(const AFile: TBytes): TWmaPackets;
    function Mux(const P: TWmaPackets; ALeaveOut: Integer = -1; AEmptyAfter: Integer = -1; AEmpty: Integer = 0): TBytes;
    procedure CheckMusicOrSilence(const AName: string; const APlain, AGot: TBytes; AFrameBytes, AFrom: Integer);
    function StartPackets(const P: TWmaPackets): TBooleanDynArray;
    function Refused(const AFile: TBytes): string;
    procedure CheckFile(const AName: string; const AParts: array of string; AChannels, ARate, ABits: Integer;
      AFrames: Int64; AHash: QWord);
    procedure CheckSeeks(const AName: string; const AParts: array of string; AStep: Integer);
    procedure CheckOnlySilenceDiffers(const AName: string; const APlain, AGot: TBytes; AFrameBytes: Integer;
      AFirstSame, ALastSame: Integer);
  published
    procedure TheFilesAreReadAsTheirSamples;
    procedure ReadsOfAnySizeGiveTheSameSamples;
    procedure ASeekGivesTheSamplesOfAStraightRead;
    procedure AReadFromTheStartAgainGivesTheSameSamples;
    procedure TheDecoderBeginsOnlyAtAFrameWithItsOwnFilters;
    procedure TheLengthIsCountedNotTakenFromTheHeader;
    procedure TheSamePacketsInANewFileGiveTheSameSamples;
    procedure AStreamWhoseTimesBeginLaterIsReadTheSame;
    procedure AMissingPacketIsSilenceOfItsLength;
    procedure ALostPartIsCountedByTheSource;
    procedure APlaceThatDoesNotFitThePacketTimesIsALostPart;
    procedure WrongBytesDoNotMoveTheMusicBehindThem;
    procedure AFileOfAnotherKindIsRefusedByName;
    procedure TheDecoderRefusesWhatItDoesNotRead;
    procedure AFileIsKnownByWhatItHolds;
    procedure DamagedFilesNeverHangOrRaise;
    procedure ARecoveryReadsEachPacketOnlyAFewTimes;
    procedure ADamagedTimeNearTheEndDoesNotLengthenTheTrack;
    procedure ASampleRateBeyondAnyRealOneIsRefusedByName;
    procedure ADamagedTimeOfTheFirstPacketMovesNothing;
    procedure ARecoveryDoesNotBelieveATimeThatJumpsForward;
    procedure ASeekWithNoStartInReachDoesNotDecodeFromTheStart;
    procedure AMissingPacketGivesOnlyMusicOrSilence;
    procedure APacketInTheWrongPlaceGivesOnlyMusicOrSilence;
    procedure AStartTileThatFailsLeavesTheDecoderWaiting;  end;

{ The smallest of the files of Windows' encoder (16 bit, 44.1 kHz, stereo,
  one packet), for other test units }
function WmaFixtureD: TBytes;
function WmaFixtureDFrames: Integer;
function WmaFixtureDHash: QWord;
{ The fixtures by their letter: A 16 bit 44.1 kHz stereo, B 24 bit 96 kHz
  stereo, C 24 bit 48 kHz in six channels, D as above }
function WmaFixtureNamed(AWhich: Char; out AFrames: Integer): TBytes;
function WmaHashOf(const B: TBytes): QWord;

implementation

uses
  base64, Math, ALReaders, ALSourceFactory, TestHelpers, TestAsf;

{$I WmaFixtures.inc}
{$push}{$R-}{$Q-}
function Fnv(const B: TBytes): QWord;
var
  I: Integer;
begin
  Result := QWord($CBF29CE484222325);
  for I := 0 to High(B) do
    Result := (Result xor B[I]) * QWord($100000001B3);
end;

function NextRandom(var ASeed: Cardinal): Cardinal;
begin
  ASeed := ASeed * 1664525 + 1013904223;
  Result := ASeed shr 8;
end;
{$pop}

function WmaFixtureD: TBytes;
var
  I, At: Integer;
  S: RawByteString;
begin
  Result := nil;
  At := 0;
  for I := 0 to High(WMA_D_B64) do
  begin
    S := DecodeStringBase64(WMA_D_B64[I]);
    SetLength(Result, At + Length(S));
    Move(S[1], Result[At], Length(S));
    Inc(At, Length(S));
  end;
end;

function PartsToBytes(const AParts: array of string): TBytes;
var
  I, At: Integer;
  S: RawByteString;
begin
  Result := nil;
  At := 0;
  for I := 0 to High(AParts) do
  begin
    S := DecodeStringBase64(AParts[I]);
    SetLength(Result, At + Length(S));
    Move(S[1], Result[At], Length(S));
    Inc(At, Length(S));
  end;
end;

function WmaFixtureNamed(AWhich: Char; out AFrames: Integer): TBytes;
begin
  case AWhich of
    'A': begin Result := PartsToBytes(WMA_A_B64); AFrames := WMA_A_FRAMES; end;
    'B': begin Result := PartsToBytes(WMA_B_B64); AFrames := WMA_B_FRAMES; end;
    'C': begin Result := PartsToBytes(WMA_C_B64); AFrames := WMA_C_FRAMES; end;
  else
    begin Result := PartsToBytes(WMA_D_B64); AFrames := WMA_D_FRAMES; end;
  end;
end;

function WmaFixtureDFrames: Integer;
begin
  Result := WMA_D_FRAMES;
end;

function WmaFixtureDHash: QWord;
begin
  Result := WMA_D_HASH;
end;

function WmaHashOf(const B: TBytes): QWord;
begin
  Result := Fnv(B);
end;

function TTestWma.Fixture(const AParts: array of string): TBytes;var
  I, At: Integer;
  S: RawByteString;
begin
  Result := nil;
  At := 0;
  for I := 0 to High(AParts) do
  begin
    S := DecodeStringBase64(AParts[I]);
    SetLength(Result, At + Length(S));
    Move(S[1], Result[At], Length(S));
    Inc(At, Length(S));
  end;
end;

function TTestWma.StreamOf(const B: TBytes): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if Length(B) > 0 then
    Result.WriteBuffer(B[0], Length(B));
  Result.Position := 0;
end;

function TTestWma.ReadAll(const AFile: TBytes; out ADamaged: Integer; AChunk: Integer): TBytes;
var
  R: TWmaReader;
  Got, At, Want: Integer;
begin
  Result := nil;
  R := TWmaReader.CreateOnStream(StreamOf(AFile));
  try
    SetLength(Result, R.DataSize + 4096);
    At := 0;
    repeat
      Want := Length(Result) - At;
      if (AChunk > 0) and (Want > AChunk) then
        Want := AChunk;
      Got := R.ReadData(@Result[At], Want);
      Inc(At, Got);
    until Got <= 0;
    SetLength(Result, At);
    ADamaged := R.DamagedFrames;
  finally
    R.Free;
  end;
end;

{ The packets of sound of a file, with their times }
function TTestWma.Take(const AFile: TBytes): TWmaPackets;
var
  A: TAsfReader;
  O: TAsfObject;
  N: Integer;
begin
  Result.Data := nil;
  Result.Times := nil;
  A := TAsfReader.Create(StreamOf(AFile), True);
  try
    Result.Audio := A.Audio;
    Result.Duration100ns := A.Duration100ns;
    N := 0;
    while A.ReadObject(O) do
    begin
      SetLength(Result.Data, N + 1);
      SetLength(Result.Times, N + 1);
      SetLength(Result.Data[N], O.Size);
      Move(O.Data^, Result.Data[N][0], O.Size);
      Result.Times[N] := O.TimeMs;
      Inc(N);
    end;
  finally
    A.Free;
  end;
end;

{ A new file of those packets, one a packet of the file }
function TTestWma.Mux(const P: TWmaPackets; ALeaveOut, AEmptyAfter, AEmpty: Integer): TBytes;
var
  M: TAsfMaker;
  I, J: Integer;
  Empty: TBytes;
begin
  Empty := nil;
  SetLength(Empty, 10);
  M := TAsfMaker.Create(P.Audio.BlockAlign + 64);
  try
    M.FormatTag := P.Audio.FormatTag;
    M.Channels := P.Audio.Channels;
    M.SampleRate := P.Audio.SampleRate;
    M.BlockAlign := P.Audio.BlockAlign;
    M.Bits := P.Audio.BitsPerSample;
    M.Extra := Copy(P.Audio.Extra);
    M.PrerollMs := 0;
    M.Play100ns := P.Duration100ns;
    for I := 0 to High(P.Data) do
    begin
      if I <> ALeaveOut then
        M.Single(1, Cardinal(I and $FF), 0, Cardinal(Length(P.Data[I])), Cardinal(P.Times[I]), P.Data[I]);
      { packets that hold only another stream's payloads }
      if I = AEmptyAfter then
        for J := 1 to AEmpty do
          M.Single(2, Cardinal(J and $FF), 0, 10, Cardinal(P.Times[I]), Empty);
    end;
    Result := M.Finish;
  finally
    M.Free;
  end;
end;

function TTestWma.Refused(const AFile: TBytes): string;
begin
  Result := '';
  try
    TWmaReader.CreateOnStream(StreamOf(AFile)).Free;
  except
    on E: EWmaFileError do
      Result := E.Message;
    on E: EAsfError do
      Result := E.Message;
  end;
end;

procedure TTestWma.CheckFile(const AName: string; const AParts: array of string; AChannels, ARate, ABits: Integer;
  AFrames: Int64; AHash: QWord);
var
  R: TWmaReader;
  Pcm: TBytes;
  Damaged: Integer;
begin
  R := TWmaReader.CreateOnStream(StreamOf(Fixture(AParts)));
  try
    AssertEquals(AName + ': channels', AChannels, R.Channels);
    AssertEquals(AName + ': sample rate', ARate, Integer(R.SampleRate));
    AssertEquals(AName + ': bits', ABits, R.BitsPerSample);
    AssertEquals(AName + ': samples per channel', AFrames, R.TotalFrames);
    AssertTrue(AName + ': a bit rate', R.BitrateKbps > 0);
  finally
    R.Free;
  end;
  Pcm := ReadAll(Fixture(AParts), Damaged);
  AssertEquals(AName + ': bytes read', AFrames * AChannels * (ABits div 8), Int64(Length(Pcm)));
  AssertEquals(AName + ': nothing damaged', 0, Damaged);
  AssertEquals(AName + ': the samples', IntToHex(AHash, 16), IntToHex(Fnv(Pcm), 16));
end;

procedure TTestWma.TheFilesAreReadAsTheirSamples;
begin
  CheckFile('A', WMA_A_B64, 2, 44100, 16, WMA_A_FRAMES, WMA_A_HASH);
  CheckFile('B', WMA_B_B64, 2, 96000, 24, WMA_B_FRAMES, WMA_B_HASH);
  CheckFile('C', WMA_C_B64, 6, 48000, 24, WMA_C_FRAMES, WMA_C_HASH);
  CheckFile('D', WMA_D_B64, 2, 44100, 16, WMA_D_FRAMES, WMA_D_HASH);
end;

procedure TTestWma.ReadsOfAnySizeGiveTheSameSamples;
var
  Damaged: Integer;
begin
  AssertEquals('A in reads of 4 bytes', IntToHex(WMA_A_HASH, 16),
    IntToHex(Fnv(ReadAll(Fixture(WMA_A_B64), Damaged, 4)), 16));
  AssertEquals('A in reads of 1003 frames', IntToHex(WMA_A_HASH, 16),
    IntToHex(Fnv(ReadAll(Fixture(WMA_A_B64), Damaged, 1003 * 4)), 16));
  { a read that is no whole number of frames hands out whole frames }
  AssertEquals('C in reads of 18 bytes and one more', IntToHex(WMA_C_HASH, 16),
    IntToHex(Fnv(ReadAll(Fixture(WMA_C_B64), Damaged, 19)), 16));
  AssertEquals('B in reads of 4096 frames', IntToHex(WMA_B_HASH, 16),
    IntToHex(Fnv(ReadAll(Fixture(WMA_B_B64), Damaged, 4096 * 6)), 16));
end;

procedure TTestWma.CheckSeeks(const AName: string; const AParts: array of string; AStep: Integer);
var
  Plain, Buf: TBytes;
  R: TWmaReader;
  Damaged, FrameBytes, Got, Want, K: Integer;
  N, At: Int64;
begin
  Plain := ReadAll(Fixture(AParts), Damaged);
  R := TWmaReader.CreateOnStream(StreamOf(Fixture(AParts)));
  try
    FrameBytes := R.Channels * (R.BitsPerSample div 8);
    N := R.TotalFrames;
    Buf := nil;
    SetLength(Buf, 3000 * FrameBytes);
    K := 0;
    At := 0;
    while At <= N do
    begin
      R.SeekFrame(At);
      Want := Integer(Min(Int64(3000), N - At)) * FrameBytes;
      Got := R.ReadData(@Buf[0], Length(Buf));
      AssertEquals(Format('%s: bytes read at %d', [AName, At]), Want, Got);
      if Got > 0 then
        AssertTrue(Format('%s: a seek to %d gives the samples of a straight read', [AName, At]),
          CompareMem(@Buf[0], @Plain[At * FrameBytes], Got));
      AssertEquals(Format('%s: where the reader says it is, at %d', [AName, At]),
        (At + Got div FrameBytes) / N, R.GetProgress, 1e-9);
      { the ends, the samples beside a frame's border, then steps }
      Inc(K);
      case K of
        1: At := 1;
        2: At := 2047;
        3: At := 2048;
        4: At := 2049;
        5: At := N - 1;
        6: At := N;
        7: At := AStep;
      else
        if At = N then
          Break;
        Inc(At, AStep);
        if At > N then
          At := N;
      end;
      if (K = 6) and (N = 0) then
        Break;
    end;
    { backwards too, and a place twice }
    R.SeekFrame(N div 2);
    R.SeekFrame(7);
    Got := R.ReadData(@Buf[0], 100 * FrameBytes);
    AssertEquals(AName + ': after two seeks', 100 * FrameBytes, Got);
    AssertTrue(AName + ': the samples behind the second seek', CompareMem(@Buf[0], @Plain[7 * FrameBytes], Got));
    R.Seek(0.5);
    Got := R.ReadData(@Buf[0], 10 * FrameBytes);
    AssertTrue(AName + ': a seek by a part of the whole',
      (Got = 10 * FrameBytes) and CompareMem(@Buf[0], @Plain[Round(0.5 * N) * FrameBytes], Got));
    AssertEquals(AName + ': nothing damaged by seeking', 0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestWma.ASeekGivesTheSamplesOfAStraightRead;
var
  Plain, Buf, F: TBytes;
  R: TWmaReader;
  Damaged, Got, Back: Integer;
  At: Int64;
begin
  { a packet's time is whole milliseconds: a target less than a millisecond
    in front of a packet's first frame leads to that packet, which begins
    behind the target - the reader then begins a packet earlier }
  F := Fixture(WMA_A_B64);
  Plain := ReadAll(F, Damaged);
  Buf := nil;
  SetLength(Buf, 400);
  R := TWmaReader.CreateOnStream(StreamOf(F));
  try
    At := 2048;
    while At < R.TotalFrames do
    begin
      for Back in [1, 20, 43] do
      begin
        R.SeekFrame(At - Back);
        Got := R.ReadData(@Buf[0], Length(Buf));
        AssertEquals(Format('bytes read at %d', [At - Back]), Length(Buf), Got);
        AssertTrue(Format('a seek to %d, just in front of a frame, gives the samples of a straight read',
          [At - Back]), CompareMem(@Buf[0], @Plain[(At - Back) * 4], Got));
      end;
      Inc(At, 2048);
    end;
    AssertEquals('nothing counted as damaged', 0, R.DamagedFrames);
  finally
    R.Free;
  end;
  CheckSeeks('A', WMA_A_B64, 331);
  CheckSeeks('B', WMA_B_B64, 1777);
  CheckSeeks('C', WMA_C_B64, 1201);
  CheckSeeks('D', WMA_D_B64, 211);
end;

procedure TTestWma.AReadFromTheStartAgainGivesTheSameSamples;
var
  R: TWmaReader;
  Buf: TBytes;
  Got: Integer;
begin
  R := TWmaReader.CreateOnStream(StreamOf(Fixture(WMA_A_B64)));
  try
    Buf := nil;
    SetLength(Buf, R.DataSize);
    Got := R.ReadData(@Buf[0], Length(Buf));
    AssertEquals('the first read', Length(Buf), Got);
    AssertEquals('nothing behind the end', 0, R.ReadData(@Buf[0], Length(Buf)));
    { the decoder has been everywhere; the first frames must not show it }
    R.SeekFrame(0);
    FillChar(Buf[0], Length(Buf), $55);
    Got := R.ReadData(@Buf[0], Length(Buf));
    AssertEquals('the second read', Length(Buf), Got);
    AssertEquals('the samples of the second read', IntToHex(WMA_A_HASH, 16), IntToHex(Fnv(Buf), 16));
  finally
    R.Free;
  end;
end;

procedure TTestWma.TheDecoderBeginsOnlyAtAFrameWithItsOwnFilters;
var
  P: TWmaPackets;
  D: TWmaLosslessDecoder;
  I, N, Starts, Others, From, Out_: Integer;
  First: Boolean;
begin
  P := Take(Fixture(WMA_A_B64));
  D := TWmaLosslessDecoder.Create(P.Audio.Channels, P.Audio.SampleRate, P.Audio.BitsPerSample, P.Audio.BlockAlign,
    P.Audio.Extra);
  try
    AssertEquals('samples of a frame', 2048, D.SamplesPerFrame);
    AssertEquals('the speakers', 3, Integer(D.ChannelMask));
    { the stream as a whole: some frames can be begun at, most cannot }
    Starts := 0;
    Others := 0;
    for I := 0 to High(P.Data) do
    begin
      D.Feed(@P.Data[I][0], Length(P.Data[I]));
      while D.NextFrame(N) do
        if D.FrameIsStart then
          Inc(Starts)
        else
          Inc(Others);
      AssertFalse('nothing lost in packet ' + IntToStr(I), D.PacketLost);
    end;
    while D.Drain(N) do
      Inc(Others);
    AssertTrue('several frames to begin at', Starts >= 3);
    AssertTrue('most frames are not', Others > Starts * 3);
    { begun at any packet, the first frame that comes out is one of them }
    for From := 0 to High(P.Data) do
    begin
      D.Reset;
      First := True;
      Out_ := 0;
      for I := From to High(P.Data) do
      begin
        D.Feed(@P.Data[I][0], Length(P.Data[I]));
        while D.NextFrame(N) do
        begin
          if First then
            AssertTrue(Format('begun at packet %d: the first frame out is one to begin at', [From]), D.FrameIsStart);
          First := False;
          Inc(Out_);
        end;
      end;
      if From = 0 then
        AssertTrue('from the first packet, frames come out', Out_ > 30);
    end;
  finally
    D.Free;
  end;
end;

procedure TTestWma.TheLengthIsCountedNotTakenFromTheHeader;
var
  P: TWmaPackets;
  F: TBytes;
  R: TWmaReader;
  Damaged: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  { the header of a real file is not exact either }
  AssertTrue('the header says another length than the samples',
    Round(P.Duration100ns / 10000000.0 * 44100) <> WMA_A_FRAMES + 0);
  P.Duration100ns := 30000000;
  F := Mux(P);
  R := TWmaReader.CreateOnStream(StreamOf(F));
  try
    AssertEquals('a header that says 3 s', WMA_A_FRAMES, R.TotalFrames);
  finally
    R.Free;
  end;
  P.Duration100ns := 0;
  F := Mux(P);
  AssertEquals('a header that says nothing', IntToHex(WMA_A_HASH, 16), IntToHex(Fnv(ReadAll(F, Damaged)), 16));
  { no packet the decoder can begin at: the header is believed only as far
    as the file's bytes can hold sound }
  SetLength(P.Data, 1);
  SetLength(P.Times, 1);
  FillChar(P.Data[0][0], Length(P.Data[0]), $A5);
  P.Duration100ns := Int64(1000000) * 10000000;
  F := Mux(P);
  R := TWmaReader.CreateOnStream(StreamOf(F));
  try
    AssertTrue('a header that says eleven days over one packet without sound',
      R.TotalFrames <= Int64(Length(F)) * 8 * 16);
  finally
    R.Free;
  end;
end;

procedure TTestWma.TheSamePacketsInANewFileGiveTheSameSamples;
var
  Damaged: Integer;
begin
  AssertEquals('A', IntToHex(WMA_A_HASH, 16), IntToHex(Fnv(ReadAll(Mux(Take(Fixture(WMA_A_B64))), Damaged)), 16));
  AssertEquals('A: nothing damaged', 0, Damaged);
  AssertEquals('B', IntToHex(WMA_B_HASH, 16), IntToHex(Fnv(ReadAll(Mux(Take(Fixture(WMA_B_B64))), Damaged)), 16));
  AssertEquals('C', IntToHex(WMA_C_HASH, 16), IntToHex(Fnv(ReadAll(Mux(Take(Fixture(WMA_C_B64))), Damaged)), 16));
end;

procedure TTestWma.AStreamWhoseTimesBeginLaterIsReadTheSame;
var
  P: TWmaPackets;
  F, Plain, Buf: TBytes;
  R: TWmaReader;
  I, Damaged, Got: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  for I := 0 to High(P.Times) do
    Inc(P.Times[I], 7321);
  F := Mux(P);
  Plain := ReadAll(F, Damaged);
  AssertEquals('nothing damaged', 0, Damaged);
  AssertEquals('the samples', IntToHex(WMA_A_HASH, 16), IntToHex(Fnv(Plain), 16));
  R := TWmaReader.CreateOnStream(StreamOf(F));
  try
    AssertEquals('the length', WMA_A_FRAMES, R.TotalFrames);
    Buf := nil;
    SetLength(Buf, 4000);
    R.SeekFrame(50001);
    Got := R.ReadData(@Buf[0], 4000);
    AssertTrue('a seek', (Got = 4000) and CompareMem(@Buf[0], @Plain[50001 * 4], 4000));
  finally
    R.Free;
  end;
end;

{ Every sample is the plain one or silence; the first AFirstSame and the
  last ALastSame frames are the plain ones }
procedure TTestWma.CheckOnlySilenceDiffers(const AName: string; const APlain, AGot: TBytes; AFrameBytes: Integer;
  AFirstSame, ALastSame: Integer);
var
  I, Frames, Differ: Integer;
  Zero: Boolean;
  J: Integer;
begin
  AssertEquals(AName + ': the length', Length(APlain), Length(AGot));
  Frames := Length(APlain) div AFrameBytes;
  Differ := 0;
  for I := 0 to Frames - 1 do
    if not CompareMem(@APlain[I * AFrameBytes], @AGot[I * AFrameBytes], AFrameBytes) then
    begin
      Inc(Differ);
      Zero := True;
      for J := 0 to AFrameBytes - 1 do
        if AGot[I * AFrameBytes + J] <> 0 then
          Zero := False;
      if not Zero then
        Fail(Format('%s: sample %d is neither the music nor silence', [AName, I]));
      if (I < AFirstSame) or (I >= Frames - ALastSame) then
        Fail(Format('%s: sample %d should be untouched', [AName, I]));
    end;
  AssertTrue(AName + ': a part is silence', Differ >= 2048);
end;

procedure TTestWma.AMissingPacketIsSilenceOfItsLength;
var
  P: TWmaPackets;
  Plain, Got: TBytes;
  Damaged: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  Got := ReadAll(Mux(P, 2), Damaged);
  AssertTrue('the place is counted', Damaged >= 1);
  CheckOnlySilenceDiffers('packet 2 missing', Plain, Got, 4, 2048, 4000);
  { the last packet: the end is silence, the length stays what the packets
    in front of it give }
  Got := ReadAll(Mux(P, High(P.Data)), Damaged);
  AssertTrue('the end is not longer than the music', Length(Got) <= Length(Plain));
  AssertTrue('what is there is the music', CompareMem(@Plain[0], @Got[0], Min(Length(Got), 60000 * 4)));
end;

{ The engine's source of a file with a packet missing plays to the file's
  full length and says how many places were lost }
procedure TTestWma.ALostPartIsCountedByTheSource;
var
  Dir: string;
  S: TAudioSource;
  Buf: TBytes;
  Got, K: Integer;
  Total: Int64;
begin
  Dir := CreateTestDir;
  try
    WriteFileBytes(Dir + 'good.wma', Fixture(WMA_A_B64));
    WriteFileBytes(Dir + 'bad.wma', Mux(Take(Fixture(WMA_A_B64)), 2));
    Buf := nil;
    SetLength(Buf, 8192);
    for K := 0 to 1 do
    begin
      if K = 0 then S := CreatePcmFileSource(Dir + 'good.wma') else S := CreatePcmFileSource(Dir + 'bad.wma');
      try
        Total := 0;
        repeat
          Got := S.ReadData(@Buf[0], Length(Buf));
          if Got > 0 then Inc(Total, Got);
        until Got <= 0;
        AssertEquals('the full length', Int64(WMA_A_FRAMES) * 4, Total);
        if K = 0 then
          AssertEquals('nothing lost in the good file', 0, DamagedFramesOf(S))
        else
          AssertTrue('the lost place is counted', DamagedFramesOf(S) >= 1);
      finally
        S.Free;
      end;
    end;
  finally
    RemoveTestDir(Dir);
  end;
end;

procedure TTestWma.APlaceThatDoesNotFitThePacketTimesIsALostPart;var
  P: TWmaPackets;
  Plain, Got: TBytes;
  Damaged: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  { the packet says its first frame lies half a second further on: what the
    decoder hands out there is not where the stream says it is }
  Inc(P.Times[2], 500);
  Got := ReadAll(Mux(P), Damaged);
  AssertTrue('the place is counted', Damaged >= 1);
  CheckOnlySilenceDiffers('a time that does not fit', Plain, Got, 4, 2048, 4000);
end;

procedure TTestWma.WrongBytesDoNotMoveTheMusicBehindThem;
var
  P: TWmaPackets;
  Plain, Got: TBytes;
  Damaged, I, Round_: Integer;
  Seed: Cardinal;
begin
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  for Round_ := 1 to 6 do
  begin
    P := Take(Fixture(WMA_A_B64));
    Seed := 100 + Round_;
    { bytes in the middle of a packet: its head, and with it the count of
      the packets, stays right }
    for I := 200 * Round_ to 200 * Round_ + 600 * Round_ do
      P.Data[2][I] := Byte(NextRandom(Seed));
    Got := ReadAll(Mux(P), Damaged);
    AssertEquals(Format('round %d: the length', [Round_]), Length(Plain), Length(Got));
    AssertTrue(Format('round %d: the start is untouched', [Round_]), CompareMem(@Plain[0], @Got[0], 2048 * 4));
    AssertTrue(Format('round %d: the end is the music, in its place', [Round_]),
      CompareMem(@Plain[Length(Plain) - 16000], @Got[Length(Got) - 16000], 16000));
  end;
end;

procedure TTestWma.AFileOfAnotherKindIsRefusedByName;

  function Made(ATag: Word; AEncrypted, ANoAudio: Boolean; AExtra, ABits: Integer): TBytes;
  var
    M: TAsfMaker;
    B: TBytes;
  begin
    M := TAsfMaker.Create(600);
    try
      M.FormatTag := ATag;
      M.WithEncryption := AEncrypted;
      if ANoAudio then
        M.AudioStream := 0;
      B := nil;
      SetLength(B, AExtra);
      if AExtra >= 2 then
        B[0] := Byte(ABits);
      M.Extra := B;
      M.Bits := ABits;
      B := nil;
      SetLength(B, 100);
      M.Single(1, 0, 0, 100, 0, B);
      Result := M.Finish;
    finally
      M.Free;
    end;
  end;

var
  S: string;
begin
  S := Refused(Made(ASF_TAG_WMA2, False, False, 18, 16));
  AssertTrue('WMA: ' + S, (Pos('WMA', S) > 0) and (Pos('not WMA Lossless', S) > 0));
  S := Refused(Made(ASF_TAG_WMA_PRO, False, False, 18, 16));
  AssertTrue('WMA Pro: ' + S, Pos('WMA Pro', S) > 0);
  S := Refused(Made(ASF_TAG_WMA_VOICE, False, False, 18, 16));
  AssertTrue('WMA Voice: ' + S, Pos('WMA Voice', S) > 0);
  S := Refused(Made(ASF_TAG_WMA_LOSSLESS, True, False, 18, 16));
  AssertTrue('protected: ' + S, Pos('protected', S) > 0);
  S := Refused(Made(ASF_TAG_WMA_LOSSLESS, False, True, 18, 16));
  AssertTrue('no audio: ' + S, Pos('no audio', S) > 0);
  AssertTrue('codec bytes too short', Refused(Made(ASF_TAG_WMA_LOSSLESS, False, False, 6, 16)) <> '');
  AssertTrue('8 bit', Refused(Made(ASF_TAG_WMA_LOSSLESS, False, False, 18, 8)) <> '');
  AssertTrue('32 bit', Refused(Made(ASF_TAG_WMA_LOSSLESS, False, False, 18, 32)) <> '');
  AssertTrue('no Windows Media file', Refused(TBytes.Create(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32)) <> '');
end;

procedure TTestWma.TheDecoderRefusesWhatItDoesNotRead;

  function Made(AChannels, ARate, ABits, AAlign, AExtra: Integer): Boolean;
  var
    B: TBytes;
  begin
    Result := True;
    B := nil;
    SetLength(B, AExtra);
    if AExtra >= 2 then
      B[0] := Byte(ABits);
    try
      TWmaLosslessDecoder.Create(AChannels, ARate, ABits, AAlign, B).Free;
    except
      on E: EWmaError do
        Result := False;
    end;
  end;

begin
  AssertTrue('stereo, 16 bit', Made(2, 44100, 16, 13375, 18));
  AssertTrue('six channels, 24 bit', Made(6, 96000, 24, 12288, 18));
  AssertFalse('codec bytes too short', Made(2, 44100, 16, 13375, 17));
  AssertFalse('8 bit', Made(2, 44100, 8, 13375, 18));
  AssertFalse('32 bit', Made(2, 44100, 32, 13375, 18));
  AssertFalse('no channel', Made(0, 44100, 16, 13375, 18));
  AssertFalse('too many channels', Made(WMALL_MAX_CHANNELS + 1, 44100, 16, 13375, 18));
  AssertFalse('no sample rate', Made(2, 0, 16, 13375, 18));
  AssertFalse('no packet size', Made(2, 44100, 16, 0, 18));
end;

procedure TTestWma.AFileIsKnownByWhatItHolds;
var
  Dir, Name: string;
  B: TBytes;
  F: TFileStream;
  R: TWmaReader;

  procedure Save(const AName: string; const ABytes: TBytes);
  begin
    F := TFileStream.Create(AName, fmCreate);
    try
      F.WriteBuffer(ABytes[0], Length(ABytes));
    finally
      F.Free;
    end;
  end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'AulumicWmaTest_' + IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(Dir);
  try
    Name := Dir + 'lossless.wma';
    Save(Name, Fixture(WMA_D_B64));
    AssertTrue('a WMA Lossless file', WmaHoldsLossless(Name));
    R := TWmaReader.Create(Name);
    try
      AssertEquals('read from the disk', WMA_D_FRAMES, R.TotalFrames);
    finally
      R.Free;
    end;
    B := BytesOf('This is a text, not a Windows Media file at all.');
    Save(Dir + 'text.wma', B);
    AssertFalse('a text', WmaHoldsLossless(Dir + 'text.wma'));
    AssertFalse('no file', WmaHoldsLossless(Dir + 'nothing.wma'));
  finally
    DeleteFile(Dir + 'lossless.wma');
    DeleteFile(Dir + 'text.wma');
    RemoveDir(Dir);
  end;
end;

procedure TTestWma.DamagedFilesNeverHangOrRaise;

  procedure Rounds(const AName: string; const AParts: array of string; ACount: Integer; ASeed: Cardinal);
  var
    Good, B, Buf: TBytes;
    R: TWmaReader;
    K, I, N, At, Len, Got, FrameBytes: Integer;
    Total, Limit: Int64;
    Seed: Cardinal;
  begin
    Good := Fixture(AParts);
    Seed := ASeed;
    Buf := nil;
    SetLength(Buf, 65536);
    for K := 1 to ACount do
    begin
      B := Copy(Good);
      case K mod 4 of
        0:
          begin
            { single bytes anywhere }
            N := 1 + Integer(NextRandom(Seed) mod 12);
            for I := 1 to N do
              B[NextRandom(Seed) mod Cardinal(Length(B))] := Byte(NextRandom(Seed));
          end;
        1:
          begin
            { a stretch of other bytes }
            At := Integer(NextRandom(Seed) mod Cardinal(Length(B)));
            Len := Min(1 + Integer(NextRandom(Seed) mod 3000), Length(B) - At);
            for I := At to At + Len - 1 do
              B[I] := Byte(NextRandom(Seed));
          end;
        2:
          { the file cut off }
          SetLength(B, Integer(NextRandom(Seed) mod Cardinal(Length(B))));
        3:
          begin
            { a stretch of zeros, in the header more often than not }
            if NextRandom(Seed) mod 3 = 0 then
              At := Integer(NextRandom(Seed) mod Cardinal(Length(B)))
            else
              At := Integer(NextRandom(Seed) mod 1200);
            Len := Min(1 + Integer(NextRandom(Seed) mod 64), Length(B) - At);
            FillChar(B[At], Len, 0);
          end;
      end;
      try
        R := TWmaReader.CreateOnStream(StreamOf(B));
        try
          FrameBytes := R.Channels * (R.BitsPerSample div 8);
          { a damaged header may name any length: the read ends at what the
            file can hold all the same }
          Limit := Min(R.DataSize, Int64(64) * 1024 * 1024);
          Total := 0;
          repeat
            Got := R.ReadData(@Buf[0], (Length(Buf) div FrameBytes) * FrameBytes);
            Inc(Total, Got);
          until (Got <= 0) or (Total >= Limit);
          AssertTrue(Format('%s, round %d: not more than the length', [AName, K]), Total <= R.DataSize);
          R.SeekFrame(R.TotalFrames div 2);
          R.ReadData(@Buf[0], (Length(Buf) div FrameBytes) * FrameBytes);
          R.SeekFrame(0);
          R.ReadData(@Buf[0], FrameBytes * 100);
        finally
          R.Free;
        end;
      except
        on E: EWmaFileError do
          ;
        on E: EAsfError do
          ;
      end;
    end;
  end;

begin
  Rounds('D', WMA_D_B64, 240, 11);
  Rounds('C', WMA_C_B64, 60, 23);
  Rounds('A', WMA_A_B64, 40, 37);
end;

{ Which packets the decoder can begin at: it hands out a frame when it is
  given the packet and the one behind it after a Reset }
function TTestWma.StartPackets(const P: TWmaPackets): TBooleanDynArray;
var
  D: TWmaLosslessDecoder;
  K, N: Integer;
  Before: Int64;
begin
  Result := nil;
  SetLength(Result, Length(P.Data));
  D := TWmaLosslessDecoder.Create(P.Audio.Channels, P.Audio.SampleRate, P.Audio.BitsPerSample,
    P.Audio.BlockAlign, P.Audio.Extra);
  try
    for K := 0 to High(P.Data) - 1 do
    begin
      D.Reset;
      Before := D.FramesOut;
      D.Feed(@P.Data[K][0], Length(P.Data[K]));
      while D.NextFrame(N) do
        ;
      D.Feed(@P.Data[K + 1][0], Length(P.Data[K + 1]));
      while D.NextFrame(N) do
        ;
      Result[K] := D.FramesOut > Before;
    end;
  finally
    D.Free;
  end;
end;

{ Every frame of AGot from AFrom on is the frame of APlain or silence }
procedure TTestWma.CheckMusicOrSilence(const AName: string; const APlain, AGot: TBytes; AFrameBytes, AFrom: Integer);
var
  I, J, Frames: Integer;
  Zero: Boolean;
begin
  Frames := Length(AGot) div AFrameBytes;
  for I := AFrom to Frames - 1 do
    if ((I + 1) * AFrameBytes > Length(APlain)) or
       not CompareMem(@APlain[I * AFrameBytes], @AGot[I * AFrameBytes], AFrameBytes) then
    begin
      Zero := True;
      for J := 0 to AFrameBytes - 1 do
        if AGot[I * AFrameBytes + J] <> 0 then
          Zero := False;
      if not Zero then
        Fail(Format('%s: sample %d is neither the music nor silence', [AName, I]));
    end;
end;

{ After a lost packet the reader looks for a packet to begin at. Packets
  that hold no sound at all must not make it read the rest of the file at
  every try }
procedure TTestWma.ARecoveryReadsEachPacketOnlyAFewTimes;
const
  EMPTY = 400;
var
  P: TWmaPackets;
  F, Buf: TBytes;
  R: TWmaReader;
  K, Total, Got, Tried: Integer;
  Starts: TBooleanDynArray;
begin
  P := Take(Fixture(WMA_A_B64));
  Starts := StartPackets(P);
  Buf := nil;
  SetLength(Buf, 65536);
  { packet K left out, packets without sound behind packet K + 1 - one the
    reader cannot begin at, so it goes on to them }
  Tried := 0;
  for K := 1 to High(P.Data) - 2 do
  begin
    if Starts[K + 1] then
      Continue;
    Inc(Tried);
    F := Mux(P, K, K + 1, EMPTY);
    R := TWmaReader.CreateOnStream(StreamOf(F));
    try
      Total := 0;
      repeat
        Got := R.ReadData(@Buf[0], Length(Buf));
        Inc(Total, Got);
      until Got <= 0;
      AssertEquals(Format('K = %d: the length', [K]), WMA_A_FRAMES * 4, Total);
      AssertTrue(Format('K = %d: %d packets read of %d', [K, R.PacketsRead, Length(P.Data) + EMPTY]),
        R.PacketsRead < 8 * (Length(P.Data) + EMPTY));
    finally
      R.Free;
    end;
  end;
  AssertTrue('a packet the reader cannot begin at was behind a gap', Tried > 0);
end;

{ The last packet's time says the music lasts days: the length is still that
  of the music }
procedure TTestWma.ADamagedTimeNearTheEndDoesNotLengthenTheTrack;
var
  P: TWmaPackets;
  R: TWmaReader;
  Plain, Got: TBytes;
  Damaged: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  P.Times[High(P.Times)] := $FFFF0000;
  R := TWmaReader.CreateOnStream(StreamOf(Mux(P)));
  try
    AssertTrue('a length of the music: ' + IntToStr(R.TotalFrames), R.TotalFrames <= WMA_A_FRAMES + 44100);
  finally
    R.Free;
  end;
  Got := ReadAll(Mux(P), Damaged);
  AssertTrue('what is there is the music', Length(Got) >= 60000 * 4);
  AssertTrue(CompareMem(@Plain[0], @Got[0], 60000 * 4));
  { also when the header says nothing of the length }
  P.Duration100ns := 0;
  R := TWmaReader.CreateOnStream(StreamOf(Mux(P)));
  try
    AssertTrue('without the header: ' + IntToStr(R.TotalFrames), R.TotalFrames < Int64(WMA_A_FRAMES) * 1000);
  finally
    R.Free;
  end;
end;

procedure TTestWma.ASampleRateBeyondAnyRealOneIsRefusedByName;
var
  M: TAsfMaker;
  B: TBytes;
  S: string;
begin
  M := TAsfMaker.Create(600);
  try
    M.FormatTag := ASF_TAG_WMA_LOSSLESS;
    M.SampleRate := 2000000;
    M.Bits := 16;
    B := nil;
    SetLength(B, 18);
    B[0] := 16;
    M.Extra := B;
    B := nil;
    SetLength(B, 100);
    M.Single(1, 0, 0, 100, 0, B);
    S := Refused(M.Finish);
  finally
    M.Free;
  end;
  AssertTrue('refused with its rate: ' + S, Pos('2000000 Hz', S) > 0);
end;

{ A wrong time of the first packet does not move the music behind it }
procedure TTestWma.ADamagedTimeOfTheFirstPacketMovesNothing;
var
  P: TWmaPackets;
  Got: TBytes;
  Damaged: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  P.Times[0] := 4000000000;
  Got := ReadAll(Mux(P), Damaged);
  AssertEquals('every sample', IntToHex(WMA_A_HASH, 16), IntToHex(Fnv(Got), 16));
  AssertEquals(0, Damaged);
end;

{ After a lost packet, the packet the reader would begin at says a time far
  ahead: it is not believed, and the music behind it plays }
procedure TTestWma.ARecoveryDoesNotBelieveATimeThatJumpsForward;
var
  P, Q: TWmaPackets;
  Plain, Got: TBytes;
  Damaged, K, J, L, Tail, Tried: Integer;
  Starts: TBooleanDynArray;
  Later: Boolean;
begin
  P := Take(Fixture(WMA_A_B64));
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  Starts := StartPackets(P);
  Tail := 4096;
  Tried := 0;
  { K: a packet to begin at, with another behind it; the packet in front of
    it is left out, so the reader begins again there }
  for K := 1 to High(P.Data) - 1 do
  begin
    Later := False;
    for L := K + 1 to High(P.Data) - 1 do
      if Starts[L] then
        Later := True;
    if not (Starts[K] and Later) then
      Continue;
    Inc(Tried);
    { far beyond the end, and a little ahead - still inside the music }
    for J := 0 to 1 do
    begin
      Q := P;
      Q.Times := Copy(P.Times);
      if J = 0 then
        Q.Times[K] := Q.Times[K] + 1000000
      else
        Q.Times[K] := Q.Times[K] + 600;
      Got := ReadAll(Mux(Q, K - 1), Damaged);
      AssertEquals(Format('K = %d, %d: the length', [K, J]), Length(Plain), Length(Got));
      AssertTrue(Format('K = %d, %d: the end of the music is there', [K, J]),
        CompareMem(@Plain[(WMA_A_FRAMES - Tail) * 4], @Got[(WMA_A_FRAMES - Tail) * 4], Tail * 4));
      CheckMusicOrSilence(Format('K = %d, %d', [K, J]), Plain, Got, 4, 0);
    end;
  end;
  AssertTrue('a packet to begin at with another behind it', Tried > 0);
end;

{ No packet in reach in front of a seek's target can be begun at: the reader
  begins behind the target instead of decoding from the start of the file }
procedure TTestWma.ASeekWithNoStartInReachDoesNotDecodeFromTheStart;
var
  Plain, Got, Buf: TBytes;
  R: TWmaReader;
  Damaged, K, T, N, Total: Integer;
  Before, Used, Packets: Int64;
begin
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  Packets := Length(Take(Fixture(WMA_A_B64)).Data);
  Buf := nil;
  SetLength(Buf, 65536);
  R := TWmaReader.CreateOnStream(StreamOf(Fixture(WMA_A_B64)));
  try
    R.SyncReach := 1;
    for K := 1 to 9 do
    begin
      T := WMA_A_FRAMES * (40 + 5 * K) div 100;
      Before := R.PacketsDecoded;
      R.SeekFrame(T);
      Got := nil;
      SetLength(Got, (WMA_A_FRAMES - T) * 4);
      Total := 0;
      repeat
        N := R.ReadData(@Got[Total], Min(Length(Buf), Length(Got) - Total));
        Inc(Total, Max(N, 0));
      until (N <= 0) or (Total >= Length(Got));
      Used := R.PacketsDecoded - Before;
      AssertEquals(Format('target %d: to the end', [T]), Length(Got), Total);
      { the packets from the target's on, and one more: never those in front }
      AssertTrue(Format('target %d: %d packets decoded of %d', [T, Used, Packets]),
        Used <= Packets - (Int64(T) * Packets) div WMA_A_FRAMES + 2);
      CheckMusicOrSilence(Format('target %d', [T]), Copy(Plain, T * 4, Length(Got)), Got, 4, 0);
    end;
  finally
    R.Free;
  end;
end;

{ A packet left out: what comes out is the music or silence - never frames
  decoded on filters of the part before the gap }
procedure TTestWma.AMissingPacketGivesOnlyMusicOrSilence;
const
  NAMES: array[0..3] of Char = ('A', 'B', 'C', 'D');
var
  P: TWmaPackets;
  F, Plain, Got: TBytes;
  Damaged, W, K, FrameBytes: Integer;
begin
  for W := 0 to 3 do
  begin
    case W of
      0: F := Fixture(WMA_A_B64);
      1: F := Fixture(WMA_B_B64);
      2: F := Fixture(WMA_C_B64);
    else
      F := Fixture(WMA_D_B64);
    end;
    P := Take(F);
    Plain := ReadAll(F, Damaged);
    FrameBytes := P.Audio.Channels * (P.Audio.BitsPerSample div 8);
    for K := 1 to High(P.Data) - 1 do
    begin
      Got := ReadAll(Mux(P, K), Damaged);
      { where nothing behind the gap can be counted from, the header gives
        the length, to the millisecond }
      AssertTrue(Format('%s, packet %d left out: the length %d of %d', [NAMES[W], K, Length(Got), Length(Plain)]),
        Abs(Length(Got) - Length(Plain)) <= Integer(P.Audio.SampleRate div 100) * FrameBytes);
      CheckMusicOrSilence(Format('%s, packet %d left out', [NAMES[W], K]), Plain, Got, FrameBytes, 0);
    end;
  end;
end;

{ A packet whose sound belongs elsewhere, in a file whose packets follow each
  other without a gap: only the decoder can see it (the number it gives its
  packets jumps). Nothing decoded on the filters of the packet before comes
  out - the music or silence only }
procedure TTestWma.APacketInTheWrongPlaceGivesOnlyMusicOrSilence;
var
  P, Q: TWmaPackets;
  Plain, Got: TBytes;
  Damaged, K: Integer;
begin
  P := Take(Fixture(WMA_A_B64));
  Plain := ReadAll(Fixture(WMA_A_B64), Damaged);
  for K := 1 to High(P.Data) - 2 do
  begin
    Q := P;
    Q.Data := Copy(P.Data);
    Q.Data[K] := Copy(P.Data[K + 1]);
    Got := ReadAll(Mux(Q), Damaged);
    AssertEquals(Format('packet %d: the length', [K]), Length(Plain), Length(Got));
    CheckMusicOrSilence(Format('packet %d', [K]), Plain, Got, 4, 0);
  end;
end;

{ A start tile that cannot be read (here: arithmetic coding, found by turning
  each bit of a start packet) leaves the decoder waiting for the next start,
  so no later frame is decoded on the filters it cleared }
procedure TTestWma.AStartTileThatFailsLeavesTheDecoderWaiting;
var
  P: TWmaPackets;
  D: TWmaLosslessDecoder;
  S, K, N, Hits: Integer;
  Bad: TBytes;
  Map: TBooleanDynArray;

  procedure Run(const AData: TBytes);
  begin
    D.Feed(@AData[0], Length(AData));
    while D.NextFrame(N) do
      ;
  end;


begin
  P := Take(Fixture(WMA_A_B64));
  Map := StartPackets(P);
  { a packet that can be begun at, with one behind it that cannot }
  S := -1;
  for K := 0 to High(P.Data) - 3 do
    if Map[K] and not Map[K + 1] then
    begin
      S := K;
      Break;
    end;
  AssertTrue('a start packet followed by one that is none', S >= 0);
  Hits := 0;
  for K := 0 to Min(Length(P.Data[S]) * 8, 6000) - 1 do
  begin
    Bad := Copy(P.Data[S]);
    Bad[K shr 3] := Bad[K shr 3] xor (1 shl (K and 7));
    D := TWmaLosslessDecoder.Create(P.Audio.Channels, P.Audio.SampleRate, P.Audio.BitsPerSample,
      P.Audio.BlockAlign, P.Audio.Extra);
    try
      D.Reset;
      Run(Bad);
      Run(P.Data[S + 1]);
      if D.LastError = 'arithmetic coding' then
      begin
        Inc(Hits);
        Run(P.Data[S + 2]);
        AssertTrue(Format('bit %d: the decoder waits for a start again', [K]), D.Waiting);
      end;
    finally
      D.Free;
    end;
  end;
  AssertTrue('a start tile was made to fail', Hits > 0);
end;

initialization
  RegisterTest(TTestWma);

end.
