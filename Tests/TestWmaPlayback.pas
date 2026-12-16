{ =============================================================================
  AulumicNS tests - TestWmaPlayback
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  WMA Lossless in the program: the names and lists that know a .wma file, the
  source the factory makes for it, what its tags say, and the play thread,
  which must hand out the samples of a WAV file with the same sound - six
  channels as the same stereo mix.
  =============================================================================}
unit TestWmaPlayback;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestWmaInProgram = class(TTestCase)
  published
    procedure AWmaFileIsAMusicFile;
    procedure TheFactoryMakesItsSource;
    procedure AFileOfAnotherKindIsRefusedByName;
    procedure TheTagsSayLengthRateAndBitDepth;
  end;

  TTestPlaybackWma = class(TPlaybackTestBase)
  private
    function Decoded(const AFile: string; out AChannels, ABits, ARate: Integer): TBytes;
    procedure CheckPlaysAsItsWav(AWhich: Char; AChannels, ABits, ARate: Integer);
  published
    procedure PlaysTheSamplesOfAWavFile;
    procedure TwentyFourBitPlaysTheSamplesOfAWavFile;
    procedure SixChannelsAreMixedAsAWavFileOfTheSameChannels;
  end;

implementation

uses
  uAudioUtils, uAppConsts, uAppStrings, ALAudioTypes, ALAsf, ALReaderWma, ALReaders, ALSourceFactory,
  ALMetadata, TestHelpers, TestAsf, TestWma;

{ ---- TTestWmaInProgram ---- }

procedure TTestWmaInProgram.AWmaFileIsAMusicFile;
begin
  AssertTrue(IsValidMusicFile('C:\Music\a.wma'));
  AssertTrue(IsValidMusicFile('C:\Music\A.WMA'));
  AssertTrue(IsWmaFile('a.Wma'));
  AssertFalse(IsWmaFile('a.wma.txt'));
  AssertFalse('only the lossless kind is played', IsLossyFile('a.wma'));
  AssertEquals('WMA', FormatNameOf('a.wma'));
  AssertTrue('the scanner lists it', Pos('.wma,', FILE_VALID_EXTS) > 0);
  AssertTrue('the file dialog shows it', Pos('*.wma;', DIALOG_FILTER_AUDIO_FILES) > 0);
end;

procedure TTestWmaInProgram.TheFactoryMakesItsSource;
var
  Dir: string;
  S: TAudioSource;
  C: TPlayThreadConfig;
  InRate, OutRate, Bits, Frames: Integer;
  Makeup: Double;
begin
  Dir := CreateTestDir;
  try
    WriteFileBytes(Dir + 'a.wma', WmaFixtureNamed('A', Frames));
    AssertTrue(WmaHoldsLossless(Dir + 'a.wma'));
    AssertFalse('a file that is not there', WmaHoldsLossless(Dir + 'none.wma'));
    S := CreatePcmFileSource(Dir + 'a.wma');
    try
      AssertTrue('the source of a WMA file', S is TWmaSource);
      AssertEquals(44100, Integer(S.GetSampleRate));
      AssertEquals(2, Integer(S.GetChannels));
      AssertEquals(16, Integer(S.GetBitsPerSample));
      AssertEquals('as long as its samples', Frames / 44100, S.GetDuration, 1e-9);
      AssertEquals(0, TWmaSource(S).DamagedFrames);
    finally
      S.Free;
    end;
    WriteFileBytes(Dir + 'six.wma', WmaFixtureNamed('C', Frames));
    S := CreatePcmFileSource(Dir + 'six.wma');
    try
      AssertEquals(6, Integer(S.GetChannels));
      AssertEquals(24, Integer(S.GetBitsPerSample));
      AssertEquals('the stream names its speakers', 6, Length(S.ChannelRoles));
      AssertTrue('the centre third, the bass channel fourth',
        (S.ChannelRoles[2] = chCentre) and (S.ChannelRoles[3] = chLfe));
    finally
      S.Free;
    end;
    C := Default(TPlayThreadConfig);
    S := CreateSourceFor(C, 0, nil, Dir + 'six.wma', InRate, OutRate);
    try
      AssertEquals('the chain is stereo', 2, Integer(S.GetChannels));
      AssertEquals('mixed from six channels', 6, DownmixOf(S, Bits, Makeup));
      AssertEquals(48000, InRate);
    finally
      S.Free;
    end;
  finally
    RemoveTestDir(Dir);
  end;
end;

procedure TTestWmaInProgram.AFileOfAnotherKindIsRefusedByName;
var
  Dir, Said: string;
  M: TAsfMaker;
  B: TBytes;
  S: TAudioSource;
begin
  Dir := CreateTestDir;
  try
    M := TAsfMaker.Create(600);
    try
      M.FormatTag := ASF_TAG_WMA2;
      B := nil;
      SetLength(B, 10);
      M.Extra := B;
      B := nil;
      SetLength(B, 100);
      M.Single(1, 0, 0, 100, 0, B);
      WriteFileBytes(Dir + 'lossy.wma', M.Finish);
    finally
      M.Free;
    end;
    AssertFalse(WmaHoldsLossless(Dir + 'lossy.wma'));
    Said := '';
    S := nil;
    try
      S := CreatePcmFileSource(Dir + 'lossy.wma');
    except
      on E: Exception do
        Said := E.Message;
    end;
    S.Free;
    AssertTrue('refused, with what it holds: ' + Said, (Pos('WMA', Said) > 0) and (Pos('not WMA Lossless', Said) > 0));
    // the library still lists it, with what its header says
    AssertEquals('no bit depth for a lossy file', 0, ReadTrackMetadata(Dir + 'lossy.wma', False).BitDepth);
  finally
    RemoveTestDir(Dir);
  end;
end;

procedure TTestWmaInProgram.TheTagsSayLengthRateAndBitDepth;
var
  Dir: string;
  M: TAudioMetadata;
  Frames: Integer;
begin
  Dir := CreateTestDir;
  try
    WriteFileBytes(Dir + 'a.wma', WmaFixtureNamed('A', Frames));
    M := ReadTrackMetadata(Dir + 'a.wma', False);
    AssertEquals(44100, M.SampleRate);
    AssertEquals(2, M.Channels);
    AssertEquals(16, M.BitDepth);
    AssertEquals('two seconds', '0:02', M.DurationStr);
    AssertEquals('no bit rate is shown for a lossless file', 0, M.BitrateKbps);
    WriteFileBytes(Dir + 'six.wma', WmaFixtureNamed('C', Frames));
    M := ReadTrackMetadata(Dir + 'six.wma', False);
    AssertEquals(48000, M.SampleRate);
    AssertEquals(6, M.Channels);
    AssertEquals(24, M.BitDepth);
  finally
    RemoveTestDir(Dir);
  end;
end;

{ ---- TTestPlaybackWma ---- }

function TTestPlaybackWma.Decoded(const AFile: string; out AChannels, ABits, ARate: Integer): TBytes;
var
  R: TWmaReader;
  N, Total: Integer;
begin
  Result := nil;
  R := TWmaReader.Create(AFile);
  try
    AChannels := R.Channels;
    ABits := R.BitsPerSample;
    ARate := R.SampleRate;
    SetLength(Result, R.TotalFrames * (ABits div 8) * AChannels);
    Total := 0;
    while Total < Length(Result) do
    begin
      N := R.ReadData(@Result[Total], Length(Result) - Total);
      if N <= 0 then Break;
      Inc(Total, N);
    end;
    AssertEquals('the reader gives the whole file', Length(Result), Total);
    AssertEquals(0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

{ The file and a WAV file of its samples give the device the same bytes }
procedure TTestPlaybackWma.CheckPlaysAsItsWav(AWhich: Char; AChannels, ABits, ARate: Integer);
var
  Pcm, A, B: TBytes;
  Channels, Bits, Rate, Frames, Want, I: Integer;
  Loud, Differ: Boolean;
begin
  WriteFileBytes(FDir + 'a.wma', WmaFixtureNamed(AWhich, Want));
  Pcm := Decoded(FDir + 'a.wma', Channels, Bits, Rate);
  AssertEquals(AChannels, Channels);
  AssertEquals(ABits, Bits);
  AssertEquals(ARate, Rate);
  Frames := Length(Pcm) div (Channels * (Bits div 8));
  AssertEquals('the length of the fixture', Want, Frames);
  WriteWavData(FDir + 'a.wav', Rate, Bits, Channels, Pcm);

  Play(FDir + 'a.wma');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('At the file''s rate', Rate, Integer(FRecorder.Opens(0).Rate));
  AssertEquals('Stereo goes out', 2, Integer(FRecorder.Opens(0).Channels));
  A := Copy(FRecorder.Data, 0, Length(FRecorder.Data));
  AssertTrue('All frames were played', Length(A) >= Frames * 8);
  CheckSilence('After the last frame', A, Int64(Frames) * 8, Length(A));
  Restart;
  Play(FDir + 'a.wav');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  B := FRecorder.Data;
  AssertTrue(Length(B) >= Frames * 8);
  Loud := False;
  Differ := False;
  for I := 0 to Frames * 2 - 1 do
  begin
    if PInteger(@A[I * 4])^ <> PInteger(@B[I * 4])^ then
      Fail(Format('Sample %d differs: %d and %d', [I, PInteger(@A[I * 4])^, PInteger(@B[I * 4])^]));
    if Abs(PInteger(@A[I * 4])^) > 1 shl 20 then Loud := True;
  end;
  for I := 0 to Frames - 1 do
    if PInteger(@A[I * 8])^ <> PInteger(@A[I * 8 + 4])^ then Differ := True;
  AssertTrue('The file holds sound', Loud);
  AssertTrue('Left and right are not the same signal', Differ);
end;

procedure TTestPlaybackWma.PlaysTheSamplesOfAWavFile;
begin
  CheckPlaysAsItsWav('A', 2, 16, 44100);
end;

procedure TTestPlaybackWma.TwentyFourBitPlaysTheSamplesOfAWavFile;
begin
  CheckPlaysAsItsWav('B', 2, 24, 96000);
end;

procedure TTestPlaybackWma.SixChannelsAreMixedAsAWavFileOfTheSameChannels;
begin
  CheckPlaysAsItsWav('C', 6, 24, 48000);
end;

initialization
  RegisterTest(TTestWmaInProgram);
  RegisterTest(TTestPlaybackWma);

end.
