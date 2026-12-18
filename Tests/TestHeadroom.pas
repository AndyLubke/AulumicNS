unit TestHeadroom;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestHeadroom
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The automatic headroom (ALHeadroom, TPlayThread.RunGain).

  TTestHeadroomBook: the peaks learned per album and chain - only a higher
  peak counts, nonsense is refused, the file round trip, a damaged file.
  TTestHeadroomKeys: the chain part of the key (HeadroomChainKey).
  TTestHeadroomPlayback: real play threads into the memory output.
    The test signal is a sine at a quarter of the sample rate, 45 degrees off
    the samples: every sample is at 0.707 of the sine's amplitude, so a file
    whose samples stay below full scale holds a wave of up to +3 dB. The
    resampler rebuilds that wave (44.1 -> 88.2 kHz puts samples on its tops):
    without headroom it clips, with it the level comes down to just below
    full scale and nothing is clipped. The same for a gain above 1 without a
    resampler (a ReplayGain gain without a peak tag). The level is that of
    the album (the folder): a quiet track after the loud one stays down in
    the same folder and is untouched in another. A remembered peak (the book)
    gives the level from the first frame. Before the first over the samples
    are those of a run without headroom, to the bit. Playback without a gain
    stays bit-perfect.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestHeadroomBook = class(TTestCase)
  private
    FDir: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure OnlyAHigherPeakIsLearned;
    procedure NonsenseIsRefused;
    procedure SavedAndLoadedAgain;
    procedure NothingIsWrittenWithoutAChange;
    procedure ADamagedFileStartsAnEmptyBook;
    procedure TheAlbumIsFolderArtistAndAlbum;
  end;

  TTestHeadroomKeys = class(TTestCase)
  published
    procedure TheChainNamesWhatMakesThePeak;
  end;

  TTestHeadroomPlayback = class(TPlaybackTestBase)
  private
    // A 16-bit stereo WAV at 44.1 kHz: the quarter-rate sine with the
    // amplitude AAmp (of full scale; its samples are at 0.707 of it), faded
    // in and out over 100 ms. ALeadFrames > 0: that many frames first at
    // ALeadAmp, then up to AAmp within 10 ms.
    procedure WriteSine(const APath: string; AFrames: Integer; AAmp: Double;
      ALeadFrames: Integer = 0; ALeadAmp: Double = 0.0);
    // The highest sample of the frames AFrom .. ATo - 1 of 32-bit stereo
    // data, of full scale
    function  PeakIn(const AData: TBytes; AFrom, ATo: Integer): Double;
    // The samples at the positive or negative end of 32 bits
    function  RailCount(const AData: TBytes): Integer;
    // The first frame with a sample at the end of 32 bits (-1 = none)
    function  FirstRailFrame(const AData: TBytes): Integer;
  protected
    procedure TearDown; override;
  published
    procedure WithoutHeadroomTheResampledPeaksClip;
    procedure ResampledPeaksStayBelowFullScale;
    procedure TheSignalPathShowsWhatIsTakenOff;
    procedure BeforeTheFirstOverNothingChanges;
    procedure ARememberedPeakGivesTheLevelFromTheStart;
    procedure TheNextTrackOfTheAlbumKeepsTheLevel;
    procedure AnotherAlbumStartsAtItsOwnLevel;
    procedure TracksWithoutAnAlbumTagEachHaveTheirOwnLevel;
    procedure AGainAboveOneWithoutAResamplerIsHeld;
    procedure PlaybackWithoutAGainStaysBitPerfect;
    procedure AVolumeBelowThePeakNeedsNoHeadroom;
    procedure AToneBoostDoesNotClip;
    procedure AToneBoostWithoutAResamplerDoesNotClip;
    procedure AToneCutCostsNoLevel;
    procedure AToneSettingChangedWhilePlayingGlides;
    procedure WithoutTheBoostTheLevelComesBack;
    procedure AnEqualizerProfilePlaysAsItsCurve;
    procedure TheEqualizerOffOrFlatLeavesTheSamples;
    procedure AnEqualizerBoostDoesNotClip;
    procedure AnEqualizerCutCostsNoLevel;
    procedure AProfileSwitchedOffWhilePlayingMovesOut;
    procedure TheEqualizerAndTheToneControlInARow;
    procedure TheEqualizerWorksOnEachChannelAtEveryBitDepth;
    procedure BothEqualizerLoopsPlayTheSameBytes;
    procedure TheRightChannelGoesThroughBothInARowAtEveryBitDepth;
    procedure CrossfeedPlaysAtEveryBitDepth;
    procedure AProfileAtTheLimitWithCrossfeedDoesNotClip;
    procedure AMonoFileThatIsResampledGetsBothSidesFilters;
    procedure AnAbsurdProfileClipsButRaisesNothing;
    procedure ASeekEmptiesTheFiltersMemory;
    procedure AMonoFileWithoutAResamplerGetsBothSidesFilters;
  end;

implementation

uses
  Math, ALHeadroom, ALSourceFactory, ALAudioTypes, uAudioUtils, TestHelpers, AuParamEq;

const
  END_WAIT_MS = 10000;
  FULL_32     = 2147483648.0;
  LOUD        = 1.38;     // the sine's amplitude: +2.8 dB, samples at 0.976
  LOUD_SAMPLE = 0.9758;   // LOUD * sin(45 degrees)
  SECOND      = 44100;

function Sample32(const AData: TBytes; AIndex: Integer): Integer;
begin
  Result := Integer(LongWord(AData[AIndex * 4]) or (LongWord(AData[AIndex * 4 + 1]) shl 8) or
            (LongWord(AData[AIndex * 4 + 2]) shl 16) or (LongWord(AData[AIndex * 4 + 3]) shl 24));
end;

{ TTestHeadroomBook }

procedure TTestHeadroomBook.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestHeadroomBook.TearDown;
begin
  RemoveTestDir(FDir);
end;

procedure TTestHeadroomBook.OnlyAHigherPeakIsLearned;
var
  B: THeadroomBook;
begin
  B := THeadroomBook.Create('');
  try
    AssertEquals('Unknown', 0.0, B.Known('a'), 0.0);
    AssertTrue('New', B.Learn('a', 1.2));
    AssertEquals('Known', 1.2, B.Known('a'), 1e-12);
    AssertFalse('Lower: not learned', B.Learn('a', 1.1));
    AssertFalse('The same: not learned', B.Learn('a', 1.2));
    AssertEquals('Still the higher one', 1.2, B.Known('a'), 1e-12);
    AssertTrue('Higher', B.Learn('a', 1.3));
    AssertEquals('The new one', 1.3, B.Known('a'), 1e-12);
    AssertTrue('Another key', B.Learn('b', 0.4));
    AssertEquals('Two entries', 2, B.Count);
    AssertEquals('The first is untouched', 1.3, B.Known('a'), 1e-12);
    B.Clear;
    AssertEquals('Forgotten', 0, B.Count);
    AssertEquals('Unknown again', 0.0, B.Known('a'), 0.0);
  finally
    B.Free;
  end;
end;

procedure TTestHeadroomBook.NonsenseIsRefused;
var
  B: THeadroomBook;
begin
  B := THeadroomBook.Create('');
  try
    AssertFalse('No key', B.Learn('', 1.2));
    AssertFalse('Zero', B.Learn('a', 0.0));
    AssertFalse('Negative', B.Learn('a', -1.0));
    AssertFalse('NaN', B.Learn('a', NaN));
    AssertFalse('Infinite', B.Learn('a', Infinity));
    AssertFalse('Above +24 dB', B.Learn('a', HEADROOM_MAX_PEAK * 1.01));
    AssertEquals('Nothing learned', 0, B.Count);
    AssertFalse('Not changed', B.Dirty);
    AssertEquals('No key: unknown', 0.0, B.Known(''), 0.0);
  finally
    B.Free;
  end;
end;

procedure TTestHeadroomBook.SavedAndLoadedAgain;
var
  B: THeadroomBook;
  Err, LongKey: string;
begin
  LongKey := 'g:\music\' + StringOfChar('x', 300) + '|an artist|an album with ümlauts|pcm44100>352800q4p0b9130a10000';
  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    AssertTrue('A missing file is no error', B.Load(Err));
    AssertEquals('Empty', 0, B.Count);
    B.Learn('a', 1.25);
    B.Learn(LongKey, 1.0625);
    AssertTrue('Changed', B.Dirty);
    AssertTrue('Saved: ' + Err, B.Save(Err));
    AssertFalse('Not changed any more', B.Dirty);
  finally
    B.Free;
  end;
  AssertTrue('The file is there', FileExists(FDir + HEADROOM_FILE));

  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    AssertTrue('Loaded: ' + Err, B.Load(Err));
    AssertEquals('Both entries', 2, B.Count);
    AssertEquals('The first', 1.25, B.Known('a'), 0.0);
    AssertEquals('The long key', 1.0625, B.Known(LongKey), 0.0);
    AssertFalse('Loading is no change', B.Dirty);
    // and a second generation
    B.Learn('a', 1.5);
    AssertTrue('Saved again: ' + Err, B.Save(Err));
  finally
    B.Free;
  end;

  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    AssertTrue('Loaded again: ' + Err, B.Load(Err));
    AssertEquals('The higher peak', 1.5, B.Known('a'), 0.0);
  finally
    B.Free;
  end;
end;

procedure TTestHeadroomBook.NothingIsWrittenWithoutAChange;
var
  B: THeadroomBook;
  Err: string;
begin
  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    AssertTrue('Nothing to save is fine', B.Save(Err));
    AssertFalse('No file', FileExists(FDir + HEADROOM_FILE));
    B.Learn('a', 1.1);
    AssertTrue('Saved', B.Save(Err));
    AssertTrue('Deleted', SysUtils.DeleteFile(FDir + HEADROOM_FILE));
    AssertTrue('Nothing new: fine', B.Save(Err));
    AssertFalse('And not written again', FileExists(FDir + HEADROOM_FILE));
  finally
    B.Free;
  end;
end;

procedure TTestHeadroomBook.ADamagedFileStartsAnEmptyBook;
var
  B: THeadroomBook;
  Err: string;
  Raw: TBytes;
begin
  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    B.Learn('a', 1.1);
    B.Learn('b', 1.2);
    AssertTrue('Saved', B.Save(Err));
  finally
    B.Free;
  end;
  Raw := ReadFileBytes(FDir + HEADROOM_FILE);
  AssertTrue('A file with content', Length(Raw) > 24);
  Raw[Length(Raw) - 3] := Raw[Length(Raw) - 3] xor $5A;
  WriteFileBytes(FDir + HEADROOM_FILE, Raw);

  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    AssertFalse('Reported', B.Load(Err));
    AssertTrue('With a reason', Err <> '');
    AssertEquals('Empty', 0, B.Count);
    // and it works on
    AssertTrue('Learns', B.Learn('a', 1.3));
    AssertTrue('Saves over the damaged file: ' + Err, B.Save(Err));
  finally
    B.Free;
  end;

  B := THeadroomBook.Create(FDir + HEADROOM_FILE);
  try
    AssertTrue('Readable again: ' + Err, B.Load(Err));
    AssertEquals('The new entry', 1.3, B.Known('a'), 0.0);
  finally
    B.Free;
  end;
end;

procedure TTestHeadroomBook.TheAlbumIsFolderArtistAndAlbum;
begin
  AssertEquals('Folder, artist, album in lower case',
    'g:\music\artist\album|the artist|the album',
    HeadroomAlbumKey('G:\Music\Artist\Album\01 - Track.flac', ' The Artist ', 'The Album'));
  AssertEquals('Two tracks of a folder: one album',
    HeadroomAlbumKey('G:\M\A\01.flac', 'X', 'Y'), HeadroomAlbumKey('G:\M\A\02.flac', 'X', 'Y'));
  AssertTrue('CD sub folders are albums of their own',
    HeadroomAlbumKey('G:\M\A\CD1\01.flac', 'X', 'Y') <> HeadroomAlbumKey('G:\M\A\CD2\01.flac', 'X', 'Y'));
  AssertTrue('Two albums in one folder',
    HeadroomAlbumKey('G:\M\A\01.flac', 'X', 'Y') <> HeadroomAlbumKey('G:\M\A\02.flac', 'X', 'Z'));
  // no album tag: the file is its own album
  AssertEquals('Without an album tag: the file itself', 'g:\m\a\01.flac||',
    HeadroomAlbumKey('G:\M\A\01.flac', 'X', ' '));
  AssertTrue('Two loose tracks of a folder are two albums',
    HeadroomAlbumKey('G:\M\A\01.flac', '', '') <> HeadroomAlbumKey('G:\M\A\02.flac', '', ''));
  AssertEquals('0 dB', 0.0, FactorToDb(1.0), 1e-12);
  AssertEquals('-6 dB', -6.0206, FactorToDb(0.5), 1e-4);
  AssertEquals('Nonsense is 0 dB', 0.0, FactorToDb(0.0), 0.0);
end;

{ TTestHeadroomKeys }

procedure TTestHeadroomKeys.TheChainNamesWhatMakesThePeak;
var
  C, D: TPlayThreadConfig;
  K: string;
begin
  C := Default(TPlayThreadConfig);
  C.ResampleQuality   := 4;
  C.UpsamplePhase     := 0;
  C.DownsamplePhase   := 2;
  C.ResampleBandWidth := 0.913;
  C.ResampleAntiAlias := 1.0;

  AssertEquals('Not resampled: only the rate', 'pcm44100', HeadroomChainKey(C, 'a.flac', 44100, 44100));
  K := HeadroomChainKey(C, 'a.flac', 44100, 352800);
  AssertEquals('Resampled: rates and settings', 'pcm44100>352800q4p0b9130a10000', K);
  AssertEquals('Downsampling takes its own phase', 'pcm96000>48000q4p2b9130a10000',
    HeadroomChainKey(C, 'a.flac', 96000, 48000));

  D := C;
  D.UpsamplePhase := 1;
  AssertTrue('Another phase: another chain', HeadroomChainKey(D, 'a.flac', 44100, 352800) <> K);
  D := C;
  D.ResampleQuality := 3;
  AssertTrue('Another quality', HeadroomChainKey(D, 'a.flac', 44100, 352800) <> K);
  D := C;
  D.ResampleBandWidth := 0.95;
  AssertTrue('Another bandwidth', HeadroomChainKey(D, 'a.flac', 44100, 352800) <> K);
  D := C;
  D.ResampleAntiAlias := 0.5;
  AssertTrue('Another anti-aliasing', HeadroomChainKey(D, 'a.flac', 44100, 352800) <> K);
  AssertTrue('Another output rate', HeadroomChainKey(C, 'a.flac', 44100, 176400) <> K);
  // settings that change nothing before the gain
  D := C;
  D.PreampDB := -3;
  D.ReplayGainMode := 2;
  D.DsdGainDB := 6;
  D.EnableSoftClipping := True;
  AssertEquals('The gain settings are not part of it', K, HeadroomChainKey(D, 'a.flac', 44100, 352800));

  AssertEquals('DSD to PCM', 'dsd352800', HeadroomChainKey(C, 'a.dsf', 352800, 352800));
  D := C;
  D.DsdLowPassFilter := True;
  AssertEquals('With its low-pass filter', 'dsdf352800', HeadroomChainKey(D, 'a.dff', 352800, 352800));
  D := C;
  D.UseDoP := True;
  AssertEquals('DSD as DSD has no peak', 'dop', HeadroomChainKey(D, 'a.dsf', 176400, 176400));

  AssertEquals('Off: no key (and no file is read)', '',
    CalcHeadroomKey(C, 'Z:\no such folder\a.flac', 44100, 352800));
end;

{ TTestHeadroomPlayback }

procedure TTestHeadroomPlayback.TearDown;
begin
  inherited TearDown;        // the play thread first: it uses the book
  FreeAndNil(HeadroomBook);
end;

procedure TTestHeadroomPlayback.WriteSine(const APath: string; AFrames: Integer; AAmp: Double;
  ALeadFrames: Integer; ALeadAmp: Double);
const
  FADE = 4410;   // 100 ms
  RISE = 441;    // 10 ms from the lead to the full amplitude
var
  Raw: TBytes;
  N, V: Integer;
  A: Double;
begin
  Raw := nil;
  SetLength(Raw, AFrames * 4);
  for N := 0 to AFrames - 1 do
  begin
    if N < ALeadFrames then
      A := ALeadAmp
    else if N < ALeadFrames + RISE then
    begin
      if ALeadFrames > 0 then
        A := ALeadAmp + (AAmp - ALeadAmp) * ((N - ALeadFrames) / RISE)
      else
        A := AAmp;
    end
    else
      A := AAmp;
    if N < FADE then
      A := A * (N / FADE);
    if N >= AFrames - FADE then
      A := A * ((AFrames - 1 - N) / FADE);
    V := Round(A * Sin(Pi / 2 * N + Pi / 4) * 32768.0);
    if V > 32767 then V := 32767;
    if V < -32768 then V := -32768;
    Raw[N * 4]     := Byte(V and $FF);
    Raw[N * 4 + 1] := Byte((V shr 8) and $FF);
    Raw[N * 4 + 2] := Raw[N * 4];
    Raw[N * 4 + 3] := Raw[N * 4 + 1];
  end;
  ForceDirectories(ExtractFileDir(APath));
  WriteWavData(APath, 44100, 16, 2, Raw);
end;

function TTestHeadroomPlayback.PeakIn(const AData: TBytes; AFrom, ATo: Integer): Double;
var
  I: Integer;
  A: Double;
begin
  Result := 0.0;
  if ATo > Length(AData) div 8 then
    ATo := Length(AData) div 8;
  for I := AFrom * 2 to ATo * 2 - 1 do
  begin
    A := Abs(Sample32(AData, I) / FULL_32);
    if A > Result then
      Result := A;
  end;
end;

function TTestHeadroomPlayback.RailCount(const AData: TBytes): Integer;
var
  I, S: Integer;
begin
  Result := 0;
  for I := 0 to Length(AData) div 4 - 1 do
  begin
    S := Sample32(AData, I);
    if (S = High(Integer)) or (S = Low(Integer)) then
      Inc(Result);
  end;
end;

function TTestHeadroomPlayback.FirstRailFrame(const AData: TBytes): Integer;
var
  I, S: Integer;
begin
  for I := 0 to Length(AData) div 4 - 1 do
  begin
    S := Sample32(AData, I);
    if (S = High(Integer)) or (S = Low(Integer)) then
      Exit(I div 2);
  end;
  Result := -1;
end;

// The control: this file does clip when nothing is done about it
procedure TTestHeadroomPlayback.WithoutHeadroomTheResampledPeaksClip;
var
  D: TBytes;
begin
  WriteSine(FDir + 'loud.wav', SECOND, LOUD);
  FResample44To := 88200;
  Play(FDir + 'loud.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertTrue('Clipped', FThread.WasClipped);
  AssertTrue('Samples at the end of the scale', RailCount(D) > 1000);
  // the same file without the resampler does not: its samples are below
  Restart;
  FResample44To := 0;
  Play(FDir + 'loud.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  D := FRecorder.Data;
  AssertFalse('Not clipped as it is', FThread.WasClipped);
  AssertEquals('The samples of the file', LOUD_SAMPLE, PeakIn(D, 0, SECOND), 0.001);
end;

procedure TTestHeadroomPlayback.ResampledPeaksStayBelowFullScale;
var
  D: TBytes;
  Mid: Double;
begin
  WriteSine(FDir + 'loud.wav', SECOND, LOUD);
  FResample44To := 88200;
  FHeadroom     := True;
  Play(FDir + 'loud.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertFalse('Not clipped', FThread.WasClipped);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  AssertTrue(Format('Never above the ceiling (%.5f)', [PeakIn(D, 0, MaxInt)]),
    PeakIn(D, 0, MaxInt) <= HEADROOM_CEILING + 1e-6);
  // and no lower than needed: the tops of the wave are at the ceiling
  Mid := PeakIn(D, 40000, 70000);
  AssertTrue(Format('The tops are at the ceiling (%.5f)', [Mid]),
    (Mid > HEADROOM_CEILING * 0.995) and (Mid <= HEADROOM_CEILING + 1e-6));
end;

procedure TTestHeadroomPlayback.TheSignalPathShowsWhatIsTakenOff;
var
  Info: TSignalInfo;
  Expected: Double;
begin
  WriteSine(FDir + 'loud.wav', SECOND, LOUD);
  FResample44To := 88200;
  FHeadroom     := True;
  FRecorder.HoldAfterBuffers(10);     // half a second: the full level was there
  Play(FDir + 'loud.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  Info := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  AssertTrue('Switched on', Info.HeadroomOn);
  Expected := 20 * Log10(HEADROOM_CEILING / LOUD);    // -2.8 dB
  AssertEquals('What the headroom takes off', Expected, Info.HeadroomDB, 0.05);
end;

// A quiet lead of 0.62 s, then the loud wave: up to 10 ms before the first
// over the output is that of a run without headroom, to the bit
procedure TTestHeadroomPlayback.BeforeTheFirstOverNothingChanges;
const
  LEAD = 27342;
var
  Plain, D: TBytes;
  FirstOver, Same, I: Integer;
begin
  WriteSine(FDir + 'lead.wav', SECOND, LOUD, LEAD, 0.3);
  FResample44To := 88200;
  Play(FDir + 'lead.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  Plain := FRecorder.Data;
  FirstOver := FirstRailFrame(Plain);
  AssertTrue('The plain run clips after the lead', FirstOver > 2 * LEAD);

  Restart;
  FHeadroom := True;
  Play(FDir + 'lead.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('As long as the plain run', Length(Plain), Length(D));
  AssertFalse('Not clipped', FThread.WasClipped);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));

  // 10 ms are 882 frames; the glide may begin that long before the over
  Same := FirstOver - 1000;
  for I := 0 to Same * 2 - 1 do
    if Sample32(D, I) <> Sample32(Plain, I) then
      Fail(Format('Frame %d differs from the plain run (the first over is at frame %d)',
        [I div 2, FirstOver]));
  AssertEquals('The lead at its level', 0.3, PeakIn(D, 20000, 50000), 0.003);
  // from the over on it is lower, and it never comes back up
  AssertTrue('Lower at the over', Abs(Sample32(D, FirstOver * 2)) < Abs(Sample32(Plain, FirstOver * 2)));
  AssertTrue('The tops are at the ceiling',
    PeakIn(D, 70000, 80000) > HEADROOM_CEILING * 0.995);
end;

procedure TTestHeadroomPlayback.ARememberedPeakGivesTheLevelFromTheStart;
var
  Run1, Run2: TBytes;
  Early1, Early2: Double;
begin
  HeadroomBook := THeadroomBook.Create('');
  WriteSine(FDir + 'loud.wav', SECOND, LOUD);
  FResample44To := 88200;
  FHeadroom     := True;
  Play(FDir + 'loud.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  Run1 := FRecorder.Data;
  AssertEquals('One album learned', 1, HeadroomBook.Count);
  AssertTrue('The book has changed', HeadroomBook.Dirty);

  Restart;
  Play(FDir + 'loud.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  Run2 := FRecorder.Data;
  AssertEquals('Still one album', 1, HeadroomBook.Count);
  AssertEquals('No sample at the end of the scale', 0, RailCount(Run2));

  // 50 ms into the fade-in the wave is at half its level: below full scale,
  // so the first run played it as it is - the second one at the album's
  // level already
  Early1 := PeakIn(Run1, 4000, 4800);
  Early2 := PeakIn(Run2, 4000, 4800);
  AssertTrue(Format('The first run begins untouched (%.4f)', [Early1]), (Early1 > 0.55) and (Early1 < 0.80));
  AssertEquals('Both runs end at the same level', PeakIn(Run1, 40000, 70000), PeakIn(Run2, 40000, 70000), 0.002);
  AssertEquals('The second run begins at the album''s level', Early1 * HEADROOM_CEILING / LOUD, Early2, 0.01);
end;

procedure TTestHeadroomPlayback.TheNextTrackOfTheAlbumKeepsTheLevel;
var
  D: TBytes;
begin
  WriteSine(FDir + 'Album\01.wav', SECOND, LOUD);
  WriteSine(FDir + 'Album\02.wav', SECOND, 0.5);
  AddWavId3Tag(FDir + 'Album\01.wav', ['TALB', 'The Album']);
  AddWavId3Tag(FDir + 'Album\02.wav', ['TALB', 'The Album']);
  FResample44To := 88200;
  FHeadroom     := True;
  FRecorder.HoldAfterBuffers(2);
  Play(FDir + 'Album\01.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  AssertTrue('Next track queued', FThread.SetNextFile(FDir + 'Album\02.wav'));
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('Not reopened', 1, FRecorder.OpenCount);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  // the quiet track of the same album: as far down as the loud one
  AssertEquals('The quiet track keeps the album''s level', 0.5 * HEADROOM_CEILING / LOUD,
    PeakIn(D, 2 * SECOND + 30000, 2 * SECOND + 60000), 0.004);
end;

procedure TTestHeadroomPlayback.AnotherAlbumStartsAtItsOwnLevel;
var
  D: TBytes;
begin
  WriteSine(FDir + 'Album A\01.wav', SECOND, LOUD);
  WriteSine(FDir + 'Album B\01.wav', SECOND, 0.5);
  FResample44To := 88200;
  FHeadroom     := True;
  FRecorder.HoldAfterBuffers(2);
  Play(FDir + 'Album A\01.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  AssertTrue('Next track queued', FThread.SetNextFile(FDir + 'Album B\01.wav'));
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('The loud album at the ceiling', HEADROOM_CEILING, PeakIn(D, 40000, 70000), 0.005);
  // the other album has no peak above full scale: untouched
  AssertEquals('The quiet album at its own level', 0.5,
    PeakIn(D, 2 * SECOND + 30000, 2 * SECOND + 60000), 0.003);
end;

// Two tracks of one folder without an album tag are no album: the loud one
// does not take the quiet one down with it
procedure TTestHeadroomPlayback.TracksWithoutAnAlbumTagEachHaveTheirOwnLevel;
var
  D: TBytes;
begin
  WriteSine(FDir + 'Loose\01.wav', SECOND, LOUD);
  WriteSine(FDir + 'Loose\02.wav', SECOND, 0.5);
  FResample44To := 88200;
  FHeadroom     := True;
  HeadroomBook  := THeadroomBook.Create('');
  FRecorder.HoldAfterBuffers(2);
  Play(FDir + 'Loose\01.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  AssertTrue('Next track queued', FThread.SetNextFile(FDir + 'Loose\02.wav'));
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  AssertEquals('The loud track at the ceiling', HEADROOM_CEILING, PeakIn(D, 40000, 70000), 0.005);
  AssertEquals('The quiet track at its own level', 0.5,
    PeakIn(D, 2 * SECOND + 30000, 2 * SECOND + 60000), 0.003);
  AssertEquals('Each remembered on its own', 2, HeadroomBook.Count);
end;

// No resampler: integer samples are never above full scale, but a gain above
// 1 takes them there - a ReplayGain gain of +6 dB without a peak tag
procedure TTestHeadroomPlayback.AGainAboveOneWithoutAResamplerIsHeld;
var
  D: TBytes;
begin
  WriteSine(FDir + 'gain.wav', SECOND, LOUD);
  AddWavId3Tag(FDir + 'gain.wav', ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'+6.00 dB']);
  FTrackGain := True;
  Play(FDir + 'gain.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertTrue('Without headroom the gain clips', FThread.WasClipped);
  AssertTrue('Samples at the end of the scale', RailCount(FRecorder.Data) > 1000);

  Restart;
  FHeadroom := True;
  Play(FDir + 'gain.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertFalse('Not clipped', FThread.WasClipped);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  AssertEquals('The samples come up to the ceiling', HEADROOM_CEILING, PeakIn(D, 15000, 30000), 0.002);
end;

procedure TTestHeadroomPlayback.PlaybackWithoutAGainStaysBitPerfect;
const
  FRAMES = 20000;
var
  Raw, D: TBytes;
  I: Integer;
begin
  FHeadroom := True;
  WritePatternWav(FDir + 'a.wav', FRAMES);
  Play(FDir + 'a.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  CheckPattern('The pattern, untouched', FRecorder.Data, 32, 16, 0, 0, FRAMES);
  AssertTrue('Bit-perfect', FThread.IsBitPerfect);

  // samples at full scale, both ends: nothing to lower without a gain
  Restart;
  Raw := nil;
  SetLength(Raw, FRAMES * 4);
  for I := 0 to FRAMES * 2 - 1 do
    if (I div 2) mod 2 = 0 then
    begin
      Raw[I * 2]     := $FF;     // 32767
      Raw[I * 2 + 1] := $7F;
    end
    else
    begin
      Raw[I * 2]     := $00;     // -32768
      Raw[I * 2 + 1] := $80;
    end;
  WriteWavData(FDir + 'full.wav', 44100, 16, 2, Raw);
  Play(FDir + 'full.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertTrue('Bit-perfect at full scale', FThread.IsBitPerfect);
  for I := 0 to FRAMES * 2 - 1 do
    if (I div 2) mod 2 = 0 then
    begin
      if Sample32(D, I) <> 32767 shl 16 then
        Fail(Format('Sample %d is %d, not 32767 in 32 bits', [I, Sample32(D, I)]));
    end
    else if Sample32(D, I) <> Low(Integer) then
      Fail(Format('Sample %d is %d, not -32768 in 32 bits', [I, Sample32(D, I)]));
end;

// The cap is on the gain: with the volume down far enough the peak is below
// full scale anyway, and the output is that of a run without headroom
procedure TTestHeadroomPlayback.AVolumeBelowThePeakNeedsNoHeadroom;
const
  VOLUME_6DB = 707;    // a factor of 0.5 (the volume is squared)
var
  Plain, D: TBytes;
  I: Integer;
  Info: TSignalInfo;
begin
  WriteSine(FDir + 'loud.wav', SECOND, LOUD);
  FResample44To := 88200;
  Play(FDir + 'loud.wav', False, VOLUME_6DB);
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  Plain := FRecorder.Data;
  AssertFalse('The plain run does not clip at this volume', FThread.WasClipped);

  Restart;
  FHeadroom := True;
  FRecorder.HoldAfterBuffers(10);
  Play(FDir + 'loud.wav', False, VOLUME_6DB);
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  Info := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('Nothing taken off', 0.0, Info.HeadroomDB, 0.0);
  AssertEquals('As long as the plain run', Length(Plain), Length(D));
  for I := 0 to Length(D) div 4 - 1 do
    if Sample32(D, I) <> Sample32(Plain, I) then
      Fail(Format('Sample %d differs from the plain run', [I]));
end;

// The tone control works before the gain, inside the block routines. The
// play thread looks at every block behind it first, so a boost is lowered
// like any other peak: nothing clips, not even at the start.
procedure TTestHeadroomPlayback.AToneBoostDoesNotClip;
var
  Plain, D: TBytes;
begin
  // a wave below full scale also behind the resampler; 11 kHz is in the
  // treble band
  WriteSine(FDir + 'tone.wav', SECOND, 0.9);
  FResample44To := 88200;
  FTrebleDB     := 60;       // +6 dB
  Play(FDir + 'tone.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  Plain := FRecorder.Data;
  AssertTrue('The boost clips without headroom', FThread.WasClipped);
  AssertTrue('All through the track', RailCount(Plain) > 1000);

  Restart;
  HeadroomBook := THeadroomBook.Create('');
  FHeadroom    := True;
  Play(FDir + 'tone.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertFalse('Not clipped', FThread.WasClipped);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  AssertTrue(Format('Never above the ceiling (%.5f)', [PeakIn(D, 0, MaxInt)]),
    PeakIn(D, 0, MaxInt) <= HEADROOM_CEILING + 1e-6);
  AssertTrue(Format('The tops are at the ceiling (%.4f)', [PeakIn(D, 44100, 70000)]),
    PeakIn(D, 44100, 70000) > HEADROOM_CEILING * 0.995);
  // the album's own peak is what is remembered: 0.9, not the boosted one
  AssertEquals('One album in the book', 1, HeadroomBook.Count);
end;

// The same without a resampler and without a gain: integer samples below
// full scale, raised above it by the tone control alone
procedure TTestHeadroomPlayback.AToneBoostWithoutAResamplerDoesNotClip;
var
  D: TBytes;
begin
  WriteSine(FDir + 'tone.wav', SECOND, LOUD);     // samples at 0.976
  FTrebleDB := 60;
  Play(FDir + 'tone.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  AssertTrue('The boost clips without headroom', FThread.WasClipped);

  Restart;
  FHeadroom := True;
  Play(FDir + 'tone.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertFalse('Not clipped', FThread.WasClipped);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  AssertTrue(Format('The tops are at the ceiling (%.4f)', [PeakIn(D, 15000, 30000)]),
    (PeakIn(D, 15000, 30000) > HEADROOM_CEILING * 0.995) and
    (PeakIn(D, 15000, 30000) <= HEADROOM_CEILING + 1e-6));
end;

// A cut takes the peaks down: behind it the loud wave fits, so nothing is
// lowered and the output is that of a run without headroom, to the bit
// (which also shows that looking at a block leaves the filters as they were)
procedure TTestHeadroomPlayback.AToneCutCostsNoLevel;
var
  Plain, D: TBytes;
  I: Integer;
  Info: TSignalInfo;
begin
  WriteSine(FDir + 'cut.wav', SECOND, LOUD);
  FResample44To := 88200;
  FTrebleDB     := -100;     // -10 dB
  Play(FDir + 'cut.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  Plain := FRecorder.Data;
  AssertFalse('The cut wave does not clip', FThread.WasClipped);
  AssertTrue('And is well below full scale', PeakIn(Plain, 0, MaxInt) < 0.9);

  Restart;
  FHeadroom := True;
  FRecorder.HoldAfterBuffers(10);
  Play(FDir + 'cut.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  Info := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('Nothing taken off', 0.0, Info.HeadroomDB, 0.0);
  AssertEquals('As long as the plain run', Length(Plain), Length(D));
  for I := 0 to Length(D) div 4 - 1 do
    if Sample32(D, I) <> Sample32(Plain, I) then
      Fail(Format('Sample %d differs from the plain run', [I]));
end;

// The tone control switched off while the track plays (no headroom, nothing
// near full scale): the level goes from the boosted one to the plain one in
// the glide's time, through the play thread's gain stage - not in one step
procedure TTestHeadroomPlayback.AToneSettingChangedWhilePlayingGlides;
const
  WIN = 16;                 // two periods of the wave at 88.2 kHz
var
  D: TBytes;
  Tone: TToneState;
  Boosted, Plain, P: Double;
  I, First, Last, Frames: Integer;
begin
  WriteSine(FDir + 'glide.wav', 2 * SECOND, 0.4);
  FResample44To := 88200;
  FTrebleDB     := 60;
  FRecorder.HoldAfterBuffers(10);
  Play(FDir + 'glide.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  Tone := Default(TToneState);
  Tone.DirectMode := True;
  Tone.BassHz     := 100;
  Tone.MidHz      := 1000;
  Tone.TrebleHz   := 10000;
  FThread.SetToneControl(Tone);
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  Frames  := Length(D) div 8;
  Boosted := PeakIn(D, 20000, 30000);
  Plain   := PeakIn(D, 130000, 140000);
  AssertEquals('The plain wave', 0.4, Plain, 0.004);
  AssertTrue(Format('The boost was there (%.3f)', [Boosted]), Boosted > Plain * 1.3);
  // the first window below the boosted level, the first at the plain one
  First := -1;
  Last  := -1;
  I := 20000;
  while I + WIN <= Frames - 20000 do
  begin
    P := PeakIn(D, I, I + WIN);
    AssertTrue(Format('Never above the boosted level (%.4f at %d)', [P, I]), P <= Boosted * 1.002);
    if (First < 0) and (P < Boosted - (Boosted - Plain) * 0.02) then
      First := I;
    if (First >= 0) and (P < Plain + (Boosted - Plain) * 0.02) then
    begin
      Last := I;
      Break;
    end;
    Inc(I, WIN);
  end;
  AssertTrue('The level came down', (First >= 0) and (Last > First));
  // 40 ms at 88.2 kHz are 3528 frames; between 2 % and 98 % of the way the
  // eased line needs about 80 % of them
  AssertTrue(Format('In the glide''s time, not at once (%d frames)', [Last - First]),
    (Last - First > 2000) and (Last - First < 3600));
end;

// The boost is switched off while the track plays: what it needed is not
// held on to, the level comes back to the album's own
procedure TTestHeadroomPlayback.WithoutTheBoostTheLevelComesBack;
var
  D: TBytes;
  Tone: TToneState;
begin
  WriteSine(FDir + 'tone.wav', 2 * SECOND, 0.9);
  FResample44To := 88200;
  FTrebleDB     := 60;
  FHeadroom     := True;
  FRecorder.HoldAfterBuffers(10);     // half a second with the boost
  Play(FDir + 'tone.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  Tone := Default(TToneState);
  Tone.DirectMode := True;
  Tone.BassHz     := 100;
  Tone.MidHz      := 1000;
  Tone.TrebleHz   := 10000;
  FThread.SetToneControl(Tone);
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
  AssertTrue('With the boost: at the ceiling', PeakIn(D, 20000, 40000) > HEADROOM_CEILING * 0.995);
  // the wave itself is at 0.9: untouched again
  AssertEquals('Without it: the wave as it is', 0.9, PeakIn(D, 100000, 150000), 0.005);
end;

{ ---- the parametric equalizer in the play thread ---- }

// a profile of one peak at the test wave's frequency (11025 Hz)
function PeakProfile(AGainDB: Double): TEqProfile;
begin
  Result := EqFlatProfile;
  EqAdd(Result.Left, EqFilter(ekPeak, 11025, AGainDB, 2.0));
end;

// The wave comes out at the level the profile's curve gives, with and
// without a resampler, and the engine says that the equalizer works
procedure TTestHeadroomPlayback.AnEqualizerProfilePlaysAsItsCurve;
var
  D: TBytes;
  Info: TSignalInfo;
  Round: Integer;
begin
  WriteSine(FDir + 'eq.wav', SECOND, 0.4);
  for Round := 0 to 1 do
  begin
    if Round = 1 then
    begin
      Restart;
      FResample44To := 88200;
    end;
    FEqOn      := True;
    FEqProfile := PeakProfile(6.0206);            // twice the level
    FEqProfile.PreampDB := -1.9382;               // times 0.8
    FRecorder.HoldAfterBuffers(10);
    Play(FDir + 'eq.wav');
    AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
    Info := FThread.GetSignalInfo;
    FRecorder.GoOn;
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    D := FRecorder.Data;
    AssertTrue('The engine says it works', Info.EqActive);
    AssertFalse('Not bit-perfect', FThread.IsBitPerfect);
    if Round = 0 then
      // (the file's own samples lie at 0.707 of the wave's top)
      AssertEquals('Without a resampler', 0.4 * 0.7071 * 2.0 * 0.8, PeakIn(D, 15000, 30000), 0.003)
    else
      AssertEquals('Behind the resampler', 0.4 * 2.0 * 0.8, PeakIn(D, 30000, 60000), 0.004);
  end;
end;

// Switched off, or on with a profile that does nothing: the file's samples
// reach the device untouched
procedure TTestHeadroomPlayback.TheEqualizerOffOrFlatLeavesTheSamples;
const
  FRAMES = 20000;
var
  Round: Integer;
begin
  WritePatternWav(FDir + 'a.wav', FRAMES);
  for Round := 0 to 2 do
  begin
    if Round > 0 then Restart;
    FHeadroom := Round = 2;
    case Round of
      0: begin FEqOn := False; FEqProfile := PeakProfile(6.0); end;
      1: begin FEqOn := True;  FEqProfile := EqFlatProfile; end;
      2: begin FEqOn := True;  FEqProfile := PeakProfile(0.0); end;   // a peak of 0 dB
    end;
    Play(FDir + 'a.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    CheckPattern(Format('Round %d: the pattern, untouched', [Round]), FRecorder.Data, 32, 16, 0, 0, FRAMES);
    AssertTrue(Format('Round %d: bit-perfect', [Round]), FThread.IsBitPerfect);
    AssertFalse(FThread.GetSignalInfo.EqActive);
  end;
end;

// A boost that takes the loud wave over full scale: the automatic headroom
// looks at the block behind the equalizer and keeps it below, with and
// without a resampler
procedure TTestHeadroomPlayback.AnEqualizerBoostDoesNotClip;
var
  D: TBytes;
  Round: Integer;
begin
  WriteSine(FDir + 'boost.wav', SECOND, 0.9);
  for Round := 0 to 1 do
  begin
    if Round = 1 then Restart;
    if Round = 1 then FResample44To := 88200 else FResample44To := 0;
    FEqOn      := True;
    FEqProfile := PeakProfile(6.0);
    FHeadroom  := False;
    Play(FDir + 'boost.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    AssertTrue(Format('Round %d: the boost clips without headroom', [Round]), FThread.WasClipped);

    Restart;
    if Round = 1 then FResample44To := 88200 else FResample44To := 0;
    HeadroomBook.Free;
    HeadroomBook := THeadroomBook.Create('');
    FEqOn      := True;
    FEqProfile := PeakProfile(6.0);
    FHeadroom  := True;
    Play(FDir + 'boost.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    D := FRecorder.Data;
    AssertFalse(Format('Round %d: not clipped', [Round]), FThread.WasClipped);
    AssertEquals('No sample at the end of the scale', 0, RailCount(D));
    AssertTrue(Format('Round %d: never above the ceiling (%.5f)', [Round, PeakIn(D, 0, MaxInt)]),
      PeakIn(D, 0, MaxInt) <= HEADROOM_CEILING + 1e-6);
    AssertTrue(Format('Round %d: the tops are at the ceiling (%.4f)', [Round, PeakIn(D, 20000, 40000)]),
      PeakIn(D, 20000, 40000) > HEADROOM_CEILING * 0.995);
  end;
end;

// A cut takes the peaks down: nothing is lowered, and the output is that of
// a run without headroom to the bit - looking at a block behind the
// equalizer leaves its filters as they were
procedure TTestHeadroomPlayback.AnEqualizerCutCostsNoLevel;
var
  Plain, D: TBytes;
  I: Integer;
begin
  WriteSine(FDir + 'cut.wav', SECOND, LOUD);
  FResample44To := 88200;
  FEqOn      := True;
  FEqProfile := PeakProfile(-10.0);
  EqAdd(FEqProfile.Left, EqFilter(ekLowShelf, 200, 3.0));
  Play(FDir + 'cut.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  Plain := FRecorder.Data;
  AssertFalse('The cut wave does not clip', FThread.WasClipped);
  AssertTrue('And is well below full scale', PeakIn(Plain, 0, MaxInt) < 0.9);

  Restart;
  FResample44To := 88200;
  FEqOn      := True;
  FEqProfile := PeakProfile(-10.0);
  EqAdd(FEqProfile.Left, EqFilter(ekLowShelf, 200, 3.0));
  FHeadroom  := True;
  Play(FDir + 'cut.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('As long as the plain run', Length(Plain), Length(D));
  for I := 0 to Length(D) div 4 - 1 do
    if Sample32(D, I) <> Sample32(Plain, I) then
      Fail(Format('Sample %d differs from the plain run', [I]));
end;

// The equalizer switched off while the track plays: the level goes from the
// boosted one to the plain one in the move's time, not in one step
procedure TTestHeadroomPlayback.AProfileSwitchedOffWhilePlayingMovesOut;
const
  WIN = 16;
var
  D: TBytes;
  Boosted, Plain, P: Double;
  I, First, Last, Frames: Integer;
begin
  WriteSine(FDir + 'move.wav', 2 * SECOND, 0.4);
  FResample44To := 88200;
  FEqOn      := True;
  FEqProfile := PeakProfile(6.0);
  FRecorder.HoldAfterBuffers(10);
  Play(FDir + 'move.wav');
  AssertTrue('Held', FRecorder.WaitUntilHeld(5000));
  FThread.SetEqualizer(PeakProfile(6.0), False);
  FRecorder.GoOn;
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  Frames  := Length(D) div 8;
  Boosted := PeakIn(D, 20000, 30000);
  Plain   := PeakIn(D, 130000, 140000);
  AssertEquals('The plain wave', 0.4, Plain, 0.004);
  AssertEquals('The boosted wave', 0.798, Boosted, 0.008);
  First := -1;
  Last  := -1;
  I := 20000;
  while I + WIN <= Frames - 20000 do
  begin
    P := PeakIn(D, I, I + WIN);
    AssertTrue(Format('Never above the boosted level (%.4f at %d)', [P, I]), P <= Boosted * 1.002);
    if (First < 0) and (P < Boosted - (Boosted - Plain) * 0.02) then
      First := I;
    if (First >= 0) and (P < Plain + (Boosted - Plain) * 0.02) then
    begin
      Last := I;
      Break;
    end;
    Inc(I, WIN);
  end;
  AssertTrue('The level came down', (First >= 0) and (Last > First));
  // 40 ms at 88.2 kHz are 3528 frames; between 2 % and 98 % of the way the
  // eased line needs about 80 % of them
  AssertTrue(Format('In the move''s time, not at once (%d frames)', [Last - First]),
    (Last - First > 2000) and (Last - First < 3600));
  AssertFalse('And the engine says it is out', FThread.GetSignalInfo.EqActive);
end;

// Both in the chain (as for the moment one hands over to the other): each
// does its part - the engine itself does not forbid it
procedure TTestHeadroomPlayback.TheEqualizerAndTheToneControlInARow;
var
  ToneOnly, Both: Double;
begin
  WriteSine(FDir + 'both.wav', SECOND, 0.2);
  FTrebleDB := 60;                     // the wave lies in the treble band
  Play(FDir + 'both.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  ToneOnly := PeakIn(FRecorder.Data, 15000, 30000);
  AssertTrue(Format('The tone control lifts the wave (%.4f)', [ToneOnly]), ToneOnly > 0.2 * 0.7071 * 1.5);

  Restart;
  FTrebleDB  := 60;
  FEqOn      := True;
  FEqProfile := EqFlatProfile;
  FEqProfile.PreampDB := -6.0206;      // half
  Play(FDir + 'both.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  Both := PeakIn(FRecorder.Data, 15000, 30000);
  AssertEquals('The tone control''s level, halved by the equalizer', ToneOnly * 0.5, Both, ToneOnly * 0.005);
end;

// the highest sample of one channel in the frames AFrom .. ATo - 1, of full
// scale, in data of ABits bits and AChannels channels
function ChannelPeak(const AData: TBytes; ABits, AChannels, AChannel, AFrom, ATo: Integer): Double;
var
  I, Step, Pos: Integer;
  V: Int64;
begin
  Result := 0.0;
  Step := ABits div 8;
  for I := AFrom to ATo - 1 do
  begin
    Pos := (I * AChannels + AChannel) * Step;
    if Pos + Step > Length(AData) then Break;
    case ABits of
      16: V := SmallInt(AData[Pos] or (AData[Pos + 1] shl 8));
      24:
        begin
          V := AData[Pos] or (AData[Pos + 1] shl 8) or (AData[Pos + 2] shl 16);
          if (V and $800000) <> 0 then V := V - $1000000;
        end;
    else
      V := LongInt(AData[Pos] or (AData[Pos + 1] shl 8) or (AData[Pos + 2] shl 16) or (AData[Pos + 3] shl 24));
    end;
    if Abs(V) / (Int64(1) shl (ABits - 1)) > Result then
      Result := Abs(V) / (Int64(1) shl (ABits - 1));
  end;
end;

// Left twice as loud, right half as loud: each channel gets its own filters
// in every sample loop of the play thread - a device of 16, 24 and 32 bit
// without a resampler, and behind the resampler; and a file of one channel
procedure TTestHeadroomPlayback.TheEqualizerWorksOnEachChannelAtEveryBitDepth;
const
  BITS: array[0..3] of Integer = (16, 24, 32, 32);
var
  D, Raw: TBytes;
  Pass, N, V: Integer;
  Own: Double;
begin
  WriteSine(FDir + 'lr.wav', SECOND, 0.4);
  for Pass := 0 to 3 do
  begin
    Restart;
    FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
    if Pass = 3 then FResample44To := 88200;
    FEqOn      := True;
    FEqProfile := PeakProfile(6.0206);
    FEqProfile.Split := True;
    EqAdd(FEqProfile.Right, EqFilter(ekPeak, 11025, -6.0206, 2.0));
    Play(FDir + 'lr.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    D := FRecorder.Data;
    // (without a resampler the file's own samples lie at 0.707 of the wave's top)
    if Pass = 3 then Own := 0.4 else Own := 0.4 * 0.7071;
    AssertEquals(Format('Round %d: left, twice as loud', [Pass]), Own * 2.0,
      ChannelPeak(D, BITS[Pass], 2, 0, 15000, 30000), Own * 0.02);
    AssertEquals(Format('Round %d: right, half as loud', [Pass]), Own * 0.5,
      ChannelPeak(D, BITS[Pass], 2, 1, 15000, 30000), Own * 0.02);
  end;

  // one channel, behind the resampler: the left filters
  Raw := nil;
  SetLength(Raw, SECOND * 2);
  for N := 0 to SECOND - 1 do
  begin
    V := Round(0.4 * Sin(Pi / 2 * N + Pi / 4) * 32768.0 * Min(1.0, Min(N, SECOND - 1 - N) / 4410));
    Raw[N * 2]     := Byte(V and $FF);
    Raw[N * 2 + 1] := Byte((V shr 8) and $FF);
  end;
  WriteWavData(FDir + 'mono.wav', 44100, 16, 1, Raw);
  Restart;
  FResample44To := 88200;
  FEqOn      := True;
  FEqProfile := PeakProfile(6.0206);
  FEqProfile.Split := True;
  EqAdd(FEqProfile.Right, EqFilter(ekPeak, 11025, -6.0206, 2.0));
  Play(FDir + 'mono.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  N := FRecorder.Opens(FRecorder.OpenCount - 1).Format.Channels;
  AssertEquals('One channel: twice as loud', 0.8, ChannelPeak(D, 32, N, 0, 30000, 60000), 0.02);
end;

{ The play thread hands the equalizer both channels of a frame at once.
  With the two channels side by side in one register and with the Pascal
  loop, the device gets the same bytes: at 16, 24 and 32 bit and behind the
  resampler, with left and right apart (more filters on the left) and the
  tone control in front. }
procedure TTestHeadroomPlayback.BothEqualizerLoopsPlayTheSameBytes;
const
  BITS: array[0..3] of Integer = (16, 24, 32, 32);
  LOOPS: array[0..1] of string = ('pascal', 'sse2');
var
  D: array[0..1] of TBytes;
  Pass, L, I: Integer;
begin
  WriteSine(FDir + 'lr.wav', SECOND, 0.3);
  try
    for Pass := 0 to 3 do
    begin
      for L := 0 to 1 do
      begin
        SetEqSimd(LOOPS[L]);
        Restart;
        FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
        if Pass = 3 then FResample44To := 88200;
        FTrebleDB  := 30;
        FEqOn      := True;
        FEqProfile := PeakProfile(4.0);
        FEqProfile.Split := True;
        EqAdd(FEqProfile.Left, EqFilter(ekLowShelf, 200, 3, 0.7));
        EqAdd(FEqProfile.Left, EqFilter(ekPeak, 3000, -2, 1.4));
        EqAdd(FEqProfile.Right, EqFilter(ekPeak, 11025, -5, 2.0));
        Play(FDir + 'lr.wav');
        AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
        CheckNoError;
        D[L] := Copy(FRecorder.Data);
      end;
      AssertTrue(Format('Round %d: something was played', [Pass]), Length(D[0]) > 10000);
      AssertEquals(Format('Round %d: as many bytes', [Pass]), Length(D[0]), Length(D[1]));
      for I := 0 to High(D[0]) do
        if D[0][I] <> D[1][I] then
          Fail(Format('Round %d: byte %d differs', [Pass, I]));
      AssertTrue(Format('Round %d: left and right differ', [Pass]),
        Abs(ChannelPeak(D[0], BITS[Pass], 2, 0, 15000, 30000) -
            ChannelPeak(D[0], BITS[Pass], 2, 1, 15000, 30000)) > 0.02);
    end;
  finally
    SetEqSimd('auto');
  end;
end;

{ The right sample of a frame is read ahead and goes through the tone
  control and the equalizer together with the left one. A file whose right
  channel is half as loud as its left one comes out half as loud on the
  right, with the tone control and the equalizer both raising the tone:
  at 16, 24 and 32 bit and behind the resampler. }
procedure TTestHeadroomPlayback.TheRightChannelGoesThroughBothInARowAtEveryBitDepth;
const
  BITS: array[0..3] of Integer = (16, 24, 32, 32);
var
  Raw, D: TBytes;
  Pass, N, V: Integer;
  PlainL, L, R: Double;
begin
  Raw := nil;
  SetLength(Raw, SECOND * 4);
  for N := 0 to SECOND - 1 do
  begin
    V := Round(0.2 * Sin(Pi / 2 * N + Pi / 4) * 32768.0 * Min(1.0, Min(N, SECOND - 1 - N) / 4410));
    Raw[N * 4]     := Byte(V and $FF);
    Raw[N * 4 + 1] := Byte((V shr 8) and $FF);
    V := V div 2;
    Raw[N * 4 + 2] := Byte(V and $FF);
    Raw[N * 4 + 3] := Byte((V shr 8) and $FF);
  end;
  WriteWavData(FDir + 'half.wav', 44100, 16, 2, Raw);
  for Pass := 0 to 3 do
  begin
    Restart;
    FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
    if Pass = 3 then FResample44To := 88200;
    FTrebleDB := 0;
    FEqOn     := False;
    Play(FDir + 'half.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    PlainL := ChannelPeak(FRecorder.Data, BITS[Pass], 2, 0, 15000, 30000);

    Restart;
    FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
    if Pass = 3 then FResample44To := 88200;
    FTrebleDB  := 60;
    FEqOn      := True;
    FEqProfile := PeakProfile(6.0206);
    Play(FDir + 'half.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    D := FRecorder.Data;
    L := ChannelPeak(D, BITS[Pass], 2, 0, 15000, 30000);
    R := ChannelPeak(D, BITS[Pass], 2, 1, 15000, 30000);
    AssertTrue(Format('Round %d: both raise the left (%.4f from %.4f)', [Pass, L, PlainL]), L > PlainL * 2.5);
    AssertEquals(Format('Round %d: the right is half the left', [Pass]), L / 2, R, L * 0.01);
  end;
end;

{ A tone on the left channel only, a profile with crossfeed and nothing
  else: the right channel gets the crossed part and the left keeps the
  rest, at the levels of the design, whatever the device's bit depth and
  with a resampler in front. Without the crossfeed the right stays silent;
  a file of one channel comes out with both channels as they went in. }
procedure TTestHeadroomPlayback.CrossfeedPlaysAtEveryBitDepth;
const
  BITS: array[0..3] of Integer = (16, 24, 32, 32);
  HZ = 441;
  AMP = 0.4;
var
  Raw, D: TBytes;
  Pass, N, V, Rate: Integer;
  L, R, WantL, WantR: Double;
begin
  Raw := nil;
  SetLength(Raw, SECOND * 4);
  for N := 0 to SECOND - 1 do
  begin
    V := Round(AMP * Sin(2.0 * Pi * HZ * N / 44100) * 32767.0 * Min(1.0, Min(N, SECOND - 1 - N) / 4410));
    Raw[N * 4]     := Byte(V and $FF);
    Raw[N * 4 + 1] := Byte((V shr 8) and $FF);
    Raw[N * 4 + 2] := 0;
    Raw[N * 4 + 3] := 0;
  end;
  WriteWavData(FDir + 'left.wav', 44100, 16, 2, Raw);
  for Pass := 0 to 3 do
  begin
    Restart;
    FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
    Rate := 44100;
    if Pass = 3 then
    begin
      FResample44To := 88200;
      Rate := 88200;
    end;
    FEqOn := True;
    FEqProfile := EqFlatProfile;
    Play(FDir + 'left.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    D := FRecorder.Data;
    AssertEquals(Format('Round %d, no crossfeed: the left as it is', [Pass]), AMP,
      ChannelPeak(D, BITS[Pass], 2, 0, 15000, 30000), AMP * 0.01);
    AssertEquals(Format('Round %d, no crossfeed: the right is silent', [Pass]), 0.0,
      ChannelPeak(D, BITS[Pass], 2, 1, 15000, 30000), 0.0001);

    Restart;
    FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
    if Pass = 3 then FResample44To := 88200;
    FEqOn := True;
    FEqProfile := EqFlatProfile;
    FEqProfile.Crossfeed := EQ_XFEED_STRONG;
    Play(FDir + 'left.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    D := FRecorder.Data;
    L := ChannelPeak(D, BITS[Pass], 2, 0, 15000, 30000);
    R := ChannelPeak(D, BITS[Pass], 2, 1, 15000, 30000);
    WantL := AMP * Power(10.0, EqCrossfeedDB(EQ_XFEED_STRONG, Rate, HZ, False) / 20.0);
    WantR := AMP * Power(10.0, EqCrossfeedDB(EQ_XFEED_STRONG, Rate, HZ, True) / 20.0);
    AssertEquals(Format('Round %d: what crosses to the right', [Pass]), WantR, R, WantR * 0.02);
    AssertEquals(Format('Round %d: what the left keeps', [Pass]), WantL, L, WantL * 0.02);
    AssertTrue('Something crosses', R > AMP * 0.2);
  end;
end;

{ A profile at the boost limit with Strong crossfeed, made ready as the
  playback manager does (EqSanitize): +24 dB for everything below a few kHz
  (a low shelf high up). The left channel jumps between the rails at 25 Hz
  while the right one stays at the top - the case where the crossfeed adds
  the most to a peak. With the automatic headroom nothing clips. }
procedure TTestHeadroomPlayback.AProfileAtTheLimitWithCrossfeedDoesNotClip;
var
  Raw, D: TBytes;
  N, V, Half: Integer;
begin
  Raw := nil;
  SetLength(Raw, SECOND * 4);
  Half := 44100 div 50;
  for N := 0 to SECOND - 1 do
  begin
    if (N div Half) mod 2 = 0 then V := 30000 else V := -30000;
    Raw[N * 4] := Byte(V and $FF);
    Raw[N * 4 + 1] := Byte((V shr 8) and $FF);
    Raw[N * 4 + 2] := Byte(30000 and $FF);
    Raw[N * 4 + 3] := Byte((30000 shr 8) and $FF);
  end;
  WriteWavData(FDir + 'jump.wav', 44100, 16, 2, Raw);
  HeadroomBook := THeadroomBook.Create('');
  FHeadroom := True;
  FEqOn := True;
  FEqProfile := EqFlatProfile;
  EqAdd(FEqProfile.Left, EqFilter(ekLowShelf, 15000, 24.0, 0.5));
  FEqProfile.Crossfeed := EQ_XFEED_STRONG;
  EqSanitize(FEqProfile);
  Play(FDir + 'jump.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertFalse('Not clipped', FThread.WasClipped);
  AssertEquals('No sample at the end of the scale', 0, RailCount(D));
end;

{ one channel, resampled, with left and right apart: each speaker gets its
  own filters (the left twice as loud, the right half as loud) }
procedure TTestHeadroomPlayback.AMonoFileThatIsResampledGetsBothSidesFilters;
var
  Raw, D: TBytes;
  N, V: Integer;
begin
  Raw := nil;
  SetLength(Raw, SECOND * 2);
  for N := 0 to SECOND - 1 do
  begin
    V := Round(0.4 * Sin(Pi / 2 * N + Pi / 4) * 32768.0 * Min(1.0, Min(N, SECOND - 1 - N) / 4410));
    Raw[N * 2]     := Byte(V and $FF);
    Raw[N * 2 + 1] := Byte((V shr 8) and $FF);
  end;
  WriteWavData(FDir + 'mono.wav', 44100, 16, 1, Raw);
  FResample44To := 88200;
  FEqOn      := True;
  FEqProfile := PeakProfile(6.0206);
  FEqProfile.Split := True;
  EqAdd(FEqProfile.Right, EqFilter(ekPeak, 11025, -6.0206, 2.0));
  Play(FDir + 'mono.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('Left: twice as loud', 0.8, ChannelPeak(D, 32, 2, 0, 30000, 60000), 0.02);
  AssertEquals('Right: half as loud', 0.2, ChannelPeak(D, 32, 2, 1, 30000, 60000), 0.02);
end;

{ how many samples of one channel lie at the top of the scale }
function ChannelMax(const AData: TBytes; ABits, AChannels, AChannel: Integer): Double;
var
  I, Step, Pos: Integer;
  V: Int64;
begin
  Result := 0.0;
  Step := ABits div 8;
  I := 0;
  while True do
  begin
    Pos := (I * AChannels + AChannel) * Step;
    if Pos + Step > Length(AData) then Break;
    case ABits of
      16: V := SmallInt(AData[Pos] or (AData[Pos + 1] shl 8));
      24:
        begin
          V := AData[Pos] or (AData[Pos + 1] shl 8) or (AData[Pos + 2] shl 16);
          if (V and $800000) <> 0 then V := V - $1000000;
        end;
    else
      V := LongInt(AData[Pos] or (AData[Pos + 1] shl 8) or (AData[Pos + 2] shl 16) or (AData[Pos + 3] shl 24));
    end;
    if V / (Int64(1) shl (ABits - 1)) > 0.99 then Result := Result + 1.0;
    Inc(I);
  end;
end;

{ ten filters of +30 dB on one frequency (more than any profile may add,
  handed straight to the play thread): the samples are clipped, nothing
  raises, at every bit depth }
procedure TTestHeadroomPlayback.AnAbsurdProfileClipsButRaisesNothing;
const
  BITS: array[0..2] of Integer = (16, 24, 32);
var
  Pass, I: Integer;
begin
  WriteSine(FDir + 'loud.wav', SECOND div 2, 0.9);
  for Pass := 0 to High(BITS) do
  begin
    Restart;
    FRecorder.SetDeviceBits(BITS[Pass], BITS[Pass]);
    FEqOn      := True;
    FEqProfile := EqFlatProfile;
    FEqProfile.PreampDB := EQ_MAX_PREAMP_DB;
    for I := 1 to EQ_MAX_FILTERS do EqAdd(FEqProfile.Left, EqFilter(ekPeak, 11025, EQ_MAX_GAIN_DB, 1.0));
    Play(FDir + 'loud.wav');
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    AssertTrue(Format('%d bit: clipped', [BITS[Pass]]), FThread.WasClipped);
    { (a value far beyond what a whole number holds must still clip at the
      top of the scale, not wrap to the bottom) }
    AssertTrue(Format('%d bit: the tops at full scale (%.0f samples)', [BITS[Pass], ChannelMax(FRecorder.Data, BITS[Pass], 2, 0)]),
      ChannelMax(FRecorder.Data, BITS[Pass], 2, 0) > 1000);
  end;
end;

{ A seek into silence: what the filters remember of the music before the
  seek must not sound on behind it. One second of a 100 Hz tone, then one of
  silence; the seek goes from the tone into the silence - once with a narrow
  equalizer filter on the tone (it rings for a tenth of a second), once with
  the tone control. }
procedure TTestHeadroomPlayback.ASeekEmptiesTheFiltersMemory;
const
  FRAMES = 2 * SECOND;
var
  Raw, D: TBytes;
  N, V, Pass: Integer;
  ResetAt: Int64;
begin
  Raw := nil;
  SetLength(Raw, FRAMES * 4);
  for N := 0 to SECOND - 1 do
  begin
    V := Round(0.25 * Sin(2 * Pi * 100 * N / SECOND) * 32767.0);
    Raw[N * 4]     := Byte(V and $FF);
    Raw[N * 4 + 1] := Byte((V shr 8) and $FF);
    Raw[N * 4 + 2] := Raw[N * 4];
    Raw[N * 4 + 3] := Raw[N * 4 + 1];
  end;
  WriteWavData(FDir + 'tone-silence.wav', 44100, 16, 2, Raw);
  for Pass := 0 to 1 do
  begin
    if Pass > 0 then Restart;
    FEqOn := Pass = 0;
    FTrebleDB := 0;
    if Pass = 0 then
    begin
      FEqProfile := EqFlatProfile;
      EqAdd(FEqProfile.Left, EqFilter(ekPeak, 100, 6, 15));
    end
    else
      FTrebleDB := 60;
    FRecorder.HoldAfterBuffers(6);
    Play(FDir + 'tone-silence.wav');
    AssertTrue('Held in the tone', FRecorder.WaitUntilHeld(5000));
    FThread.Seek(0.75);
    FRecorder.GoOn;
    AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
    CheckNoError;
    AssertEquals('One seek', 1, FRecorder.Resets);
    D := FRecorder.Data;
    ResetAt := FRecorder.ResetDataPos;
    AssertTrue(Format('Pass %d: the tone played before the seek', [Pass]),
      PeakIn(D, 4410, ResetAt div 8) > 0.2);
    AssertTrue('Something follows the seek', Length(D) div 8 > ResetAt div 8 + 1000);
    AssertEquals(Format('Pass %d: silence from the first frame after the seek', [Pass]),
      0.0, PeakIn(D, ResetAt div 8, Length(D) div 8), 0.0);
  end;
end;

{ one channel without a resampler: it is two channels before the gain stage,
  so each speaker gets its own filters there too }
procedure TTestHeadroomPlayback.AMonoFileWithoutAResamplerGetsBothSidesFilters;
var
  Raw, D: TBytes;
  N, V: Integer;
begin
  Raw := nil;
  SetLength(Raw, SECOND * 2);
  for N := 0 to SECOND - 1 do
  begin
    V := Round(0.4 * Sin(Pi / 2 * N + Pi / 4) * 32768.0 * Min(1.0, Min(N, SECOND - 1 - N) / 4410));
    Raw[N * 2]     := Byte(V and $FF);
    Raw[N * 2 + 1] := Byte((V shr 8) and $FF);
  end;
  WriteWavData(FDir + 'mono.wav', 44100, 16, 1, Raw);
  FEqOn      := True;
  FEqProfile := PeakProfile(6.0206);
  FEqProfile.Split := True;
  EqAdd(FEqProfile.Right, EqFilter(ekPeak, 11025, -6.0206, 2.0));
  Play(FDir + 'mono.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertEquals('Two channels reach the device', SECOND * 8, Length(D));
  { (without a resampler the samples of this sine lie at 0.707 of its height) }
  AssertEquals('Left: twice as loud', 0.8 * Sqrt(0.5), ChannelPeak(D, 32, 2, 0, 15000, 30000), 0.01);
  AssertEquals('Right: half as loud', 0.2 * Sqrt(0.5), ChannelPeak(D, 32, 2, 1, 15000, 30000), 0.01);
  { and the tone control }
  Restart;
  FEqOn := False;
  FTrebleDB := 60;
  Play(FDir + 'mono.wav');
  AssertTrue('Ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  AssertTrue('The treble raised on the left', ChannelPeak(D, 32, 2, 0, 15000, 30000) > 0.4);
  AssertEquals('And the same on the right', ChannelPeak(D, 32, 2, 0, 15000, 30000),
    ChannelPeak(D, 32, 2, 1, 15000, 30000), 1e-6);
end;

initialization
  RegisterTest(TTestHeadroomBook);
  RegisterTest(TTestHeadroomKeys);
  RegisterTest(TTestHeadroomPlayback);

end.
