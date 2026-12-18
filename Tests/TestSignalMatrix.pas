{ =============================================================================
  AulumicNS tests - TestSignalMatrix
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The combinations: every kind of file with resampling off, on and with a
  target that is the file's own rate, DSD as DoP, converted to PCM and
  converted and resampled, PCM converted to DSD, the volume at 100 %, lowered
  and fixed. Each one
  is played into the memory output, and what the program would show is
  written down as one line: the banner's rate line and badge, the device
  format, whether DSD goes out as DSD (volume fixed, Tone Control off), and
  the Signal Path with the state of every stage.

  The lines are compared with Tests\SignalMatrix.expected.txt - a table to
  read through after a change to the chain: does every label still say what
  happens? A row that changed on purpose is written anew by running the
  suite once with the environment variable AULUMIC_WRITE_MATRIX=1 (and the
  difference in the file is looked at before it is kept).

  DSD as native DSD over ASIO needs the ASIO output and cannot be played
  into the memory output: its texts are checked on a snapshot made by hand
  (TheTextsOfNativeDsd).
  =============================================================================}
unit TestSignalMatrix;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Windows, fpcunit, testregistry, ALAudioThread, ALSourceFactory, ALAudioTypes,
  TestMemoryOutput, TestPlayback, uAudioUtils;

type
  TMatrixFile = (mfWav1644, mfWav2448, mfWav2496, mfFlac1644, mfFlac2444, mfFlac51, mfDsf64, mfDff64, mfWavRg,
    mfWavRgHeld, mfWavRgPart, mfWavMono);

  TMatrixRow = record
    Name: string;
    Kind: TMatrixFile;
    UseDoP: Boolean;
    Resample: Boolean;
    Target44, Target48: Integer;
    Volume: Integer;          // 0 .. 1000
    VolumeFixed: Boolean;     // Preferences: Lock volume to 100 %
    ToDsd: Integer;           // > 0: PCM is converted to DSD at this multiple of 44.1 kHz
    ReplayGain: Boolean;      // ReplayGain on (Track)
    Eq: Integer;              // the equalizer: 0 off, 1 on with a profile, 2 on with a profile that does nothing, 3 a profile with crossfeed, 4 crossfeed alone
  end;

  TTestSignalMatrix = class(TPlaybackTestBase)
  private
    FFiles: array[TMatrixFile] of string;
    FRows: array of TMatrixRow;
    procedure MakeFiles;
    procedure MakeRows;
    procedure AddRow(const AName: string; AKind: TMatrixFile; AUseDoP, AResample: Boolean;
      ATarget44, ATarget48, AVolume: Integer; AVolumeFixed: Boolean; AToDsd: Integer = 0; AReplayGain: Boolean = False;
      AEq: Integer = 0);
    function Describe(const ARow: TMatrixRow): string;
    function ExpectedFile: string;
  published
    procedure EveryCombinationShowsWhatItDoes;
    procedure TheTextsOfNativeDsd;
    procedure TheRateLineSaysNothingWithoutAStream;
  end;

implementation

uses
  Math, uAppConsts, TestHelpers, ALMetadata, AuSignalPath, uSignalText, uSettingsManager, AuParamEq, uOSUtils;

const
  FILE_NAMES: array[TMatrixFile] of string = ('wav 16/44.1', 'wav 24/48', 'wav 24/96', 'flac 16/44.1',
    'flac 24/44.1', 'flac 5.1 16/44.1', 'dsf DSD64', 'dff DSD64', 'wav 16/44.1 tagged -6.02 dB',
    'wav 16/44.1 tagged +1.85 dB with its peak at full scale', 'wav 16/44.1 tagged +3.00 dB with its peak at 0.8',
    'wav 16/44.1 mono');
  STATE_NAMES: array[TAuStageState] of string = ('-', 'unchanged', 'CHANGED');

{ a WAV file of one channel, 16 bit at 44.1 kHz: a sine below full scale }
procedure WriteMonoWav(const APath: string; AFrames: Integer);
var
  Raw: TBytes;
  N, V: Integer;
begin
  Raw := nil;
  SetLength(Raw, AFrames * 2);
  for N := 0 to AFrames - 1 do
  begin
    V := Round(0.5 * Sin(2.0 * Pi * 997 * N / 44100) * 32767.0);
    Raw[N * 2] := Byte(V and $FF);
    Raw[N * 2 + 1] := Byte((V shr 8) and $FF);
  end;
  WriteWavData(APath, 44100, 16, 1, Raw);
end;

function SixChannelSample(AFrame, AChannel, ABits: Integer): Integer;
begin
  Result := ((AFrame * 7 + AChannel * 1000) mod 2000) - 1000;
  if ABits > 16 then Result := Result * 256;
end;

procedure TTestSignalMatrix.MakeFiles;
begin
  FFiles[mfWav1644] := FDir + 'a1644.wav';
  WritePatternWav(FFiles[mfWav1644], 30000, 44100, 0, 16);
  FFiles[mfWav2448] := FDir + 'a2448.wav';
  WritePatternWav(FFiles[mfWav2448], 30000, 48000, 0, 24);
  FFiles[mfWav2496] := FDir + 'a2496.wav';
  WritePatternWav(FFiles[mfWav2496], 60000, 96000, 0, 24);
  FFiles[mfFlac1644] := FDir + 'a1644.flac';
  WritePatternFlac(FFiles[mfFlac1644], 30000, 44100, 0, 16);
  FFiles[mfFlac2444] := FDir + 'a2444.flac';
  WritePatternFlac(FFiles[mfFlac2444], 30000, 44100, 0, 24);
  FFiles[mfFlac51] := FDir + 'a51.flac';
  WriteChannelFlac(FFiles[mfFlac51], 30000, 6, @SixChannelSample, 44100, 16);
  FFiles[mfDsf64] := FDir + 'a.dsf';
  WriteTestDsf(FFiles[mfDsf64], 4096 * 60);
  FFiles[mfDff64] := FDir + 'a.dff';
  WriteTestDff(FFiles[mfDff64], 4096 * 60);
  FFiles[mfWavMono] := FDir + 'mono1644.wav';
  WriteMonoWav(FFiles[mfWavMono], 30000);
  FFiles[mfWavRg] := FDir + 'rg1644.wav';
  WritePatternWav(FFiles[mfWavRg], 30000, 44100, 0, 16);
  AddWavId3Tag(FFiles[mfWavRg], ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'-6.02 dB']);
  FFiles[mfWavRgHeld] := FDir + 'rgheld.wav';
  WritePatternWav(FFiles[mfWavRgHeld], 30000, 44100, 0, 16);
  AddWavId3Tag(FFiles[mfWavRgHeld], ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'+1.85 dB',
    'TXXX', 'REPLAYGAIN_TRACK_PEAK'#0'1.000000']);
  FFiles[mfWavRgPart] := FDir + 'rgpart.wav';
  WritePatternWav(FFiles[mfWavRgPart], 30000, 44100, 0, 16);
  AddWavId3Tag(FFiles[mfWavRgPart], ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'+3.00 dB',
    'TXXX', 'REPLAYGAIN_TRACK_PEAK'#0'0.800000']);
end;

procedure TTestSignalMatrix.AddRow(const AName: string; AKind: TMatrixFile; AUseDoP, AResample: Boolean;
  ATarget44, ATarget48, AVolume: Integer; AVolumeFixed: Boolean; AToDsd: Integer; AReplayGain: Boolean; AEq: Integer);
var
  N: Integer;
begin
  N := Length(FRows);
  SetLength(FRows, N + 1);
  FRows[N].Name := AName;
  FRows[N].Kind := AKind;
  FRows[N].UseDoP := AUseDoP;
  FRows[N].Resample := AResample;
  FRows[N].Target44 := ATarget44;
  FRows[N].Target48 := ATarget48;
  FRows[N].Volume := AVolume;
  FRows[N].VolumeFixed := AVolumeFixed;
  FRows[N].ToDsd := AToDsd;
  FRows[N].ReplayGain := AReplayGain;
  FRows[N].Eq := AEq;
end;

procedure TTestSignalMatrix.MakeRows;
const
  VOL_NAMES: array[0..2] of string = ('volume 100 %', 'volume 50 %', 'volume fixed');
  VOL_VALUES: array[0..2] of Integer = (1000, 500, 1000);
var
  K: TMatrixFile;
  V: Integer;
  Base: string;
begin
  FRows := nil;
  for K := Low(TMatrixFile) to Pred(mfWavRg) do
    for V := 0 to 2 do
    begin
      Base := FILE_NAMES[K] + ', ' + VOL_NAMES[V] + ', ';
      if K in [mfDsf64, mfDff64] then
      begin
        { DSD as DSD: nothing else applies }
        AddRow(Base + 'DSD as DoP', K, True, False, 0, 0, VOL_VALUES[V], V = 2);
        AddRow(Base + 'DSD as DoP, resampling on (does not apply)', K, True, True, 352800, 384000, VOL_VALUES[V], V = 2);
        { DSD to PCM: without resampling (also: DSD excluded from resampling) }
        AddRow(Base + 'DSD to PCM, resampling off or DSD excluded', K, False, False, 0, 0, VOL_VALUES[V], V = 2);
        AddRow(Base + 'DSD to PCM, resampled to 176.4 kHz', K, False, True, 176400, 192000, VOL_VALUES[V], V = 2);
        AddRow(Base + 'DSD to PCM, resampled to 705.6 kHz', K, False, True, 705600, 768000, VOL_VALUES[V], V = 2);
        { a DSD rate as the target: the PCM in between goes on to DSD }
        AddRow(Base + 'DSD to PCM, resampling on, converted to DSD256', K, False, True, -1, -1, VOL_VALUES[V], V = 2, 256);
      end
      else
      begin
        AddRow(Base + 'resampling off', K, False, False, 0, 0, VOL_VALUES[V], V = 2);
        AddRow(Base + 'resampled to 176.4 / 192 kHz', K, False, True, 176400, 192000, VOL_VALUES[V], V = 2);
        AddRow(Base + 'resampled to 352.8 / 384 kHz', K, False, True, 352800, 384000, VOL_VALUES[V], V = 2);
        { the target is the file's own rate, as for a rate that is excluded }
        AddRow(Base + 'resampling on, this rate excluded', K, False, True, -1, -1, VOL_VALUES[V], V = 2);
        { a DSD rate as the target: the music is converted to DSD }
        AddRow(Base + 'converted to DSD64', K, False, True, -1, -1, VOL_VALUES[V], V = 2, 64);
        AddRow(Base + 'converted to DSD256', K, False, True, -1, -1, VOL_VALUES[V], V = 2, 256);
      end;
    end;
  { ReplayGain (Track) on: as PCM, and on its way to DSD; a locked volume
    leaves it out (the playback manager hands the engine no ReplayGain then) }
  for V := 0 to 2 do
  begin
    Base := FILE_NAMES[mfWavRg] + ', ReplayGain on, ' + VOL_NAMES[V] + ', ';
    AddRow(Base + 'resampling off', mfWavRg, False, False, 0, 0, VOL_VALUES[V], V = 2, 0, True);
    AddRow(Base + 'resampled to 176.4 / 192 kHz', mfWavRg, False, True, 176400, 192000, VOL_VALUES[V], V = 2, 0, True);
    AddRow(Base + 'converted to DSD64', mfWavRg, False, True, -1, -1, VOL_VALUES[V], V = 2, 64, True);
    AddRow(Base + 'converted to DSD256', mfWavRg, False, True, -1, -1, VOL_VALUES[V], V = 2, 256, True);
  end;
  { a gain the peak limit holds back: all of it, and a part of it }
  AddRow(FILE_NAMES[mfWavRgHeld] + ', ReplayGain on, ' + VOL_NAMES[0] + ', resampling off', mfWavRgHeld, False, False,
    0, 0, 1000, False, 0, True);
  AddRow(FILE_NAMES[mfWavRgPart] + ', ReplayGain on, ' + VOL_NAMES[0] + ', resampling off', mfWavRgPart, False, False,
    0, 0, 1000, False, 0, True);
  { a DSD file without ReplayGain tags, ReplayGain on }
  Base := FILE_NAMES[mfDsf64] + ', ReplayGain on, ' + VOL_NAMES[0] + ', ';
  AddRow(Base + 'DSD as DoP', mfDsf64, True, False, 0, 0, 1000, False, 0, True);
  AddRow(Base + 'DSD to PCM, resampling on, converted to DSD256', mfDsf64, False, True, -1, -1, 1000, False, 256, True);
  { the parametric equalizer: with and without a resampler, on the way to
    DSD, with a DSD file as DSD (not applied) and as PCM, and switched on
    with a profile that does nothing }
  Base := FILE_NAMES[mfWav1644] + ', equalizer on, ' + VOL_NAMES[0] + ', ';
  AddRow(Base + 'resampling off', mfWav1644, False, False, 0, 0, 1000, False, 0, False, 1);
  AddRow(Base + 'resampled to 176.4 / 192 kHz', mfWav1644, False, True, 176400, 192000, 1000, False, 0, False, 1);
  AddRow(Base + 'converted to DSD64', mfWav1644, False, True, -1, -1, 1000, False, 64, False, 1);
  AddRow(FILE_NAMES[mfWav1644] + ', equalizer on, ' + VOL_NAMES[2] + ', resampling off', mfWav1644, False, False,
    0, 0, 1000, True, 0, False, 1);
  AddRow(FILE_NAMES[mfWav1644] + ', equalizer on with a profile that does nothing, ' + VOL_NAMES[0] + ', resampling off',
    mfWav1644, False, False, 0, 0, 1000, False, 0, False, 2);
  Base := FILE_NAMES[mfDsf64] + ', equalizer on, ' + VOL_NAMES[0] + ', ';
  AddRow(Base + 'DSD as DoP', mfDsf64, True, False, 0, 0, 1000, False, 0, False, 1);
  AddRow(Base + 'DSD to PCM, resampling off or DSD excluded', mfDsf64, False, False, 0, 0, 1000, False, 0, False, 1);
  { the profile's crossfeed: with its filters, alone, resampled, and with a
    DSD file as DSD (not applied) }
  Base := FILE_NAMES[mfWav1644] + ', equalizer with crossfeed, ' + VOL_NAMES[0] + ', ';
  AddRow(Base + 'resampling off', mfWav1644, False, False, 0, 0, 1000, False, 0, False, 3);
  AddRow(Base + 'resampled to 176.4 / 192 kHz', mfWav1644, False, True, 176400, 192000, 1000, False, 0, False, 3);
  AddRow(FILE_NAMES[mfWav1644] + ', crossfeed alone, ' + VOL_NAMES[0] + ', resampling off', mfWav1644, False, False,
    0, 0, 1000, False, 0, False, 4);
  AddRow(FILE_NAMES[mfDsf64] + ', equalizer with crossfeed, ' + VOL_NAMES[0] + ', DSD as DoP', mfDsf64, True, False,
    0, 0, 1000, False, 0, False, 3);
  { one channel: nothing to cross - crossfeed alone leaves it bit-perfect,
    with filters only the filters are named }
  AddRow(FILE_NAMES[mfWavMono] + ', crossfeed alone, ' + VOL_NAMES[0] + ', resampling off', mfWavMono, False, False,
    0, 0, 1000, False, 0, False, 4);
  AddRow(FILE_NAMES[mfWavMono] + ', equalizer with crossfeed, ' + VOL_NAMES[0] + ', resampling off', mfWavMono, False,
    False, 0, 0, 1000, False, 0, False, 3);
end;

{ plays the row until two buffers are out and writes down what the program
  would show }
function TTestSignalMatrix.Describe(const ARow: TMatrixRow): string;
const
  R44: array[0..6] of Integer = (44100, 88200, 176400, 352800, 705600, 1411200, 2822400);
  R48: array[0..6] of Integer = (48000, 96000, 192000, 384000, 768000, 1536000, 3072000);
var
  C: TPlayThreadConfig;
  I: Integer;
  Si: TSignalInfo;
  Meta: TAudioMetadata;
  P: TAuSignalPath;
  St: TAuStage;
  O: TRecordedOpen;
  OldRg: Integer;
begin
  C := Default(TPlayThreadConfig);
  C.FileName := FFiles[ARow.Kind];
  C.UseDoP := ARow.UseDoP;
  C.BufferMs := 50;
  C.StartVolume := ARow.Volume;
  C.DisableVolume := ARow.VolumeFixed;
  C.ToneDirect := True;
  C.ToneBassHz := 100;
  C.ToneMidHz := 1000;
  C.ToneTrebleHz := 10000;
  C.EqOn := ARow.Eq > 0;
  C.EqProfile := EqFlatProfile;
  if ARow.Eq in [3, 4] then C.EqProfile.Crossfeed := EQ_XFEED_MEDIUM;
  if ARow.Eq in [1, 3] then
  begin
    C.EqProfile.PreampDB := -4.5;
    EqAdd(C.EqProfile.Left, EqFilter(ekLowShelf, 105, 4.5, 0.7));
    EqAdd(C.EqProfile.Left, EqFilter(ekPeak, 3200, -3.0, 2.0));
  end;
  C.DsdGainDB := 6;
  C.DsdLowPassFilter := True;
  C.ResamplePCM := ARow.Resample and not ARow.UseDoP;
  C.PcmToDsd44 := ARow.ToDsd;
  C.PcmToDsd48 := ARow.ToDsd;
  C.ResampleQuality := VAL_DEF_RESAMPLE_QUAL;
  C.UpsamplePhase := VAL_DEF_UPSAMPLE_PHASE;
  C.DownsamplePhase := VAL_DEF_DOWNSAMPLE_PHASE;
  C.ResampleBandWidth := VAL_DEF_BANDWIDTH_FLOAT;
  C.ResampleAntiAlias := VAL_DEF_ANTI_ALIAS_FLOAT;
  if ARow.ReplayGain and not ARow.VolumeFixed then
  begin
    C.ReplayGainMode  := 1;
    C.RGTrackTags     := 'REPLAYGAIN_TRACK_GAIN';
    C.RGTrackPeakTags := 'REPLAYGAIN_TRACK_PEAK';
  end;
  { the rate map as the playback manager fills it: every rate of a family to
    the family's target; -1 here: to its own rate }
  SetLength(C.RateMaps, 14);
  for I := 0 to 6 do
  begin
    C.RateMaps[I].InRate := R44[I];
    if ARow.Target44 > 0 then C.RateMaps[I].OutRate := ARow.Target44 else C.RateMaps[I].OutRate := R44[I];
    C.RateMaps[7 + I].InRate := R48[I];
    if ARow.Target48 > 0 then C.RateMaps[7 + I].OutRate := ARow.Target48 else C.RateMaps[7 + I].OutRate := R48[I];
  end;
  Restart;
  FRecorder.HoldAfterBuffers(2);
  FThread := TPlayThread.Create(C);
  FThread.OutputFactory := @FRecorder.CreateOutput;
  FThread.Start;
  if not FRecorder.WaitUntilHeld(8000) then
    Exit('NOT PLAYED: ' + FThread.ErrorMessage);
  Si := FThread.GetSignalInfo;
  { what the playback manager adds: the equalizer as it was asked for }
  Si.EqWanted := C.EqOn;
  if C.EqOn then
  begin
    Si.EqName := 'Test profile';
    Si.EqFilters := EqFilterCount(C.EqProfile);
    Si.EqPreampDB := C.EqProfile.PreampDB;
    if Si.MonoSource then Si.EqCrossfeed := EqCrossfeedFor(C.EqProfile.Crossfeed, Si.OutRate, 1)
    else Si.EqCrossfeed := EqCrossfeedFor(C.EqProfile.Crossfeed, Si.OutRate, Si.Channels);
  end;
  O := FRecorder.Opens(FRecorder.OpenCount - 1);
  Meta := ReadTrackMetadata(FFiles[ARow.Kind], False);
  Result := Format('line "%s" | badge %s | device %d Hz %d bit%s | DSD as DSD: %s | ',
    [SignalRateLine(Si), BoolToStr(Si.BitPerfect, 'bit-perfect', 'processed'), O.Rate, O.Format.Bits,
     BoolToStr(O.IsDoP, ' DoP', ''), BoolToStr(SignalDsdAsDsd(Si), 'yes (volume fixed, tone off)', 'no')]);
  P := TAuSignalPath.Create(nil);
  { the Signal Path reads the ReplayGain setting from the settings }
  OldRg := AppSettings.Data.Audio.ReplayGainMode;
  if ARow.ReplayGain then AppSettings.Data.Audio.ReplayGainMode := 1 else AppSettings.Data.Audio.ReplayGainMode := 0;
  try
    BuildSignalPath(P, Si, Meta, FFiles[ARow.Kind], 'Test DAC', False);
    Result := Result + Format('path "%s" [%s]:', [P.Summary, STATE_NAMES[P.SummaryState]]);
    for I := 0 to P.StageCount - 1 do
    begin
      St := P.Stage(I);
      Result := Result + Format(' %s = %s [%s];', [St.Title, St.Detail, STATE_NAMES[St.State]]);
    end;
  finally
    AppSettings.Data.Audio.ReplayGainMode := OldRg;
    P.Free;
  end;
  FRecorder.GoOn;
  FThread.StopAndWait(5000);
  FreeAndNil(FThread);
end;

function TTestSignalMatrix.ExpectedFile: string;
begin
  { the test program is in Tests\lib\<target>; the table is kept in Tests }
  Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\..\SignalMatrix.expected.txt');
end;

procedure TTestSignalMatrix.EveryCombinationShowsWhatItDoes;
var
  Got, Want: TStringList;
  I, Wrong: Integer;
  Line, First: string;
begin
  MakeFiles;
  MakeRows;
  Got := TStringList.Create;
  Want := TStringList.Create;
  try
    for I := 0 to High(FRows) do
      { (the table is written with a point; what is shown follows the PC) }
      Got.Add(FRows[I].Name + '  =>  ' + PointNotation(Describe(FRows[I])));
    if SysUtils.GetEnvironmentVariable('AULUMIC_WRITE_MATRIX') = '1' then
    begin
      Got.SaveToFile(ExpectedFile);
      Exit;
    end;
    AssertTrue('The table of what is expected is there: ' + ExpectedFile, FileExists(ExpectedFile));
    Want.LoadFromFile(ExpectedFile);
    AssertEquals('The number of combinations', Want.Count, Got.Count);
    Wrong := 0;
    First := '';
    for I := 0 to Got.Count - 1 do
    begin
      Line := Got[I];
      if Line <> Want[I] then
      begin
        Inc(Wrong);
        if First = '' then First := LineEnding + 'now:      ' + Line + LineEnding + 'expected: ' + Want[I];
      end;
    end;
    if Wrong > 0 then Fail(Format('%d of %d combinations show something else. The first:%s', [Wrong, Got.Count, First]));
  finally
    Got.Free;
    Want.Free;
  end;
end;

{ DSD64 as native DSD over ASIO, a snapshot as the play thread gives it }
procedure TTestSignalMatrix.TheTextsOfNativeDsd;
var
  Si: TSignalInfo;
begin
  Si := Default(TSignalInfo);
  Si.Valid := True;
  Si.IsDsd := True;
  Si.NativeDsd := True;
  Si.InRate := 176400;
  Si.OutRate := 176400;
  Si.OutBits := 24;
  Si.OutValidBits := 24;
  Si.Channels := 2;
  Si.Volume := 1000;
  Si.OutputApi := 1;
  Si.BitPerfect := True;
  AssertTrue('native DSD is DSD as DSD', SignalDsdAsDsd(Si));
  AssertEquals('Bit-Perfect: DSD64', SignalRateLine(Si));
  { a lowered volume does not reach DSD: the stream stays what it is, and
    were it not bit-perfect the line would say so }
  Si.BitPerfect := False;
  AssertEquals('DSD Direct: DSD64', SignalRateLine(Si));
  Si.OutRate := 705600;
  AssertEquals('DSD Direct: DSD256', SignalRateLine(Si));
  { the same rate as PCM is not a DSD rate }
  Si.NativeDsd := False;
  Si.IsDsd := False;
  Si.Resampled := True;
  AssertEquals('Resample: 705.6 kHz', SignalRateLine(Si));
end;

procedure TTestSignalMatrix.TheRateLineSaysNothingWithoutAStream;
var
  Si: TSignalInfo;
begin
  Si := Default(TSignalInfo);
  AssertEquals('', SignalRateLine(Si));
  Si.Valid := True;
  AssertEquals('no device rate yet', '', SignalRateLine(Si));
  Si.OutRate := 44100;
  AssertEquals('Native Rate: 44.1 kHz', SignalRateLine(Si));
  Si.DownmixFrom := 6;
  AssertEquals('Downmix: 44.1 kHz', SignalRateLine(Si));
  Si.Resampled := True;
  AssertEquals('resampling comes before the downmix', 'Resample: 44.1 kHz', SignalRateLine(Si));
  Si.DsdToPcm := True;
  AssertEquals('DSD to PCM: 44.1 kHz', SignalRateLine(Si));
  Si.BitPerfect := True;
  AssertEquals('Bit-Perfect: 44.1 kHz', SignalRateLine(Si));
end;

initialization
  RegisterTest(TTestSignalMatrix);

end.
