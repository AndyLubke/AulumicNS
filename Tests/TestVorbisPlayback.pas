{ =============================================================================
  AulumicNS tests - TestVorbisPlayback
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Ogg Vorbis in the program: the names and lists that make a file a music
  file, what its channels are, and the play thread - it plays the samples the
  reader hands out, mixes more than two channels as a WAV file of the same
  channels is mixed, and refuses an Ogg file that holds neither Vorbis nor Opus by
  name. Nothing is played on a device.
  =============================================================================}
unit TestVorbisPlayback;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestVorbisInProgram = class(TTestCase)
  published
    procedure AnOggFileIsAMusicFile;
    procedure TheChannelsAreInTheOrderOfTheFormat;
    procedure TheFactoryMakesItsSourceAndTheMix;
  end;

  TTestPlaybackVorbis = class(TPlaybackTestBase)
  private
    function Fixture(const AB64: string): TBytes;
    { the samples of AFile as the reader gives them: 24 bit, interleaved }
    function Decoded(const AFile: string; out AChannels, ARate: Integer): TBytes;
  published
    procedure PlaysTheSamplesOfTheReader;
    procedure SixChannelsAreMixedAsAWavFileOfTheSameChannels;
    procedure AnOggFileThatHoldsSomethingElseIsRefusedByName;
  end;

implementation

uses
  base64, uAudioUtils, uAppConsts, uAppStrings, ALAudioTypes, ALReaders, ALReaderVorbis, ALSourceFactory, ALAudioThread,
  TestHelpers, TestOgg;

{$I VorbisFixtures.inc}

{ ---- TTestVorbisInProgram ---- }

procedure TTestVorbisInProgram.AnOggFileIsAMusicFile;
begin
  AssertTrue(IsValidMusicFile('C:\Music\a.ogg'));
  AssertTrue(IsValidMusicFile('C:\Music\A.OGA'));
  AssertTrue(IsOggFile('a.Ogg'));
  AssertFalse(IsOggFile('a.ogg.txt'));
  AssertTrue('a lossy format', IsLossyFile('a.oga'));
  AssertEquals('OGG', FormatNameOf('a.ogg'));
  AssertEquals('OGG', FormatNameOf('a.oga'));
  AssertTrue('the scanner lists it', Pos('.ogg,', FILE_VALID_EXTS) > 0);
  AssertTrue(Pos('.oga,', FILE_VALID_EXTS) > 0);
  AssertTrue('the file dialog shows it', Pos('*.ogg;*.oga;', DIALOG_FILTER_AUDIO_FILES) > 0);
  AssertFalse(IsValidMusicFile('a.spx'));
end;

procedure TTestVorbisInProgram.TheChannelsAreInTheOrderOfTheFormat;
var
  R: TChannelRoles;
begin
  AssertTrue('one channel: the count says it', VorbisChannelRoles(1) = nil);
  AssertTrue('two channels: the count says it', VorbisChannelRoles(2) = nil);
  AssertTrue('nine channels have no order', VorbisChannelRoles(9) = nil);
  R := VorbisChannelRoles(3);
  AssertEquals(3, Length(R));
  AssertTrue('left, centre, right', (R[0] = chLeft) and (R[1] = chCentre) and (R[2] = chRight));
  R := VorbisChannelRoles(4);
  AssertTrue('front and rear pairs', (R[0] = chLeft) and (R[1] = chRight) and (R[2] = chSurroundLeft) and
    (R[3] = chSurroundRight));
  R := VorbisChannelRoles(5);
  AssertTrue((R[0] = chLeft) and (R[1] = chCentre) and (R[2] = chRight) and (R[3] = chSurroundLeft) and
    (R[4] = chSurroundRight));
  R := VorbisChannelRoles(6);
  AssertEquals(6, Length(R));
  AssertTrue('5.1: the bass channel last', (R[0] = chLeft) and (R[1] = chCentre) and (R[2] = chRight) and
    (R[3] = chSurroundLeft) and (R[4] = chSurroundRight) and (R[5] = chLfe));
  R := VorbisChannelRoles(7);
  AssertTrue('6.1: the rear centre before the bass channel', (R[1] = chCentre) and (R[5] = chRear) and (R[6] = chLfe));
  R := VorbisChannelRoles(8);
  AssertEquals(8, Length(R));
  AssertTrue('7.1', (R[0] = chLeft) and (R[1] = chCentre) and (R[2] = chRight) and (R[3] = chSurroundLeft) and
    (R[4] = chSurroundRight) and (R[5] = chSurroundLeft) and (R[6] = chSurroundRight) and (R[7] = chLfe));
end;

procedure TTestVorbisInProgram.TheFactoryMakesItsSourceAndTheMix;
var
  Dir: string;
  S: TAudioSource;
  C: TPlayThreadConfig;
  B: TBytes;
  T: RawByteString;
  InRate, OutRate, Bits: Integer;
  Makeup: Double;
begin
  Dir := CreateTestDir;
  try
    T := DecodeStringBase64(VORBIS_C_B64);
    B := nil;
    SetLength(B, Length(T));
    Move(T[1], B[0], Length(T));
    WriteFileBytes(Dir + 'six.oga', B);
    S := CreatePcmFileSource(Dir + 'six.oga');
    try
      AssertTrue('the source of a Vorbis file', S is TVorbisSource);
      AssertEquals(6, Integer(S.GetChannels));
      AssertEquals(24, Integer(S.GetBitsPerSample));
      AssertEquals(6, Length(S.ChannelRoles));
      AssertEquals('as long as the pages say', VORBIS_C_FRAMES / 44100, S.GetDuration, 1e-9);
    finally
      S.Free;
    end;
    C := Default(TPlayThreadConfig);
    S := CreateSourceFor(C, 0, nil, Dir + 'six.oga', InRate, OutRate);
    try
      AssertEquals('the chain is stereo', 2, Integer(S.GetChannels));
      AssertEquals('mixed from six channels', 6, DownmixOf(S, Bits, Makeup));
      AssertEquals(44100, InRate);
    finally
      S.Free;
    end;
  finally
    RemoveTestDir(Dir);
  end;
end;

{ ---- TTestPlaybackVorbis ---- }

function TTestPlaybackVorbis.Fixture(const AB64: string): TBytes;
var
  S: RawByteString;
begin
  S := DecodeStringBase64(AB64);
  Result := nil;
  SetLength(Result, Length(S));
  Move(S[1], Result[0], Length(S));
end;

function TTestPlaybackVorbis.Decoded(const AFile: string; out AChannels, ARate: Integer): TBytes;
var
  R: TVorbisReader;
  N, Total: Integer;
begin
  Result := nil;
  R := TVorbisReader.Create(AFile);
  try
    AChannels := R.Channels;
    ARate := R.SampleRate;
    SetLength(Result, R.TotalFrames * 3 * AChannels);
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

procedure TTestPlaybackVorbis.PlaysTheSamplesOfTheReader;
var
  Want, D: TBytes;
  Channels, Rate, I, Samples, V: Integer;
begin
  WriteFileBytes(FDir + 'a.ogg', Fixture(VORBIS_A_B64));
  Want := Decoded(FDir + 'a.ogg', Channels, Rate);
  AssertEquals(2, Channels);
  AssertEquals(VORBIS_A_FRAMES * 6, Length(Want));

  Play(FDir + 'a.ogg');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('At the rate of the file', 44100, Integer(FRecorder.Opens(0).Rate));
  D := FRecorder.Data;
  Samples := Length(Want) div 3;
  AssertTrue('All frames were played', Length(D) >= Samples * 4);
  // the 24-bit samples padded to the 32 bits of the device
  for I := 0 to Samples - 1 do
  begin
    V := Want[I * 3] or (Want[I * 3 + 1] shl 8) or (ShortInt(Want[I * 3 + 2]) * 65536);
    if PInteger(@D[I * 4])^ <> V * 256 then
      Fail(Format('Sample %d', [I]));
  end;
  CheckSilence('After the last frame', D, Int64(Samples) * 4, Length(D));
end;

procedure TTestPlaybackVorbis.SixChannelsAreMixedAsAWavFileOfTheSameChannels;
const
  // where each channel of a WAV file (left, right, centre, bass, the two
  // surrounds) lies in a Vorbis stream (left, centre, right, the two
  // surrounds, bass)
  FROM_VORBIS: array[0..5] of Integer = (0, 2, 1, 5, 3, 4);
var
  Six, Wav, A, B: TBytes;
  Channels, Rate, Frames, F, Ch, I: Integer;
  Loud: Boolean;
begin
  WriteFileBytes(FDir + 'six.ogg', Fixture(VORBIS_C_B64));
  Six := Decoded(FDir + 'six.ogg', Channels, Rate);
  AssertEquals(6, Channels);
  Frames := Length(Six) div 18;
  AssertEquals(VORBIS_C_FRAMES, Frames);
  Wav := nil;
  SetLength(Wav, Length(Six));
  for F := 0 to Frames - 1 do
    for Ch := 0 to 5 do
      Move(Six[(F * 6 + FROM_VORBIS[Ch]) * 3], Wav[(F * 6 + Ch) * 3], 3);
  WriteWavData(FDir + 'six.wav', Rate, 24, 6, Wav);

  Play(FDir + 'six.ogg');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('Stereo goes out', 2, Integer(FRecorder.Opens(0).Channels));
  A := Copy(FRecorder.Data, 0, Frames * 8);
  AssertEquals('All frames were played', Frames * 8, Length(A));
  Restart;
  Play(FDir + 'six.wav');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  B := Copy(FRecorder.Data, 0, Frames * 8);
  AssertEquals(Length(A), Length(B));
  Loud := False;
  for I := 0 to Frames * 2 - 1 do
  begin
    if PInteger(@A[I * 4])^ <> PInteger(@B[I * 4])^ then
      Fail(Format('Sample %d of the mix differs: %d and %d', [I, PInteger(@A[I * 4])^, PInteger(@B[I * 4])^]));
    if Abs(PInteger(@A[I * 4])^) > 1 shl 20 then Loud := True;
  end;
  AssertTrue('The mix holds sound', Loud);
  // left and right of this file differ, so a swapped pair would show
  Loud := False;
  for I := 0 to Frames - 1 do
    if PInteger(@A[I * 8])^ <> PInteger(@A[I * 8 + 4])^ then Loud := True;
  AssertTrue('Left and right are not the same signal', Loud);
end;

procedure TTestPlaybackVorbis.AnOggFileThatHoldsSomethingElseIsRefusedByName;
var
  Target: TMemoryStream;
  Maker: TOggMaker;
  One, B: TBytes;
  I: Integer;
  Head: AnsiString;
begin
  Target := TMemoryStream.Create;
  Maker := TOggMaker.Create(Target, 31, 255);
  try
    Head := 'Speex   1.2.1' + StringOfChar(#0, 67);
    One := nil;
    SetLength(One, Length(Head));
    Move(Head[1], One[0], Length(Head));
    Maker.Packet(One, 0);
    Maker.Flush;
    SetLength(One, 40);
    for I := 1 to 20 do
      Maker.Packet(One, Int64(I) * 320, I = 20);
    Maker.Flush(True);
    B := nil;
    SetLength(B, Target.Size);
    Move(Target.Memory^, B[0], Target.Size);
  finally
    Maker.Free;
    Target.Free;
  end;
  WriteFileBytes(FDir + 'speex.ogg', B);
  Play(FDir + 'speex.ogg');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  AssertTrue('An error is reported', FThread.HasError);
  AssertTrue('It names what the file holds: ' + FThread.ErrorMessage, Pos('Speex', FThread.ErrorMessage) > 0);
  AssertEquals('Nothing was played', 0, Length(FRecorder.Data));
end;

initialization
  RegisterTest(TTestVorbisInProgram);
  RegisterTest(TTestPlaybackVorbis);

end.
