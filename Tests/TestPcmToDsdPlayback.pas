{ =============================================================================
  AulumicNS tests - TestPcmToDsdPlayback
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  PCM to DSD in the play thread: a PCM file with a DSD rate set goes to the
  device as DoP at that rate, the 1-bit stream carries the file's tone at
  the level the converter puts it, the volume acts before the conversion,
  a device that refuses the rate gets the next lower one and in the end
  PCM, a DSD file sent as DSD or not resampled is left as it is, one that is
  converted to PCM and resampled goes on to DSD, and two tracks join without
  a break.
  =============================================================================}
unit TestPcmToDsdPlayback;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Windows, Math, fpcunit, testregistry, ALAudioThread, ALSourceFactory,
  ALAudioTypes, ALAudioOutput, TestMemoryOutput, TestPlayback, uAudioUtils;

type
  TTestPcmToDsdPlayback = class(TPlaybackTestBase)
  private
    FResample: Boolean;   // TPlayThreadConfig.ResamplePCM of PlayToDsd (a DSD file to PCM is resampled)
    FToneMidDB: Integer;  // > 0: the tone control on, the mid band at 1 kHz by this much (0.1 dB)
    procedure PlayToDsd(const AFile: string; AMultiple: Integer; AVolume: Integer = 1000; AUseDoP: Boolean = True);
    { the frames of AData (a 32 bit device, DoP in the upper three bytes)
      carry the markers $05, $FA in turn; their number }
    function CheckMarkers(const AMsg: string; const AData: TBytes; AFrames: Integer): Integer;
    { the amplitude of AHz in the left channel's bits of the frames
      AFrom .. ATo - 1 (1 = the full modulation) }
    function ToneLevel(const AData: TBytes; AFrom, ATo: Integer; ADsdRate, AHz: Double): Double;
  published
    procedure APcmFileGoesOutAsDsd;
    procedure EveryDsdRateAndBothFamilies;
    procedure TheVolumeActsBeforeTheConversion;
    procedure ARefusedRateGetsTheNextLowerOne;
    procedure RefusedAtEveryRateItPlaysAsPcm;
    procedure DsdFilesAreLeftAsTheyAre;
    procedure ADsdFileToPcmAndResampledGoesOnToDsd;
    procedure TwoTracksJoinWithoutABreak;
    procedure AfterADsdFileTheConvertedTrackHasItsOwnFilterRate;
    procedure TheNextTrackPlaysAfterARefusedRate;
    procedure AnOddJoinAtDsd64IsTheOneStream;
    procedure TheSnapshotSaysPcmToDsd;
    procedure ADsdRateIsATargetOfBothFamilies;
    procedure TheRatesLeftAloneStayPcm;
    procedure ReplayGainActsBeforeTheConversion;
    procedure ThePeakMeterShowsTheConvertedMusic;
    procedure PeaksAboveFullScaleReachTheDsd;
    procedure PeaksAreHeldAtTheConvertersRoom;
    procedure TheHeadroomLowersOnlyAboveTheRoom;
    procedure TheToneControlWorksAtTheConvertersRate;
  end;

implementation

uses
  uAppConsts, TestHelpers, uSignalText, ALPcmToDsdSource, ALHeadroom;

const
  END_WAIT_MS = 20000;
  TONE_HZ = 1000;
  TONE_DB = -6;
  { -6 dB of PCM full scale, which lies at half the full modulation }
  TONE_LEVEL = 0.5 * 0.5012;

procedure TTestPcmToDsdPlayback.PlayToDsd(const AFile: string; AMultiple: Integer; AVolume: Integer; AUseDoP: Boolean);
var
  C: TPlayThreadConfig;
begin
  C := Default(TPlayThreadConfig);
  C.FileName := AFile;
  C.UseDoP := AUseDoP;
  C.BufferMs := 50;
  C.StartVolume := AVolume;
  C.ToneDirect := FToneMidDB <= 0;
  C.ToneMidDB := FToneMidDB;
  C.AutoHeadroom := FHeadroom;
  C.ToneBassHz := 100;
  C.ToneMidHz := 1000;
  C.ToneTrebleHz := 10000;
  C.PcmToDsd44 := AMultiple;
  C.PcmToDsd48 := AMultiple;
  C.ResamplePCM := FResample;
  C.DsdLowPassFilter := True;
  C.ResampleQuality := VAL_DEF_RESAMPLE_QUAL;
  C.UpsamplePhase := VAL_DEF_UPSAMPLE_PHASE;
  C.DownsamplePhase := VAL_DEF_DOWNSAMPLE_PHASE;
  C.ResampleBandWidth := VAL_DEF_BANDWIDTH_FLOAT;
  C.ResampleAntiAlias := VAL_DEF_ANTI_ALIAS_FLOAT;
  if FTrackGain then
  begin
    C.ReplayGainMode  := 1;
    C.RGTrackTags     := 'REPLAYGAIN_TRACK_GAIN';
    C.RGTrackPeakTags := 'REPLAYGAIN_TRACK_PEAK';
  end;
  FThread := TPlayThread.Create(C);
  FThread.OutputFactory := @FRecorder.CreateOutput;
  FThread.Start;
end;

function TTestPcmToDsdPlayback.CheckMarkers(const AMsg: string; const AData: TBytes; AFrames: Integer): Integer;
var
  I: Integer;
  M, Want: Byte;
begin
  Result := Min(AFrames, Length(AData) div 8);
  AssertTrue(AMsg + ': there are frames', Result > 100);
  Want := AData[3];
  AssertTrue(AMsg + ': the first marker is one of the two', (Want = $05) or (Want = $FA));
  for I := 0 to Result - 1 do
  begin
    M := AData[I * 8 + 3];
    if (M <> Want) or (AData[I * 8 + 7] <> Want) then
      Fail(Format('%s: frame %d has the markers $%.2x / $%.2x, expected $%.2x', [AMsg, I, M, AData[I * 8 + 7], Want]));
    Want := Want xor $FF;
  end;
end;

function TTestPcmToDsdPlayback.ToneLevel(const AData: TBytes; AFrom, ATo: Integer; ADsdRate, AHz: Double): Double;
var
  I, B, K: Integer;
  W, V, Re, Im, Ph: Double;
  Bits: Integer;
begin
  Re := 0;
  Im := 0;
  K := 0;
  W := 2 * Pi * AHz / ADsdRate;
  for I := AFrom to ATo - 1 do
  begin
    { 16 bits of the left channel: the earlier byte in the middle one, the
      earliest bit at the top }
    Bits := (AData[I * 8 + 2] shl 8) or AData[I * 8 + 1];
    for B := 15 downto 0 do
    begin
      if (Bits shr B) and 1 = 1 then V := 1 else V := -1;
      Ph := W * K;
      Re := Re + V * Cos(Ph);
      Im := Im + V * Sin(Ph);
      Inc(K);
    end;
  end;
  Result := 2 * Sqrt(Re * Re + Im * Im) / K;
end;

procedure TTestPcmToDsdPlayback.APcmFileGoesOutAsDsd;
var
  D: TBytes;
  Frames: Integer;
  Level: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.5, 44100);
  PlayToDsd(FDir + 'a.wav', 64);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('opened once', 1, FRecorder.OpenCount);
  AssertEquals('at the DoP rate of DSD64', 176400, Integer(FRecorder.Opens(0).Rate));
  AssertTrue('opened as DoP', FRecorder.Opens(0).IsDoP);
  AssertFalse('converted is not bit-perfect', FThread.IsBitPerfect);
  D := FRecorder.Data;
  { half a second of DSD64 is 88200 frames; the resampler's run-in and
    run-out are left aside }
  Frames := CheckMarkers('DSD64', D, 88000);
  AssertTrue('nearly the whole track is there', Frames >= 87000);
  Level := ToneLevel(D, 16000, 80000, 2822400, TONE_HZ);
  AssertEquals('the tone is in the stream at its level', TONE_LEVEL, Level, TONE_LEVEL * 0.03);
end;

procedure TTestPcmToDsdPlayback.EveryDsdRateAndBothFamilies;
const
  MULTIPLES: array[0..3] of Integer = (64, 128, 256, 512);
  RATES: array[0..1] of Integer = (44100, 48000);
var
  M, R, PerSec: Integer;
  D: TBytes;
  Level: Double;
  Where: string;
begin
  for R := 0 to High(RATES) do
    for M := 0 to High(MULTIPLES) do
    begin
      Where := Format('%d Hz to DSD%d', [RATES[R], MULTIPLES[M]]);
      Restart;
      WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.3, RATES[R]);
      PlayToDsd(FDir + 'a.wav', MULTIPLES[M]);
      AssertTrue(Where + ': ends', WaitForEnd(END_WAIT_MS));
      CheckNoError;
      PerSec := 44100 * MULTIPLES[M] div 16;
      AssertEquals(Where + ': the DoP rate', PerSec, Integer(FRecorder.Opens(0).Rate));
      AssertTrue(Where + ': as DoP', FRecorder.Opens(0).IsDoP);
      D := FRecorder.Data;
      CheckMarkers(Where, D, Round(PerSec * 0.29));
      Level := ToneLevel(D, Round(PerSec * 0.1), Round(PerSec * 0.25), 44100.0 * MULTIPLES[M], TONE_HZ);
      AssertEquals(Where + ': the tone at its level', TONE_LEVEL, Level, TONE_LEVEL * 0.03);
    end;
end;

procedure TTestPcmToDsdPlayback.TheVolumeActsBeforeTheConversion;
var
  D: TBytes;
  Level: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.5, 44100);
  { the volume position 500 is a factor of a quarter }
  PlayToDsd(FDir + 'a.wav', 128, 500);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  Level := ToneLevel(D, 40000, 160000, 5644800, TONE_HZ);
  AssertEquals('a quarter of the level', TONE_LEVEL / 4, Level, TONE_LEVEL / 4 * 0.03);
end;

{ the track gain of the file's tags lowers the music before the modulator, as
  for PCM output, and the snapshot names the factor }
procedure TTestPcmToDsdPlayback.ReplayGainActsBeforeTheConversion;
var
  D: TBytes;
  Level: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.5, 44100);
  AddWavId3Tag(FDir + 'a.wav', ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'-6.02 dB']);
  FTrackGain := True;
  PlayToDsd(FDir + 'a.wav', 128);
  Sleep(150);
  AssertEquals('the snapshot has the ReplayGain factor', 0.5, FThread.GetSignalInfo.RGFactor, 0.01);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  Level := ToneLevel(D, 40000, 160000, 5644800, TONE_HZ);
  AssertEquals('half the level', TONE_LEVEL / 2, Level, TONE_LEVEL / 2 * 0.03);
end;

{ the meter gets slices while PCM goes out as DSD: the PCM in front of the
  modulator, after the gain stage (here a volume of a quarter) }
procedure TTestPcmToDsdPlayback.ThePeakMeterShowsTheConvertedMusic;
var
  Slices: array[0..METER_RING_SIZE - 1] of TMeterSlice;
  N, I: Integer;
  Most: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.5, 44100);
  PlayToDsd(FDir + 'a.wav', 64, 500);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  FThread.ReadMeterSlices(Slices, N);
  AssertTrue('there are meter slices', N > 5);
  Most := 0;
  for I := 0 to N - 1 do
    Most := Max(Most, Max(Slices[I].PeakL, Slices[I].PeakR));
  { -6 dB of full scale, a quarter of it }
  AssertEquals('the peak of the music after the volume', 0.5012 / 4, Most, 0.5012 / 4 * 0.03);
end;

{ a gain above 1 takes the music over PCM full scale; the modulator has room
  for it, so it reaches the DSD stream whole: a 1 kHz tone at -1 dBFS with a
  ReplayGain gain of +2 dB is a tone at +1 dB, nothing clipped }
procedure TTestPcmToDsdPlayback.PeaksAboveFullScaleReachTheDsd;
var
  D: TBytes;
  Level, Want: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, -1, 0.5, 44100);
  AddWavId3Tag(FDir + 'a.wav', ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'+2.00 dB']);
  FTrackGain := True;
  PlayToDsd(FDir + 'a.wav', 128);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertFalse('nothing clipped', FThread.WasClipped);
  D := FRecorder.Data;
  Level := ToneLevel(D, 40000, 160000, 5644800, TONE_HZ);
  Want := PCM_TO_DSD_LEVEL * Power(10, 1 / 20);
  AssertEquals('the tone at +1 dB of PCM full scale', Want, Level, Want * 0.03);
end;

{ beyond the converter's room (+1.5 dB) the samples are held there: a gain of
  +4 dB on a tone at -1 dBFS is clipped, and nothing in the stream goes over }
procedure TTestPcmToDsdPlayback.PeaksAreHeldAtTheConvertersRoom;
var
  D: TBytes;
  Level, Most: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, -1, 0.5, 44100);
  AddWavId3Tag(FDir + 'a.wav', ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'+4.00 dB']);
  FTrackGain := True;
  PlayToDsd(FDir + 'a.wav', 128);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertTrue('clipped', FThread.WasClipped);
  D := FRecorder.Data;
  Level := ToneLevel(D, 40000, 160000, 5644800, TONE_HZ);
  { a sine cut off at the room: its fundamental lies a little above it }
  Most := PCM_TO_DSD_LEVEL * PCM_TO_DSD_ROOM * 1.27;
  AssertTrue(Format('the tone is held (%.4f)', [Level]),
    (Level > PCM_TO_DSD_LEVEL * PCM_TO_DSD_ROOM * 0.97) and (Level < Most));
end;

{ the automatic headroom lowers the music only where it would go above the
  room: the same +4 dB tone comes out just below it, unclipped }
procedure TTestPcmToDsdPlayback.TheHeadroomLowersOnlyAboveTheRoom;
var
  D: TBytes;
  Level, Want: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, -1, 0.5, 44100);
  AddWavId3Tag(FDir + 'a.wav', ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'+4.00 dB']);
  FTrackGain := True;
  FHeadroom := True;
  PlayToDsd(FDir + 'a.wav', 128);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertFalse('nothing clipped', FThread.WasClipped);
  D := FRecorder.Data;
  Level := ToneLevel(D, 40000, 160000, 5644800, TONE_HZ);
  Want := PCM_TO_DSD_LEVEL * PCM_TO_DSD_ROOM * HEADROOM_CEILING;
  AssertEquals('just below the room', Want, Level, Want * 0.03);
end;

{ the tone control works on the PCM at 352.8 kHz, not at the device's DoP
  rate: the mid band at 1 kHz, +6 dB, lifts a 1 kHz tone by 6 dB }
procedure TTestPcmToDsdPlayback.TheToneControlWorksAtTheConvertersRate;
var
  D: TBytes;
  Level, Want: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, -12, 0.5, 44100);
  FToneMidDB := 60;
  PlayToDsd(FDir + 'a.wav', 64);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  D := FRecorder.Data;
  Level := ToneLevel(D, 16000, 80000, 2822400, TONE_HZ);
  Want := PCM_TO_DSD_LEVEL * Power(10, -6 / 20);
  AssertEquals('the tone 6 dB up', Want, Level, Want * 0.04);
end;

procedure TTestPcmToDsdPlayback.ARefusedRateGetsTheNextLowerOne;
var
  O: TRecordedOpen;
  D: TBytes;
  Level: Double;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.5, 44100);
  { the device takes no DoP of DSD256 (705.6 kHz) }
  FRecorder.RefuseRate(705600);
  PlayToDsd(FDir + 'a.wav', 256);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  O := FRecorder.Opens(FRecorder.OpenCount - 1);
  AssertTrue('the last open succeeded', O.Result = oorOK);
  AssertEquals('at the DoP rate of DSD128', 352800, Integer(O.Rate));
  AssertTrue('as DoP', O.IsDoP);
  D := Copy(FRecorder.Data, O.DataStart, MaxInt);
  CheckMarkers('DSD128 after the refusal', D, 170000);
  Level := ToneLevel(D, 40000, 160000, 5644800, TONE_HZ);
  AssertEquals('the tone at its level', TONE_LEVEL, Level, TONE_LEVEL * 0.03);
end;

procedure TTestPcmToDsdPlayback.RefusedAtEveryRateItPlaysAsPcm;
var
  O: TRecordedOpen;
begin
  WritePatternWav(FDir + 'a.wav', 20000);
  FRecorder.RefuseRate(705600);
  FRecorder.RefuseRate(352800);
  FRecorder.RefuseRate(176400);
  PlayToDsd(FDir + 'a.wav', 256);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  O := FRecorder.Opens(FRecorder.OpenCount - 1);
  AssertTrue('the last open succeeded', O.Result = oorOK);
  AssertEquals('at the file''s own rate', 44100, Integer(O.Rate));
  AssertFalse('as PCM', O.IsDoP);
  AssertTrue('and then bit-perfect again', FThread.IsBitPerfect);
  CheckPattern('the file''s samples', Copy(FRecorder.Data, O.DataStart, MaxInt), 32, 16, 0, 0, 20000);
end;

procedure TTestPcmToDsdPlayback.DsdFilesAreLeftAsTheyAre;
begin
  WriteTestDsf(FDir + 'a.dsf', 40000);
  PlayToDsd(FDir + 'a.dsf', 256, 1000, True);
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('its own rate: DSD64', 176400, Integer(FRecorder.Opens(0).Rate));
  AssertTrue('as DoP', FRecorder.Opens(0).IsDoP);
  AssertTrue('bit-perfect', FThread.IsBitPerfect);
  { and with "Play DSD natively" off it is converted to PCM as before }
  Restart;
  PlayToDsd(FDir + 'a.dsf', 256, 1000, False);
  AssertTrue('ends as PCM', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertFalse('PCM, not DoP', FRecorder.Opens(0).IsDoP);
  AssertEquals('at the rate of DSD to PCM', 88200, Integer(FRecorder.Opens(0).Rate));
end;

{ "Play DSD natively" off and DSD not excluded from resampling: the DSD file
  becomes PCM, is resampled and - with a DSD rate as the target - DSD again }
procedure TTestPcmToDsdPlayback.ADsdFileToPcmAndResampledGoesOnToDsd;
var
  Si: TSignalInfo;
begin
  WriteTestDsf(FDir + 'a.dsf', 4096 * 60);
  FResample := True;
  FRecorder.HoldAfterBuffers(2);
  PlayToDsd(FDir + 'a.dsf', 256, 1000, False);
  AssertTrue('held', FRecorder.WaitUntilHeld(8000));
  Si := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('at the DoP rate of DSD256', 705600, Integer(FRecorder.Opens(0).Rate));
  AssertTrue('as DoP', FRecorder.Opens(0).IsDoP);
  AssertFalse('not the file''s own stream', FThread.IsBitPerfect);
  CheckMarkers('DSD64 to DSD256', FRecorder.Data, 20000);
  AssertTrue('a DSD file', Si.IsDsd);
  AssertTrue('converted to PCM first', Si.DsdToPcm);
  AssertTrue('and to DSD again', Si.PcmToDsd);
  AssertEquals('DSD to DSD: DSD256', SignalRateLine(Si));
  AssertFalse('volume and tone control act on the PCM in between', SignalDsdAsDsd(Si));
end;

procedure TTestPcmToDsdPlayback.TwoTracksJoinWithoutABreak;
var
  D: TBytes;
  Frames: Integer;
  Level: Double;
begin
  { both files a whole number of periods long, so the tone goes on in phase }
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.4, 44100);
  WriteToneWav(FDir + 'b.wav', TONE_HZ, TONE_DB, 0.4, 44100);
  FRecorder.HoldAfterBuffers(1);
  PlayToDsd(FDir + 'a.wav', 64);
  AssertTrue('held after one buffer', FRecorder.WaitUntilHeld(5000));
  AssertTrue('next track queued', FThread.SetNextFile(FDir + 'b.wav'));
  FRecorder.GoOn;
  AssertTrue('ends after the second track', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('not reopened', 1, FRecorder.OpenCount);
  D := FRecorder.Data;
  { 0.8 s of DSD64: one marker sequence over both tracks }
  Frames := CheckMarkers('both tracks', D, 140000);
  AssertTrue('both tracks are there', Frames >= 139000);
  { the tone across the join (at 70560 frames) as strong as anywhere }
  Level := ToneLevel(D, 60000, 82000, 2822400, TONE_HZ);
  AssertEquals('the tone goes on over the join', TONE_LEVEL, Level, TONE_LEVEL * 0.04);
end;

{ A DSD64 file sent as DoP and a PCM file converted to DSD64 have the same
  device format (176.4 kHz), so the second joins the first without a new
  open - but its gain stage works at 352.8 kHz, where the DSD file's stood at
  176.4 kHz. The tone control must be made for the new rate: the mid band
  raises 1 kHz by 6 dB, as in a stream of its own. }
procedure TTestPcmToDsdPlayback.AfterADsdFileTheConvertedTrackHasItsOwnFilterRate;
var
  D: TBytes;
  Total: Integer;
  Level, Want: Double;
begin
  WriteTestDsf(FDir + 'a.dsf', 40000);
  WriteToneWav(FDir + 'b.wav', TONE_HZ, -12, 0.5, 44100);
  FToneMidDB := 60;
  FRecorder.HoldAfterBuffers(1);
  PlayToDsd(FDir + 'a.dsf', 64, 1000, True);
  AssertTrue('held after one buffer', FRecorder.WaitUntilHeld(5000));
  AssertTrue('next track queued', FThread.SetNextFile(FDir + 'b.wav'));
  FRecorder.GoOn;
  AssertTrue('ends after the second track', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('not reopened: the same device format', 1, FRecorder.OpenCount);
  D := FRecorder.Data;
  Total := Length(D) div 8;
  AssertTrue('both tracks are there', Total >= 20000 + 88000);
  { the DSD file is 20000 frames; the converted track follows it }
  Level := ToneLevel(D, 20000 + 16000, 20000 + 80000, 2822400, TONE_HZ);
  Want := PCM_TO_DSD_LEVEL * Power(10, -6 / 20);
  AssertEquals('the tone 6 dB up', Want, Level, Want * 0.04);
end;

{ The device refuses the DSD rate chosen; the next track was prepared with
  that rate (the manager prepares it right after Play, before the refusal).
  At the end of the first track the reopen is refused again, and the rate is
  lowered for the track that is to play then - the second one, not the
  first one again }
procedure TTestPcmToDsdPlayback.TheNextTrackPlaysAfterARefusedRate;
var
  Params: TNextPrepareParams;
  Prep: TPreparedNext;
  O: TRecordedOpen;
  D: TBytes;
begin
  WriteToneWav(FDir + 'a.wav', 1000, TONE_DB, 0.4, 44100);
  WriteToneWav(FDir + 'b.wav', 3000, TONE_DB, 0.4, 44100);
  FRecorder.RefuseRate(705600);
  FRecorder.HoldAfterBuffers(1);
  PlayToDsd(FDir + 'a.wav', 256);
  AssertTrue('held after one buffer', FRecorder.WaitUntilHeld(5000));
  FThread.GetPrepareParams(Params);
  AssertEquals('lowered to DSD128 for the first track', 128, Params.Config.PcmToDsd44);
  { the second track as it was prepared before the refusal }
  Params.Config.PcmToDsd44 := 256;
  Params.Config.PcmToDsd48 := 256;
  AssertTrue('prepared', PrepareNextSource(Params, FDir + 'b.wav', Prep));
  AssertTrue('queued', FThread.SetPreparedNext(Prep));
  FRecorder.GoOn;
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  O := FRecorder.Opens(FRecorder.OpenCount - 1);
  AssertTrue('the last open succeeded', O.Result = oorOK);
  AssertEquals('at the DoP rate of DSD128', 352800, Integer(O.Rate));
  D := Copy(FRecorder.Data, O.DataStart, MaxInt);
  AssertTrue('the second track was played', Length(D) div 8 > 100000);
  AssertEquals('its tone (3 kHz)', TONE_LEVEL, ToneLevel(D, 20000, 100000, 5644800, 3000), TONE_LEVEL * 0.05);
  AssertTrue('not the first track again (1 kHz)', ToneLevel(D, 20000, 100000, 5644800, 1000) < TONE_LEVEL * 0.1);
end;

{ At DSD64 a PCM frame (at 352.8 kHz) gives one DSD byte and a DoP frame
  takes two: a track of an odd number of frames ends with half a frame. Joined
  without a break, the next track must go on in that frame - two parts of one
  file make the same bits as the whole file }
procedure TTestPcmToDsdPlayback.AnOddJoinAtDsd64IsTheOneStream;
const
  WHOLE = 70560;      // 0.2 s at 352.8 kHz
  CUT = 35281;        // an odd number of frames
var
  W, A, B, One, Two: TBytes;
  N, I: Integer;
begin
  WriteToneWav(FDir + 'whole.wav', 1000, TONE_DB, WHOLE / 352800, 352800);
  W := ReadFileBytes(FDir + 'whole.wav');
  A := Copy(W, 44, CUT * 4);
  B := Copy(W, 44 + CUT * 4, (WHOLE - CUT) * 4);
  WriteWavData(FDir + 'a.wav', 352800, 16, 2, A);
  WriteWavData(FDir + 'b.wav', 352800, 16, 2, B);

  PlayToDsd(FDir + 'whole.wav', 64);
  AssertTrue('the whole file ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  One := Copy(FRecorder.Data, 0, MaxInt);

  Restart;
  FRecorder.HoldAfterBuffers(1);
  PlayToDsd(FDir + 'a.wav', 64);
  AssertTrue('held after one buffer', FRecorder.WaitUntilHeld(5000));
  AssertTrue('next track queued', FThread.SetNextFile(FDir + 'b.wav'));
  FRecorder.GoOn;
  AssertTrue('the two parts end', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('not reopened', 1, FRecorder.OpenCount);
  Two := FRecorder.Data;

  { the DoP frames of the music (one per two PCM frames), the last few left out }
  N := (WHOLE div 2 - 16) * 8;
  AssertTrue('both runs are long enough', (Length(One) >= N) and (Length(Two) >= N));
  for I := 0 to N - 1 do
    if One[I] <> Two[I] then
      Fail(Format('The streams part at DoP frame %d (the join is at %d)', [I div 8, CUT div 2]));
end;

procedure TTestPcmToDsdPlayback.TheSnapshotSaysPcmToDsd;
var
  Si: TSignalInfo;
begin
  WriteToneWav(FDir + 'a.wav', TONE_HZ, TONE_DB, 0.5, 44100);
  FRecorder.HoldAfterBuffers(2);
  PlayToDsd(FDir + 'a.wav', 128);
  AssertTrue('held', FRecorder.WaitUntilHeld(8000));
  Si := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertTrue('valid', Si.Valid);
  AssertTrue('PCM to DSD', Si.PcmToDsd);
  AssertTrue('the device gets DoP', Si.DoP);
  AssertFalse('the source is no DSD file', Si.IsDsd);
  AssertFalse('not bit-perfect', Si.BitPerfect);
  AssertTrue('through the resampler', Si.Resampled);
  AssertEquals('the file''s rate', 44100, Si.InRate);
  AssertEquals('PCM to DSD: DSD128', SignalRateLine(Si));
  AssertFalse('volume and tone control stay usable', SignalDsdAsDsd(Si));
end;

{ the target rate settings: a DSD rate is one of the choices of both
  families, is told apart from a PCM rate and named as one }
procedure TTestPcmToDsdPlayback.ADsdRateIsATargetOfBothFamilies;
var
  R, P: TRateArray;
  I, Dsd: Integer;
begin
  AssertTrue(IsDsdTargetRate(2822400));
  AssertTrue(IsDsdTargetRate(22579200));
  AssertFalse('the highest PCM target is no DSD rate', IsDsdTargetRate(705600));
  AssertFalse(IsDsdTargetRate(768000));
  AssertFalse(IsDsdTargetRate(0));
  AssertEquals(64, DsdTargetMultiple(2822400));
  AssertEquals(256, DsdTargetMultiple(11289600));
  AssertEquals(0, DsdTargetMultiple(352800));
  AssertEquals('DSD128', TargetRateName(5644800));
  AssertEquals('176.4 kHz', TargetRateName(176400));
  for I := 0 to 1 do
  begin
    if I = 0 then R := TargetRateChoices(44100) else R := TargetRateChoices(48000);
    Dsd := 0;
    for Dsd := 0 to 3 do
      AssertTrue(Format('family %d offers %s', [I, TargetRateName(2822400 shl Dsd)]),
        R[High(R) - 3 + Dsd] = 2822400 shl Dsd);
    AssertTrue('each of them is a rate the converter makes', IsPcmToDsdMultiple(DsdTargetMultiple(R[High(R)])));
    if I = 0 then P := PcmTargetChoices(44100) else P := PcmTargetChoices(48000);
    AssertEquals('the PCM choices are the others', Length(R) - 4, Length(P));
    AssertFalse(IsDsdTargetRate(P[High(P)]));
  end;
end;

procedure TTestPcmToDsdPlayback.TheRatesLeftAloneStayPcm;
var
  C: TPlayThreadConfig;
begin
  C := Default(TPlayThreadConfig);
  C.PcmToDsd44 := 256;
  C.PcmToDsd48 := 64;
  AssertEquals(256, PcmToDsdFor(C, 44100));
  AssertEquals(256, PcmToDsdFor(C, 176400));
  AssertEquals('a multiple of 48 kHz', 64, PcmToDsdFor(C, 96000));
  AssertEquals('the rates below 44.1 kHz go with it', 256, PcmToDsdFor(C, 22050));
  C.PcmToDsdBelow := 176400;
  AssertEquals(256, PcmToDsdFor(C, 88200));
  AssertEquals('from the threshold on a file stays PCM', 0, PcmToDsdFor(C, 176400));
  AssertEquals(0, PcmToDsdFor(C, 192000));
  C.PcmToDsd44 := 100;
  AssertEquals('not a DSD rate: off', 0, PcmToDsdFor(C, 44100));
  { and played: a 96 kHz file with the threshold at 96 kHz is PCM }
  WritePatternWav(FDir + 'a.wav', 20000, 96000, 0, 24);
  C := Default(TPlayThreadConfig);
  C.FileName := FDir + 'a.wav';
  C.BufferMs := 50;
  C.StartVolume := 1000;
  C.ToneDirect := True;
  C.PcmToDsd44 := 64;
  C.PcmToDsd48 := 64;
  C.PcmToDsdBelow := 96000;
  FThread := TPlayThread.Create(C);
  FThread.OutputFactory := @FRecorder.CreateOutput;
  FThread.Start;
  AssertTrue('ends', WaitForEnd(END_WAIT_MS));
  CheckNoError;
  AssertEquals('at its own rate', 96000, Integer(FRecorder.Opens(0).Rate));
  AssertFalse('as PCM', FRecorder.Opens(0).IsDoP);
  AssertTrue('bit-perfect', FThread.IsBitPerfect);
end;

initialization
  RegisterTest(TTestPcmToDsdPlayback);

end.
