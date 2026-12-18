{%MainUnit AuMainForm.pas}
{ ==============================================================================
  AulumicNS - AuMainForm_playback.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  AuMainForm_playback.inc - TMainForm: the engine (TPlaybackManager)
  and everything that shows or changes playback:
    InitPlayback, UpdateManagerConfig, UiTimerTick, UpdateTimerPace,
    UpdatePosition, UpdateMeter, UpdateEngineStatus, CheckOpeningUI,
    CheckStallUI, EndOpeningUI, EndStallUI, UpdateBannerNotice, UpdateBanner,
    UpdateRateLine, UpdateDeviceButton, UpdateVolumeUI, UpdateToneButton,
    UpdateModeButtons, IsVolumeLocked, CurrentDeviceName, the manager events
    (ManagerTrackChange ... ManagerBackgroundRequest), PlayPause,
    StopPlayback, NextTrack, PrevTrack, SeekBy, ChangeVolume, ToggleMute,
    ShowTone, ToneChanged, VolumeChanged, VolumeMuted, DeviceClick,
    DevicePick, BannerRate, RatePick, VolumeClick, SeekChange, SeekEnd
  =============================================================================}

{ what the rate line shows, in one string: a change of any of
  it (a restart with other settings, the next track at another rate) shows
  the line again (UiTimerTick) }
function SignalKey(const S: TSignalInfo): string;
begin
  if not S.Valid then Exit('');
  Result := Format('%d|%d|%d|%d|%d|%d|%d|%d', [Ord(S.DoP), Ord(S.NativeDsd), Ord(S.DsdToPcm),
    Ord(S.Resampled), Ord(S.BitPerfect), S.InRate, S.OutRate, S.DownmixFrom]);
end;

{ ---- setup ---- }

procedure TMainForm.InitPlayback;
var
  I, N: Integer;
  Paths: array of string;
begin
  FPlayback := TPlaybackManager.Create;
  FPlayback.OnTrackChange := @ManagerTrackChange;
  FPlayback.OnTrackInfoRefreshed := @ManagerTrackInfoRefreshed;
  FPlayback.OnStateChange := @ManagerStateChange;
  FPlayback.OnModeChange := @ManagerModeChange;
  FPlayback.OnSampleRateError := @ManagerSampleRateError;
  FPlayback.OnBackgroundRequest := @ManagerBackgroundRequest;
  FPlayback.OnStopAfterChange := @ManagerStopAfterChange;
  FPlayback.OnStoppedAfter := @ManagerStoppedAfter;
  if HandleAllocated then FPlayback.NotifyHandle := Handle;
  FEqStore := TEqStore.Create(AppEqDir);
  UpdateManagerConfig;
  InitCustodian;
  { the shuffle / repeat modes of the last session }
  for I := 1 to 3 do
    if Ord(FPlayback.ShuffleMode) <> AppSettings.Data.ShuffleMode then FPlayback.ToggleShuffle;
  for I := 1 to 3 do
    if Ord(FPlayback.RepeatMode) <> AppSettings.Data.RepeatMode then FPlayback.ToggleRepeat;
  UpdateModeButtons;
  UpdateVolumeUI;
  UpdateToneButton;
  UpdateDeviceButton;
  FStatus.StatusText := STATUS_IDLE;
  FUiTimer.Enabled := True;
  AddLog(SafeFormat('%s %s (built %s) started.', [APP_TITLE, GetAppVersion, GetAppBuildDate]), True);
  { the resampler's inner loop on this CPU (AVX or SSE2) }
  AddLog('Resampler: ' + ResampleSimdName + ', long filters by FFT (the output is the same with each)');
  LogDetailed := AppSettings.Data.DetailedLog;
  LogSettingsSummary(AppSettings.Data.Audio);
  MarkLogHead;
  {$IFDEF DEBUG}
  if FShotDir <> '' then Exit;
  {$ENDIF}
  { files given on the command line (Explorer "Open with", a double click) }
  N := 0;
  SetLength(Paths, ParamCount);
  for I := 1 to ParamCount do
    if (ParamStr(I) <> '') and (ParamStr(I)[1] <> '-') then
    begin
      Paths[N] := ParamStr(I);
      Inc(N);
    end;
  SetLength(Paths, N);
  if N > 0 then AddPaths(Paths, True, True);
end;

procedure TMainForm.UpdateManagerConfig;
begin
  if FPlayback = nil then Exit;
  AppSettings.SyncOutputDevice;
  FPlayback.Config := AppSettings.Data.Audio;
  { another device: what was chosen to play through it }
  if CurrentSoundKey <> FSoundKey then ApplySoundForDevice;
  SetPowerThrottlingOptOut(AppSettings.Data.Audio.UseHighResTimer);
  UpdateVolumeUI;
end;

{ ---- the UI timer ---- }

procedure TMainForm.UiTimerTick(Sender: TObject);
begin
  if FShuttingDown or (csDestroying in ComponentState) or (FPlayback = nil) then Exit;
  try
    CheckIncoming;
    CheckOpeningUI;
    CheckStallUI;
    { the "busy" cursor (arrow + hourglass) would stay after an error that
      interrupts the code that resets it (e.g. an access violation on a
      slow NAS): it belongs only to "Opening...", "Waiting for
      drive..." and the drive-wait window }
    if (Screen.Cursor = crAppStart) and (FOpeningSince = 0) and (not FStallShown) and
       (not DriveWaitShowing) then
      Screen.Cursor := crDefault;
    { the same safety net for the hourglass. Every place that
      shows it works on this thread without handling messages and takes it
      away in a finally, so by the time this timer runs none of them is at
      work: an hourglass seen here was left behind (an OldCursor saved while
      another hourglass was up, an error outside a try). FBusyDepth > 0 here
      can only be a BeginBusy that never got its EndBusy: it is cleared too,
      or every later action would end without taking the hourglass away. }
    if Screen.Cursor = crHourGlass then
    begin
      FBusyDepth := 0;
      Screen.Cursor := crDefault;
    end;
    { the reason given to Windows at a shutdown ends with the tag writes }
    if ShutdownBlockActive and
       not ((AppStateManager <> nil) and AppStateManager.HasState(esBackgroundIOBusy)) then
      ClearShutdownBlock;
    FPlayback.Update;
    CheckDataBackup;
    LogCueCodePages;
    { the library: the scan at start (once the window is up), the watcher }
    if not FStartupScanDone then
    begin
      FStartupScanDone := True;
      {$IFDEF DEBUG}
      if FDebugScan then RequestLibraryScan(False, True)
      else if FShotDir = '' then
      {$ENDIF}
        if AppSettings.Data.AutoRescanLibrary and (FLibrary <> nil) and FLibrary.HasScanFolders then
          RequestLibraryScan(False, True);
      { a library of an earlier version: the question whether to rebuild it,
        once this tick is over (it opens a window) }
      if (FLibrary <> nil) and (not ErrorBoxesOff) and FLibrary.NeedsRebuildForWorks then
        Application.QueueAsyncCall(@AskLibraryRebuild, 0);
      { the check for a newer version, when it is switched on }
      if (AppSettings.Data.CheckUpdatesAtStart
          {$IFDEF DEBUG} or Application.HasOption('test-update-as'){$ENDIF}) and (not ErrorBoxesOff)
         {$IFDEF DEBUG} and (FShotDir = ''){$ENDIF} then
      begin
        FUpdateCheck := TUpdateCheck.Create(UpdateOwnVersion);
        FUpdateCheckTick := GetTickCount64;
      end;
      StartRemote;
    end;
    if FRemoteLoaded then
    begin
      CheckRemote;
      RemoteTick;
    end;
    if FUpdateCheck <> nil then CheckUpdateAtStart;    CheckWatcher;
    CheckPlaylistSave;
    CheckSettingsSave;
    CheckSaves;
    { play counting, about once a second (also while minimized) }
    if GetTickCount64 - FPlayCountTick >= 1000 then
    begin
      if FPlayCountTick <> 0 then CountPlay((GetTickCount64 - FPlayCountTick) / 1000);
      FPlayCountTick := GetTickCount64;
    end;
    { (a view shows the position and the meter while the main window is
      minimized or hidden) }
    if (WindowState <> wsMinimized) or (FFull <> nil) or (FMini <> nil) then
    begin
      if FPlStatusDirty then UpdatePlaylistStatus;
      UpdatePosition;
      UpdateWaveform;
      PushNowPosition;
      UpdateMeter;
      if (GetTickCount64 - FLastStatusTick > 1000) or
         ((FPlayback.State = psPlaying) and not FRateShown) then
      begin
        FLastStatusTick := GetTickCount64;
        UpdateEngineStatus;
        { a change of the list that came without a notice }
        if (FPl.EntryCount <> FPlStatusCount) or (FPl.List.SelCount <> FPlStatusSel) then
          FPlStatusDirty := True;
        { also when what the stream does has changed }
        if (FPlayback.State = psPlaying) and
           ((not FRateShown) or (SignalKey(FPlayback.GetSignalInfo) <> FRateKey)) then
          UpdateRateLine;
        { the track that follows (the queue may have changed) }
        UpdateNowViews;
      end
      { four times a second in between (the status line: once a second):
        after a setting that restarts the track
        - Play DSD natively, Lock volume, the output - the rate line, the
        volume icon and the Tone Control follow within a quarter of a second }
      else if (FPlayback.State = psPlaying) and (GetTickCount64 - FKeyTick >= 250) then
      begin
        FKeyTick := GetTickCount64;
        if SignalKey(FPlayback.GetSignalInfo) <> FRateKey then UpdateRateLine;
        UpdateToneHeadroom;
      end;
    end;
  finally
    UpdateTimerPace;
  end;
end;

procedure TMainForm.UpdateTimerPace;
var
  Fast: Boolean;
  NewInterval: Cardinal;
begin
  if FShuttingDown or (FPlayback = nil) then Exit;
  Fast := (FPlayback.State = psPlaying) or FPlayback.HasPendingIO or (FOpeningSince <> 0) or
    FBanner.Meter.Active or FBanner.Spectrum.Active;
  if Fast then NewInterval := UI_TIMER_INTERVAL_MS else NewInterval := UI_TIMER_IDLE_INTERVAL_MS;
  if FUiTimer.Interval <> NewInterval then FUiTimer.Interval := NewInterval;
end;

procedure TMainForm.UpdatePosition;
var
  Prog, Dur: Double;
  Sec: Integer;
begin
  if FPlayback.State in [psPlaying, psPaused] then
  begin
    Prog := FPlayback.GetProgress;
    Dur := FPlayback.GetDuration;
    FTransport.Seek.Enabled := Dur > 0;
    if FTransport.Seek.Dragging then Exit;
    FTransport.Seek.Position := Prog;
    if Dur > 0 then
    begin
      Sec := Trunc(Prog * Dur);
      if Sec <> FLastPlaySec then
      begin
        FLastPlaySec := Sec;
        FTransport.LblPos.Caption := FormatDuration(Sec);
        FTransport.LblTotal.Caption := TotalTimeText(Prog, Dur);
      end;
    end;
  end
  else if FLastPlaySec <> -1 then
  begin
    FLastPlaySec := -1;
    FTransport.Seek.Position := 0;
    FTransport.Seek.Enabled := False;
    FTransport.LblPos.Caption := ZERO_TIME;
    FTransport.LblTotal.Caption := ZERO_TIME;
  end;
end;

{ the tag writer's files: a waveform read steps aside for them }
function WaveFileBusy(const AFile: string): Boolean;
begin
  Result := FileLockRegistry.IsFileBusy(AFile);
end;

{ The seek bar's waveform (setting WaveformSeekBar): the shapes of the
  playing and the following track are read in the background and kept in
  memory, nothing is stored. With the setting off, or nothing playing, no
  file is read for it. }
procedure TMainForm.UpdateWaveform;
var
  Cur, Follow: string;
  It: PQueueItem;
begin
  if FDemoWave <> nil then           // a screenshot shows the made-up shape
  begin
    ShowDemoWave;
    Exit;
  end;
  Cur := '';
  Follow := '';
  if AppSettings.Data.WaveformSeekBar and (FPlayback <> nil) and
     (FPlayback.State in [psPlaying, psPaused]) then
  begin
    It := FPlayback.GetCurrentItem;
    if It <> nil then Cur := It^.FilePath;
    if Cur <> '' then Follow := FPlayback.FollowingPath;
  end;
  if (FWaveSvc = nil) and (Cur <> '') then
  begin
    WaveformFileBusy := @WaveFileBusy;
    FWaveSvc := TWaveformService.Create;
  end;
  if FWaveSvc = nil then Exit;
  { a shape is valid until the service is asked again (Want, Find or Tick may
    free a read that stepped aside): the seek bars get what Find gives now,
    right below, with no message handled in between }
  if (Cur <> FWaveCur) or (Follow <> FWaveNext) then
  begin
    FWaveCur := Cur;
    FWaveNext := Follow;
    FWaveSvc.Want(Cur, Follow);
  end;
  if Cur <> '' then FTransport.Seek.Wave := FWaveSvc.Find(Cur)
  else FTransport.Seek.Wave := nil;
  FTransport.Seek.CheckWave;
  { the full screen view and the mini player show the same shape }
  if FFull <> nil then
  begin
    FFull.Seek.Wave := FTransport.Seek.Wave;
    FFull.Seek.CheckWave;
  end;
  if FMini <> nil then
  begin
    FMini.Seek.Wave := FTransport.Seek.Wave;
    FMini.Seek.CheckWave;
  end;
end;

{ a made-up shape for screenshots and --ui-bench: a song's loudness, quiet
  start, two louder parts, a fade at the end }
procedure TMainForm.ShowDemoWave;
var
  I: Integer;
  T, Env, Pk, Rm: Double;
begin
  if FDemoWave = nil then
  begin
    FDemoWave := TWaveform.Create('', WAVE_COLS);
    for I := 0 to WAVE_COLS - 1 do
    begin
      T := I / WAVE_COLS;
      { a quiet opening, a verse, a loud chorus, a quiet bridge, the last
        chorus and a fade }
      if T < 0.12 then Env := 0.08 + 0.5 * T
      else if T < 0.3 then Env := 0.3
      else if T < 0.45 then Env := 0.85
      else if T < 0.58 then Env := 0.12
      else if T < 0.85 then Env := 0.9
      else Env := 0.9 * (1 - T) / 0.15;
      Env := Env * (0.85 + 0.15 * Sin(I * 0.9) * Sin(I * 0.37));
      if Env < 0.02 then Env := 0.02;
      Rm := Env * (0.32 + 0.06 * Sin(I * 1.7));
      Pk := Env * (0.85 + 0.12 * Sin(I * 2.3));
      FDemoWave.PutColumn(I, Pk, Rm);
    end;
    FDemoWave.Finish;
  end;
  FTransport.Seek.Wave := FDemoWave;
  if FFull <> nil then FFull.Seek.Wave := FDemoWave;
  if FMini <> nil then FMini.Seek.Wave := FDemoWave;
end;

{ The spectrum of what is heard now: the window of samples that ends where
  the slice just shown ends (ATap), analysed and moved towards (rise at once,
  fall slowly), handed to the bars that show it. AHave False: nothing to
  show (a pause, no slices for a while) - the bars fall. }
procedure TMainForm.UpdateSpectrum(AHave: Boolean; ATap: LongInt; AElapsedMs: Double;
  ABanner: Boolean; AFull: TAuSpectrumBars);
var
  B: Integer;
  Rate: Double;
  Ok: Boolean;
begin
  if FSpecAn = nil then
  begin
    FSpecAn := TSpectrumAnalyser.Create(3);
    FSpecAnFine := TSpectrumAnalyser.Create(6);
    SetLength(FSpecBuf, SPECTRUM_N);
  end;
  if FSpecGate = nil then FSpecGate := TSpectrumGate.Create;
  Ok := False;
  Rate := 0;
  if AHave and (ATap <> 0) then
  begin
    { a slice made before the tap was switched on, or in another stream,
      points into samples that are not this moment's }
    if FSpecGate.Allows(ATap) then
      Ok := FPlayback.Engine.ReadSpectrum(ATap, SPECTRUM_N, @FSpecBuf[0], Rate);
  end;
  { the banner's thirds and the full screen's sixths of an octave come from
    the same samples }
  if ABanner then
  begin
    if Ok then FSpecAn.Analyse(@FSpecBuf[0], Rate)
    else if not AHave then FSpecAn.AnalyseNothing;
    FSpecAn.Step(AElapsedMs);
    PassBands(FSpecAn, FBanner.Spectrum);
  end
  else
    FSpecAn.Reset;        // not shown: nothing old is left to fall when it comes back
  if AFull <> nil then
  begin
    if Ok then FSpecAnFine.Analyse(@FSpecBuf[0], Rate)
    else if not AHave then FSpecAnFine.AnalyseNothing;
    FSpecAnFine.Step(AElapsedMs);
    PassBands(FSpecAnFine, AFull);
  end
  else
    FSpecAnFine.Reset;
end;

procedure TMainForm.PassBands(An: TSpectrumAnalyser; ABars: TAuSpectrumBars);
var
  B: Integer;
begin
  SetLength(FSpecLv, An.Bands);
  SetLength(FSpecPk, An.Bands);
  for B := 0 to An.Bands - 1 do
  begin
    FSpecLv[B] := An.Level(B);
    FSpecPk[B] := An.Peak(B);
  end;
  ABars.Active := True;
  ABars.SetBands(FSpecLv, FSpecPk);
end;

{ made-up bands for screenshots and --ui-bench: music's slope down to the
  treble, moving with T }
procedure TMainForm.ShowDemoSpectrum(ABars: TAuSpectrumBars; T: Double);
var
  B, N: Integer;
  L, K: Double;
begin
  N := ABars.RestBands;
  SetLength(FSpecLv, N);
  SetLength(FSpecPk, N);
  K := SPECTRUM_BANDS / N;       // the same curve in sixths as in thirds
  for B := 0 to N - 1 do
  begin
    L := 0.82 - 0.5 * B / N + 0.12 * Sin(B * K * 1.3 + T * 4) * Sin(B * K * 0.4 + T * 1.7);
    if L < 0.05 then L := 0.05;
    if L > 1 then L := 1;
    FSpecLv[B] := L;
    FSpecPk[B] := Math.Min(1.0, L + 0.06 + 0.04 * Sin(B * K * 2.1));
  end;
  ABars.Active := True;
  ABars.SetBands(FSpecLv, FSpecPk);
end;

{ The audio thread measures the peak of every 20 ms of output (meter slices)
  when it hands the audio to the device: in bursts of a buffer, about one
  buffer ahead of what is heard. The slices wait in a FIFO and are shown at
  the pace of real time:
  each tick takes the slices due since the last one (elapsed time / 20 ms)
  and shows their peak; with none due, the last value stays. So the meter
  moves with the music, about in step with the sound.
  Showing every slice at once, and 0 in the ticks in between, would make the
  meter jump up with every burst and fall back in between. }
procedure TMainForm.UpdateMeter;
const
  FIFO_MAX_BACKLOG = 75;     // 1.5 s: the display fell behind (e.g. after a stall)
  FIFO_TRIM_TO     = 50;     // ... then the oldest slices go, down to 1 s
  NO_DATA_FALL_MS  = 1500;   // no slices for this long: the meter falls
  MAX_TICK_MS      = 250;
var
  N, I, Due: Integer;
  L, R: Double;
  HasL, HasR, CL, CR: Boolean;
  PL, PR: Single;
  NowTick, Elapsed: QWord;
  FullMeter: TAuPeakMeter;       // the full screen view's, while it shows one
  FullSpec: TAuSpectrumBars;     // the same for the spectrum
  BannerSpec: Boolean;
  LastTap: LongInt;
begin
  FullMeter := nil;
  FullSpec := nil;
  if (FFull <> nil) and FFull.Meter.Visible then FullMeter := FFull.Meter;
  if (FFull <> nil) and FFull.Spectrum.Visible then FullSpec := FFull.Spectrum;
  BannerSpec := FBanner.ShowMeter and FBanner.Spectrum.Visible;
  { the play thread stores the spectrum's samples only while one is shown;
    when it starts again, a window counts only once it holds new samples }
  if not ((BannerSpec or (FullSpec <> nil)) and (FPlayback.State = psPlaying)) then
  begin
    SpectrumTapOn := False;
    if FSpecGate <> nil then FSpecGate.Reset;
    { hidden: nothing old is left to fall when it is shown again }
    if (FPlayback.State = psPlaying) and (FSpecAn <> nil) then
    begin
      FSpecAn.Reset;
      FSpecAnFine.Reset;
    end;
  end
  else
    SpectrumTapOn := True;
  if not ((FBanner.ShowMeter and FBanner.Meter.Visible) or (FullMeter <> nil) or
    BannerSpec or (FullSpec <> nil)) then Exit;
  {$IFDEF DEBUG}
  { the screenshots keep the demo levels (DemoBanner); --ui-bench drives it }
  if (FShotDir <> '') or (FUiBenchFile <> '') then Exit;
  {$ENDIF}
  if (FPlayback.State = psPlaying) and not FIsCurrentDoP then
  begin
    FPlayback.Engine.ReadPeaks(L, R, HasL, HasR, CL, CR);
    FPlayback.Engine.ReadMeterSlices(FMeterSlices, N);
    if FPlayback.Engine.MeterEpoch <> FMeterEpochSeen then
    begin
      { a seek or a new stream: what was waiting belongs to the old position }
      FMeterEpochSeen := FPlayback.Engine.MeterEpoch;
      FMeterFifoLen := 0;
      FMeterAccMs := 0;
      FMeterNoDataMs := 0;
      N := 0;
      { the spectrum too: a new stream counts its samples from 0 again, and
        after a seek the samples before it are not this moment's }
      if FSpecGate <> nil then FSpecGate.Reset;
    end;
    if FMeterFifoLen + N > Length(FMeterFifo) then SetLength(FMeterFifo, FMeterFifoLen + N + 64);
    for I := 0 to N - 1 do
    begin
      FMeterFifo[FMeterFifoLen] := FMeterSlices[I];
      Inc(FMeterFifoLen);
    end;
    if FMeterFifoLen > FIFO_MAX_BACKLOG then
    begin
      Move(FMeterFifo[FMeterFifoLen - FIFO_TRIM_TO], FMeterFifo[0], FIFO_TRIM_TO * SizeOf(TMeterSlice));
      FMeterFifoLen := FIFO_TRIM_TO;
    end;
    { the slices due since the last tick }
    NowTick := GetTickCount64;
    if (FMeterLastTick = 0) or (NowTick < FMeterLastTick) then Elapsed := UI_TIMER_INTERVAL_MS
    else
    begin
      Elapsed := NowTick - FMeterLastTick;
      if Elapsed > MAX_TICK_MS then Elapsed := MAX_TICK_MS;
    end;
    FMeterLastTick := NowTick;
    FMeterAccMs := FMeterAccMs + Elapsed;
    Due := Trunc(FMeterAccMs / METER_SLICE_MS);
    FMeterAccMs := FMeterAccMs - Due * METER_SLICE_MS;
    if Due > FMeterFifoLen then
    begin
      { not enough yet: show what there is, without building up a debt
        (which would play the next burst out too fast) }
      Due := FMeterFifoLen;
      FMeterAccMs := 0;
    end;
    LastTap := 0;
    if Due > 0 then
    begin
      LastTap := FMeterFifo[Due - 1].TapPos;
      PL := 0;
      PR := 0;
      for I := 0 to Due - 1 do
      begin
        if FMeterFifo[I].PeakL > PL then PL := FMeterFifo[I].PeakL;
        if FMeterFifo[I].PeakR > PR then PR := FMeterFifo[I].PeakR;
      end;
      if FMeterFifoLen > Due then
        Move(FMeterFifo[Due], FMeterFifo[0], (FMeterFifoLen - Due) * SizeOf(TMeterSlice));
      Dec(FMeterFifoLen, Due);
      FMeterLastL := PL;
      FMeterLastR := PR;
      FMeterNoDataMs := 0;
    end
    else
    begin
      if FMeterNoDataMs < NO_DATA_FALL_MS then Inc(FMeterNoDataMs, Integer(Elapsed));
      if FMeterNoDataMs >= NO_DATA_FALL_MS then
      begin
        FMeterLastL := 0;
        FMeterLastR := 0;
      end;
    end;
    FBanner.Meter.Active := True;
    FBanner.Meter.SetLevels(FMeterLastL, FMeterLastR);
    FBanner.Meter.SetClip(CL, CR);           // the red top block
    if FullMeter <> nil then
    begin
      FullMeter.Active := True;
      FullMeter.SetLevels(FMeterLastL, FMeterLastR);
      FullMeter.SetClip(CL, CR);
    end;
    if BannerSpec or (FullSpec <> nil) then
      UpdateSpectrum((Due > 0) or (FMeterNoDataMs < NO_DATA_FALL_MS), LastTap, Elapsed, BannerSpec, FullSpec);
  end
  else if FPlayback.State = psPaused then
  begin
    FMeterLastTick := 0;
    FBanner.Meter.SetLevels(0, 0);           // falls back
    if FullMeter <> nil then FullMeter.SetLevels(0, 0);
    if BannerSpec or (FullSpec <> nil) then
      UpdateSpectrum(False, 0, UI_TIMER_INTERVAL_MS, BannerSpec, FullSpec);
  end
  else if FBanner.Meter.Active or ((FullMeter <> nil) and FullMeter.Active) or
    FBanner.Spectrum.Active or ((FullSpec <> nil) and FullSpec.Active) then
  begin
    if FullMeter <> nil then FullMeter.Active := False;
    FBanner.Spectrum.Active := False;
    if FullSpec <> nil then FullSpec.Active := False;
    if FSpecAn <> nil then FSpecAn.Reset;
    if FSpecAnFine <> nil then FSpecAnFine.Reset;
    FMeterFifoLen := 0;
    FMeterLastTick := 0;
    FMeterAccMs := 0;
    FMeterLastL := 0;
    FMeterLastR := 0;
    FBanner.Meter.Active := False;
  end;
end;

{ the right end of the status line: during playback the processor load, and
  for a while a note when the sound was interrupted or - playing or not - when
  a save has failed. What the stream is and what is done to it is in the
  banner and the Signal Path. }
procedure TMainForm.UpdateEngineStatus;
const
  DROPOUT_NOTE_MS = 10000;
var
  Drops: Integer;
  Si: TSignalInfo;
begin
  if FPlayback.State <> psPlaying then
  begin
    { paused as stopped: a load that no longer moves would only mislead }
    FStatus.EngineText := '';
    FStatus.WarnText := SaveNote;
    Exit;
  end;
  if (FCpuTick = 0) or (GetTickCount64 - FCpuTick >= 1000) then
  begin
    FCpuTick := GetTickCount64;
    FCpuText := Format('%.1f%%', [GetAppCPUUsage]);
  end;
  FStatus.EngineText := 'CPU: ' + FCpuText;
  { the sound was interrupted: said here for a while, as it happens (the
    count starts again with every stream) }
  Si := FPlayback.GetSignalInfo;
  Drops := Si.Dropouts;
  if Drops > FDropsSeen then FDropTick := GetTickCount64;
  FDropsSeen := Drops;
  { the device refused the DSD rate that was asked for: said once, as it
    happens (the banner shows the rate that plays) }
  if Si.PcmToDsdCap <> FDsdCapSeen then
  begin
    FDsdCapSeen := Si.PcmToDsdCap;
    if FDsdCapSeen > 0 then FDsdCapTick := GetTickCount64;
  end;
  FStatus.WarnText := StatusWarnText(SaveNote, Drops,
    (FDropTick <> 0) and (GetTickCount64 - FDropTick < DROPOUT_NOTE_MS),
    FDsdCapSeen, GetTickCount64 - FDsdCapTick < DROPOUT_NOTE_MS);
end;

{ the left end of the status line while nothing else is said there: what
  the playlist holds, or what is selected in it }
procedure TMainForm.UpdatePlaylistStatus;
var
  Sel: TIntArray;
  I, N: Integer;
  Sec, SelSec: Int64;
begin
  FPlStatusDirty := False;
  if (FPl = nil) or (FStatus = nil) then Exit;
  FPlStatusCount := FPl.EntryCount;
  FPlStatusSel := FPl.List.SelCount;
  Sel := FPl.SelectedEntries;
  Sec := 0;
  SelSec := 0;
  N := FPl.EntryCount;
  if Length(Sel) >= 2 then
    for I := 0 to High(Sel) do Inc(SelSec, FPl.Entry(Sel[I]).Seconds)
  else
    for I := 0 to N - 1 do Inc(Sec, FPl.Entry(I).Seconds);
  FStatus.IdleText := PlaylistStatusText(Length(Sel), SelSec, N, Sec);
end;

procedure TMainForm.PlSelChange(Sender: TObject);
begin
  FPlStatusDirty := True;
end;

{ ---- "Opening..." and "Waiting for drive..." ---- }

procedure TMainForm.CheckOpeningUI;
const
  OPENING_GIVE_UP_MS = 30000;
begin
  if FOpeningSince = 0 then Exit;
  if (FPlayback.State = psPlaying) and (FPlayback.Engine.GetOutputRate > 0) then
    EndOpeningUI(True)
  else if ((not FPlayback.IsOpening) and (FPlayback.State <> psPlaying)) or
          (GetTickCount64 - FOpeningSince > OPENING_GIVE_UP_MS) then
    EndOpeningUI(False)
  else if Screen.Cursor = crDefault then
    Screen.Cursor := crAppStart;
end;

procedure TMainForm.CheckStallUI;
const
  STALL_SHOW_MS = 2000;
var
  P: Double;
  NowTick: QWord;
begin
  if (FPlayback.State <> psPlaying) or (FOpeningSince <> 0) or (FPlayback.Engine.GetOutputRate <= 0) then
  begin
    if FStallShown then EndStallUI(False);
    FStallSince := 0;
    Exit;
  end;
  P := FPlayback.Engine.GetProgress;
  NowTick := GetTickCount64;
  if (FStallSince = 0) or (P <> FStallProgress) then
  begin
    if FStallShown then EndStallUI(True);
    { the track moves on: its drive delivers, so a click on a
      cover of the same drive needs no "is it awake?" check (WakeDrives) }
    if FStallSince <> 0 then NoteDriveAnswered(FPlayingPath);
    FStallProgress := P;
    FStallSince := NowTick;
    Exit;
  end;
  if (not FStallShown) and (NowTick - FStallSince >= STALL_SHOW_MS) then
  begin
    FStallShown := True;
    UpdateBannerNotice;
  end;
  if FStallShown and (Screen.Cursor = crDefault) then Screen.Cursor := crAppStart;
end;

procedure TMainForm.EndStallUI(ALog: Boolean);
var
  Elapsed: QWord;
begin
  if not FStallShown then Exit;
  FStallShown := False;
  Elapsed := GetTickCount64 - FStallSince;
  if Screen.Cursor = crAppStart then Screen.Cursor := crDefault;
  if ALog then
    AddLog(SafeFormat(FMT_LOG_PLAYBACK_STALLED, [ExtractFileName(FPlayingPath),
      Integer(Elapsed div 1000), Integer((Elapsed mod 1000) div 100)]));
  UpdateBannerNotice;
  UpdateRateLine;
end;

procedure TMainForm.EndOpeningUI(ADone: Boolean);
const
  SLOW_OPEN_LOG_MS = 1000;
var
  Elapsed: QWord;
begin
  if FOpeningSince = 0 then Exit;
  Elapsed := GetTickCount64 - FOpeningSince;
  FOpeningSince := 0;
  if Screen.Cursor = crAppStart then Screen.Cursor := crDefault;
  if ADone and (Elapsed >= SLOW_OPEN_LOG_MS) then
    AddLog(SafeFormat(FMT_LOG_SLOW_OPEN, [ExtractFileName(FOpeningFile),
      Integer(Elapsed div 1000), Integer((Elapsed mod 1000) div 100)]));
  FOpeningFile := '';
  UpdateBannerNotice;
  UpdateRateLine;
end;

procedure TMainForm.UpdateBannerNotice;
var
  N: string;
begin
  if FStallShown then N := 'Waiting for drive...'
  else if FOpeningSince <> 0 then N := 'Opening...'
  else N := '';
  if N <> FBanner.Notice then
  begin
    FBanner.Notice := N;
    FBanner.Changed;
  end;
end;

{ ---- the banner ---- }

function KHzText(Rate: Integer): string;
begin
  if Rate mod 1000 = 0 then Result := IntToStr(Rate div 1000)
  else Result := FormatFloat('0.0##', Rate / 1000);
end;

procedure TMainForm.UpdateBanner;
var
  M: TAudioMetadata;
  People: TPersonArray;
  E, Idx, Cnt, Total: Integer;
  Data: TBytes;
  B, Before: TGfxBitmap;
  Ext: string;
  St: PUserTrackStats;

begin
  if FPlayingPath = '' then
  begin
    FBanner.Clear;
    Exit;
  end;
  M := FCurrentMeta;
  { another track: the banner fades over to it }
  if FBanner.Title <> M.Title then Before := SnapshotControls(FBanner) else Before := nil;
  FBanner.Playing := True;
  FBanner.Title := M.Title;
  FBanner.Album := M.Album;
  if Trim(M.Genre) <> '' then FBanner.Genre := FormatTagString(M.Genre, 0)
  else FBanner.Genre := LBL_UNKNOWN_GENRE;
  { each person once: the artists, then the performers with their roles
    (the bracket behind a name), then the composers }
  People := nil;
  AddPeople(People, M.AlbumArtist, False);
  AddPeople(People, M.Artist, False);
  AddPeople(People, M.Performer, True);
  AddPeople(People, M.Composer, False, ROLE_COMPOSER);
  FBanner.SetPeople(People);
  { "Track 1 of 8  •  4:33 / 47:17" }
  E := FPl.IndexOfId(FPlayingId);
  FPl.GroupInfo(E, Idx, Cnt, Total);
  if Cnt > 0 then FBanner.Meta := SafeFormat(FMT_TOP_META_TRACK_OF, [Idx, Cnt, M.DurationStr, FormatDuration(Total)])
  else FBanner.Meta := SafeFormat(FMT_TOP_META_TRACK, [M.TrackNumber, M.DurationStr]);
  { source information }
  if FIsCurrentDsd then
  begin
    FBanner.Codec := LBL_CODEC_DSD;
    if M.SampleRate > 0 then FBanner.Resolution := DsdRateName(M.SampleRate)
    else FBanner.Resolution := '';
  end
  else
  begin
    Ext := FormatNameOf(FPlayingPath);
    { an M4A file holds Apple Lossless, or AAC, which has no bit depth }
    if IsM4aFile(FPlayingPath) then
    begin
      if M.BitDepth > 0 then Ext := 'ALAC' else Ext := 'AAC';
    end;
    FBanner.Codec := Ext;
    if (M.BitDepth > 0) and (M.SampleRate > 0) then
      FBanner.Resolution := Format('%d bit / %s kHz', [M.BitDepth, KHzText(M.SampleRate)])
    { a lossy file: its bit rate where the others have a bit depth }
    else if (M.BitrateKbps > 0) and (M.SampleRate > 0) then
      FBanner.Resolution := Format('%d kbps / %s kHz', [M.BitrateKbps, KHzText(M.SampleRate)])
    else if M.SampleRate > 0 then
      FBanner.Resolution := KHzText(M.SampleRate) + ' kHz'
    else
      FBanner.Resolution := '';
  end;
  case M.Channels of
    0: FBanner.Channels := '';
    1: FBanner.Channels := LBL_CHANNELS_MONO;
    2: FBanner.Channels := LBL_CHANNELS_STEREO;
  else
    FBanner.Channels := IntToStr(M.Channels) + ' channels';
  end;
  { the cover: the embedded picture, else the folder's (both read by the
    playback I/O worker, no disk access here) }
  Data := nil;
  if M.HasCover and (Length(M.CoverData) > 0) then Data := M.CoverData
  else if M.FolderInfoValid and (Length(M.FolderCoverData) > 0) then Data := M.FolderCoverData;
  B := nil;
  if Length(Data) > 0 then B := ImageFromBytes(Data, 640);
  FBanner.SetCover(B);
  if B <> nil then
  begin
    FBanner.AmbientColor := CoverAmbientColor(B);
    DisposeBitmap(B);
  end
  else
    FBanner.AmbientColor := 0;
  FBanner.HasBooklet := M.FolderInfoValid and M.FolderHasPDF;
  St := TrackStats(FPlayingPath, M);
  FBanner.Favorite := (St <> nil) and St^.IsFavorite;
  FBanner.Changed;
  CrossFadeFrom(FBanner, Before);
end;

{ the rate line of the banner and the bit-perfect badge
  from what the engine really does (the snapshot of the signal
  path), not from the settings when the track started: they change
  while it plays (the output, "Play DSD natively", resampling DSD), and a
  restart sends no track change. A stale DoP flag would read the 88.2 kHz of
  DSD64 converted to PCM as "DSD32". }
procedure TMainForm.UpdateRateLine;
var
  Si: TSignalInfo;
  Stale: Boolean;
begin
  Si := FPlayback.GetSignalInfo;
  { right after a track change the engine may still describe
    the stream of the track before (the device is reopened for another rate
    or for DSD). Taken as the new track's, a PCM track after DSD would show
    the volume as fixed - and play at 100 % - and DSD after PCM would not, until
    something else updates the volume icon. Such a snapshot is not shown: the
    timer asks again at once (FRateShown stays False). After 3 s whatever the
    engine says counts (a file whose tags give another rate than its audio). }
  Stale := Si.Valid and (GetTickCount64 - FTrackTick < 3000) and
    ((Si.IsDsd <> FIsCurrentDsd) or
     ((not Si.IsDsd) and (FCurrentMeta.SampleRate > 0) and (Si.InRate <> FCurrentMeta.SampleRate)));
  if (FPlayingPath = '') or (FPlayback.State = psStopped) or (not Si.Valid) or (Si.OutRate <= 0) or Stale then
  begin
    FRateShown := False;
    FRateKey := '';
    if (FBanner.RateText <> '') or (FBanner.Badge <> bbNone) then
    begin
      FBanner.RateText := '';
      FBanner.Badge := bbNone;
      FBanner.Changed;
    end;
    Exit;
  end;
  { the rate menu and the tone control's note follow the stream as well }
  { everything on the main window that depends on "DSD goes
    out as DSD" follows together: the Tone Control and its button, and the
    volume (fixed at 100 % or not) }
  if FIsCurrentDoP <> SignalDsdAsDsd(Si) then
  begin
    FIsCurrentDoP := SignalDsdAsDsd(Si);
    UpdateToneButton;
    UpdateVolumeUI;
  end;
  FIsCurrentDsdToPcm := Si.DsdToPcm;
  { the Tone Control's curve is that of the filters at this rate }
  { (PCM on its way to DSD passes the tone control at the converter's rate) }
  if (FTone <> nil) and Si.PcmToDsd then FTone.SetCurveRate(PCM_TO_DSD_INPUT_RATE)
  else if (FTone <> nil) and not FIsCurrentDoP then FTone.SetCurveRate(Si.OutRate);
  FLastBitPerfect := Si.BitPerfect;
  FRateKey := SignalKey(Si);
  FBanner.RateText := SignalRateLine(Si);
  if Si.BitPerfect then FBanner.Badge := bbBitPerfect else FBanner.Badge := bbProcessed;
  FRateShown := True;
  FBanner.Changed;
end;

{ ---- device ---- }

function TMainForm.CurrentDeviceName: string;
var
  L: TStringList;
  I, P, DefIdx: Integer;
  Id: string;
begin
  Result := LBL_UNKNOWN_DEVICE;
  L := TStringList.Create;
  try
    if AppSettings.Data.OutputApi = 1 then
    begin
      TAudioEngine.EnumerateAsioDevices(L);
      Id := AppSettings.Data.AsioDriverID;
      for I := 0 to L.Count - 1 do
      begin
        P := Pos('|', L[I]);
        if (P > 0) and SameText(Copy(L[I], P + 1, MaxInt), Id) then Exit(Copy(L[I], 1, P - 1));
      end;
      if (Id = '') and (L.Count > 0) then
      begin
        { no driver chosen yet: the first one }
        P := Pos('|', L[0]);
        AppSettings.Data.AsioDriverID := Copy(L[0], P + 1, MaxInt);
        AppSettings.SyncOutputDevice;
        Exit(Copy(L[0], 1, P - 1));
      end;
      if L.Count = 0 then Result := 'No ASIO driver';
    end
    else
    begin
      TAudioEngine.EnumerateDevices(L, DefIdx);
      Id := AppSettings.Data.WasapiDeviceID;
      for I := 0 to L.Count - 1 do
      begin
        P := Pos('|', L[I]);
        if (P > 0) and SameText(Copy(L[I], P + 1, MaxInt), Id) then Exit(CleanDeviceName(Copy(L[I], 1, P - 1)));
      end;
      { the configured DAC is switched off or unplugged: keep it and show its name }
      if Id <> '' then
      begin
        Result := TAudioEngine.GetDeviceFriendlyName(Id);
        if Result <> '' then Result := CleanDeviceName(Result) else Result := LBL_UNKNOWN_DEVICE;
      end
      else if (DefIdx >= 0) and (DefIdx < L.Count) then
      begin
        P := Pos('|', L[DefIdx]);
        AppSettings.Data.WasapiDeviceID := Copy(L[DefIdx], P + 1, MaxInt);
        AppSettings.SyncOutputDevice;
        Result := CleanDeviceName(Copy(L[DefIdx], 1, P - 1));
      end;
    end;
  finally
    L.Free;
  end;
end;

procedure TMainForm.UpdateDeviceButton;
begin
  if AppSettings.Data.OutputApi = 1 then FTransport.BtnDevice.Icon := icBolt
  else FTransport.BtnDevice.Icon := icHeadphones;
  FTransport.SetDeviceName(CurrentDeviceName);
end;

procedure TMainForm.DeviceClick(Sender: TObject);
var
  L: TStringList;
  I, P, DefIdx: Integer;
  It: TAuMenuItem;
  Id: string;
  ChosenListed: Boolean;
begin
  FDeviceMenu.Free;
  FDeviceMenu := TAuMenu.Create;
  FDeviceIds.Clear;
  L := TStringList.Create;
  try
    It := FDeviceMenu.Add('WASAPI exclusive', nil, icHeadphones);
    It.Enabled := False;
    TAudioEngine.EnumerateDevices(L, DefIdx);
    ChosenListed := False;
    for I := 0 to L.Count - 1 do
    begin
      P := Pos('|', L[I]);
      if P = 0 then Continue;
      Id := Copy(L[I], P + 1, MaxInt);
      It := FDeviceMenu.Add(CleanDeviceName(Copy(L[I], 1, P - 1)), @DevicePick);
      It.Tag := FDeviceIds.Add('0|' + Id);
      It.Checked := (AppSettings.Data.OutputApi = 0) and SameText(Id, AppSettings.Data.WasapiDeviceID);
      if SameText(Id, AppSettings.Data.WasapiDeviceID) then ChosenListed := True;
    end;
    { the chosen WASAPI device also when Windows does not list
      it as active, as Preferences does: during native DSD over ASIO the DAC's
      WASAPI device is gone (without this entry the menu could have no WASAPI
      device then, and no way back). Picking it stops ASIO; the new stream
      waits for the device to come back (TPlayThreadConfig.SettleMs). }
    Id := AppSettings.Data.WasapiDeviceID;
    if (not ChosenListed) and (Id <> '') then
    begin
      It := FDeviceMenu.Add(DeviceNameForID(0, Id), @DevicePick);
      It.Tag := FDeviceIds.Add('0|' + Id);
      It.Checked := AppSettings.Data.OutputApi = 0;
    end
    else if (not ChosenListed) and (FDeviceIds.Count = 0) then
    begin
      It := FDeviceMenu.Add('No WASAPI device found', nil);
      It.Enabled := False;
    end;
    FDeviceMenu.AddSeparator;
    It := FDeviceMenu.Add('ASIO', nil, icBolt);
    It.Enabled := False;
    TAudioEngine.EnumerateAsioDevices(L);
    if L.Count = 0 then
    begin
      It := FDeviceMenu.Add('No ASIO driver installed', nil);
      It.Enabled := False;
    end;
    for I := 0 to L.Count - 1 do
    begin
      P := Pos('|', L[I]);
      if P = 0 then Continue;
      Id := Copy(L[I], P + 1, MaxInt);
      It := FDeviceMenu.Add(Copy(L[I], 1, P - 1), @DevicePick);
      It.Tag := FDeviceIds.Add('1|' + Id);
      It.Checked := (AppSettings.Data.OutputApi = 1) and SameText(Id, AppSettings.Data.AsioDriverID);
    end;
  finally
    L.Free;
  end;
  FTransport.BtnDevice.Dropped := True;
  FDeviceMenu.PopupBelow(FTransport.BtnDevice, True);
  FTransport.BtnDevice.Dropped := False;
end;

procedure TMainForm.DevicePick(Sender: TObject);
var
  S: string;
  Api: Integer;
begin
  S := FDeviceIds[TAuMenuItem(Sender).Tag];
  Api := StrToIntDef(Copy(S, 1, 1), 0);
  Delete(S, 1, 2);
  if (Api = AppSettings.Data.OutputApi) and
     SameText(S, AppSettings.Data.Audio.DeviceID) then Exit;
  AppSettings.Data.OutputApi := Api;
  if Api = 1 then AppSettings.Data.AsioDriverID := S else AppSettings.Data.WasapiDeviceID := S;
  UpdateManagerConfig;
  UpdateDeviceButton;
  if Api = 1 then AddLog('[Output] ASIO driver: ' + CurrentDeviceName)
  else AddLog('[Output] WASAPI device: ' + CurrentDeviceName);
  if FPlayback.State <> psStopped then
  begin
    FPlayback.RestartCurrent;
    FRateShown := False;
  end;
end;

{ ---- the output rate (resampling target) from the banner ---- }

procedure TMainForm.BannerRate(Sender: TObject; ScreenPt: TPoint);
var
  It: TAuMenuItem;
  Base, I, DsdRate: Integer;
  Rates: TRateArray;
  Is44: Boolean;
  A: TManagerConfig;
begin
  if FPlayingPath = '' then Exit;
  A := AppSettings.Data.Audio;
  FRateMenu.Free;
  FRateMenu := TAuMenu.Create;
  if FIsCurrentDoP or (FIsCurrentDsdToPcm and A.DisableResampleForDSD) then
  begin
    if FCurrentMeta.SampleRate > 0 then DsdRate := DsdMultiple(FCurrentMeta.SampleRate) else DsdRate := 64;
    if FIsCurrentDoP then It := FRateMenu.Add(SafeFormat(FMT_MENU_DSD_DOP, [DsdRate]), nil, icWave)
    else It := FRateMenu.Add(SafeFormat(FMT_MENU_DSD_PCM, [DsdRate]), nil, icWave);
    It.Enabled := False;
    FRateMenu.Popup(ScreenPt.X, ScreenPt.Y);
    Exit;
  end;
  Base := SampleRateFamily(FCurrentMeta.SampleRate);
  Is44 := Base = RATE_FAMILY_44K;
  FRateMenu44 := Is44;
  It := FRateMenu.Add(LBL_MENU_NATIVE_RATE, @RatePick);
  It.Tag := 0;
  It.Checked := not A.ResamplePCM;
  FRateMenu.AddSeparator;
  Rates := TargetRateChoices(Base);
  for I := 0 to High(Rates) do
  begin
    { (the DSD rates behind a line of their own) }
    if IsDsdTargetRate(Rates[I]) then
    begin
      if (I > 0) and not IsDsdTargetRate(Rates[I - 1]) then FRateMenu.AddSeparator;
      It := FRateMenu.Add(TargetRateName(Rates[I]), @RatePick);
    end
    else if Rates[I] mod 1000 > 0 then It := FRateMenu.Add(SafeFormat(FMT_RATE_KHZ_DEC, [Rates[I] / 1000.0]), @RatePick)
    else It := FRateMenu.Add(SafeFormat(FMT_RATE_KHZ_INT, [Rates[I] div 1000]), @RatePick);
    It.Tag := Rates[I];
    if A.ResamplePCM then
      It.Checked := (Is44 and (A.TargetSampleRate44 = Rates[I])) or ((not Is44) and (A.TargetSampleRate48 = Rates[I]));
  end;
  FRateMenu.Popup(ScreenPt.X, ScreenPt.Y);
end;

procedure TMainForm.RatePick(Sender: TObject);
var
  R: Integer;
begin
  R := TAuMenuItem(Sender).Tag;
  if R = 0 then AppSettings.Data.Audio.ResamplePCM := False
  else
  begin
    AppSettings.Data.Audio.ResamplePCM := True;
    { the family is that of the track the menu was opened for: a DSD rate
      is offered to both and says nothing about it }
    if FRateMenu44 then AppSettings.Data.Audio.TargetSampleRate44 := R
    else AppSettings.Data.Audio.TargetSampleRate48 := R;
  end;
  UpdateManagerConfig;
  if FPlayback.State <> psStopped then
  begin
    FPlayback.RestartCurrent;
    FRateShown := False;
  end;
end;

{ ---- volume ---- }

function TMainForm.IsVolumeLocked: Boolean;
begin
  Result := AppSettings.Data.Audio.VolumeLocked or FIsCurrentDoP;
end;

procedure TMainForm.UpdateVolumeUI;
var
  V: Integer;
begin
  V := AppSettings.Data.Volume;
  if FPlayback <> nil then
  begin
    if IsVolumeLocked then FPlayback.SetVolume(1000)
    else if AppSettings.Data.Muted then FPlayback.SetVolume(0)
    else FPlayback.SetVolume(V);
  end;
  FTransport.SetVolumeDisplay(V / 1000, AppSettings.Data.Muted and not IsVolumeLocked, IsVolumeLocked);
  if FMini <> nil then FMini.SetVolumeDisplay(V / 1000, AppSettings.Data.Muted and not IsVolumeLocked);
end;

procedure TMainForm.ChangeVolume(Delta: Integer);
begin
  if IsVolumeLocked then Exit;
  AppSettings.Data.Volume := EnsureRange(AppSettings.Data.Volume + Delta, 0, 1000);
  AppSettings.Data.Muted := False;
  UpdateVolumeUI;
end;

procedure TMainForm.ToggleMute;
begin
  if IsVolumeLocked then Exit;
  AppSettings.Data.Muted := not AppSettings.Data.Muted;
  UpdateVolumeUI;
end;

procedure TMainForm.VolumeClick(Sender: TObject);
var
  Txt: string;
begin
  { a popup frees itself when it closes (TAuPopup: caFree);
    VolumePopupClosed forgets it then. Otherwise FVolPopup would keep
    pointing at the freed popup and the next click would use it: an access
    violation as soon as its memory has been reused. }
  if FVolPopup = nil then
  begin
    FVolPopup := TVolumePopup.CreateVolume(Self);
    FVolPopup.OnVolume := @VolumeChanged;
    FVolPopup.OnMute := @VolumeMuted;
    FVolPopup.OnClosed := @VolumePopupClosed;
  end;
  if FIsCurrentDoP then Txt := 'DSD is sent as DSD: the volume is fixed at 100 %.'
  else Txt := 'Locked to 100 % (Preferences > Volume): bit-perfect.';
  FVolPopup.Setup(AppSettings.Data.Volume / 1000, AppSettings.Data.Muted, IsVolumeLocked, Txt);
  if FMini <> nil then FVolPopup.ShowNear(FMini.BtnVolume)
  else FVolPopup.ShowNear(FTransport.BtnVolume);
end;

procedure TMainForm.VolumePopupClosed(Sender: TObject);
begin
  if FVolPopup = Sender then FVolPopup := nil;
end;

procedure TMainForm.VolumeChanged(Sender: TObject; AVolume: Double);
begin
  AppSettings.Data.Volume := EnsureRange(Round(AVolume * 1000), 0, 1000);
  UpdateVolumeUI;
end;

procedure TMainForm.VolumeMuted(Sender: TObject);
begin
  ToggleMute;
end;

{ ---- tone control ---- }

const
  TONE_BUTTON_HINT = 'EQ (Ctrl+T)';

procedure TMainForm.UpdateToneButton;
var
  A: TManagerConfig;
  EqOn: Boolean;
  Feed: Integer;
begin
  A := AppSettings.Data.Audio;
  { not lit while DSD goes out as DSD (it does not apply), and
    the Tone Control window follows; lit by the equalizer as by the tone
    control, and its hint names the profile }
  EqOn := (FPlayback <> nil) and FPlayback.EqualizerOn;
  FTransport.BtnTone.Active := (not FIsCurrentDoP) and
    ((EqOn and not EqDoesNothing(FPlayback.EqualizerProfile, 48000)) or
     ((not A.ToneDirect) and not EqOn and
      ((A.ToneBassDB <> 0) or (A.ToneLowMidDB <> 0) or (A.ToneMidDB <> 0) or (A.ToneHighMidDB <> 0) or
       (A.ToneTrebleDB <> 0))));
  { the button opens the window; the arrow beside it says what plays }
  FTransport.BtnTone.Hint := TONE_BUTTON_HINT;
  Feed := 0;
  if EqOn then Feed := FPlayback.EqualizerProfile.Crossfeed;
  FTransport.BtnToneMenu.Hint := SoundHintText(FCompareMode >= 0, EqOn, (not A.ToneDirect) and not EqOn,
    FPlayback.EqualizerName, Feed);
  if FTone <> nil then FTone.SetDsdNote(FIsCurrentDoP);
  UpdateToneHeadroom;
end;

{ the Tone Control shows what the automatic headroom takes off
  at the moment (a boost raises the peaks, so the level comes down): from the
  play thread's snapshot, four times a second while the window is open }
procedure TMainForm.UpdateToneHeadroom;
var
  Si: TSignalInfo;
  Db: Double;
begin
  if (FTone = nil) or not FTone.Visible then Exit;
  Db := 0.0;
  if (FPlayback <> nil) and (FPlayback.State <> psStopped) then
  begin
    Si := FPlayback.GetSignalInfo;
    if Si.Valid and Si.HeadroomOn and not (Si.DoP or Si.NativeDsd) then Db := Si.HeadroomDB;
  end;
  FTone.SetHeadroom(Db);
end;

procedure TMainForm.ShowTone;
var
  T: TToneState;
  C: TSoundChoice;
  Si: TSignalInfo;
  TL, TT, TW, TH: Integer;
begin
  if FTone = nil then
  begin
    FTone := TAuToneForm.CreateTone(Self);
    FTone.OnChange := @ToneChanged;
    FTone.OnPresetsChange := @TonePresetsChanged;
    FTone.OnSoundChange := @ToneSoundChanged;
    FTone.OnProfileRenamed := @ToneProfileRenamed;
    FTone.Store := FEqStore;
    FTone.SetPresets(AppSettings.Data.TonePresets);
    if AppSettings.Data.ToneWinLeft <> VAL_UNINITIALIZED_POS then
    begin
      { where it was, but wholly on a monitor that is there now (with the
        size the window has at this scaling) }
      TL := AppSettings.Data.ToneWinLeft;
      TT := AppSettings.Data.ToneWinTop;
      TW := FTone.Width;
      TH := FTone.Height;
      FitWindowToWorkAreas(MonitorWorkAreas, TL, TT, TW, TH);
      FTone.Position := poDesigned;
      FTone.Left := TL;
      FTone.Top := TT;
    end;
  end;
  if FTone.Visible then
  begin
    FTone.Hide;
    Exit;
  end;
  T := ToneStateFromSettings;
  FTone.SetValues(T);
  C := ShownSoundChoice;
  FTone.SetDeviceName(CurrentDeviceName);
  FTone.SetSound(C.Mode, C.Profile);
  FTone.SetDsdNote(FIsCurrentDoP);
  Si := FPlayback.GetSignalInfo;
  if Si.Valid and (Si.OutRate > 0) and (FPlayback.State <> psStopped) and not (Si.DoP or Si.NativeDsd) then
    FTone.SetCurveRate(Si.OutRate);
  FTone.Show;
  UpdateToneHeadroom;
end;

{ a preset was saved, renamed or deleted in the Tone Control }
procedure TMainForm.TonePresetsChanged(Sender: TObject);
begin
  AppSettings.Data.TonePresets := FTone.Presets;
end;

{ the tone control as the settings hold it }
function TMainForm.ToneStateFromSettings: TToneState;
var
  A: TManagerConfig;
begin
  Result := Default(TToneState);
  A := AppSettings.Data.Audio;
  Result.DirectMode := A.ToneDirect;
  Result.BassDB := A.ToneBassDB;
  Result.LowMidDB := A.ToneLowMidDB;
  Result.MidDB := A.ToneMidDB;
  Result.HighMidDB := A.ToneHighMidDB;
  Result.TrebleDB := A.ToneTrebleDB;
  Result.BassHz := A.ToneBassHz;
  Result.LowMidHz := A.ToneLowMidHz;
  Result.MidHz := A.ToneMidHz;
  Result.HighMidHz := A.ToneHighMidHz;
  Result.TrebleHz := A.ToneTrebleHz;
  Result.LowMidWidth := A.ToneLowMidWidth;
  Result.MidWidth := A.ToneMidWidth;
  Result.HighMidWidth := A.ToneHighMidWidth;
end;

procedure TMainForm.ToneChanged(Sender: TObject);
begin
  ApplyToneState(FTone.Values);
end;

{ A new setting of the tone control: into the settings and the engine (it
  glides there), the tone button follows. The Tone Control window is told
  when the change did not come from it (the remote control). }
procedure TMainForm.ApplyToneState(const T: TToneState; AFromOutside: Boolean);
var
  C: TSoundChoice;
  NewMode: Integer;
begin
  { the tone control switched on (the remote control) takes the equalizer's
    place; switched off it leaves the equalizer alone }
  C := CurrentSoundChoice;
  NewMode := SoundModeAfterTone(C.Mode, not T.DirectMode);
  if NewMode <> C.Mode then
  begin
    SetSoundChoice(AppSettings.Data.SoundChoices, CurrentSoundKey, NewMode, '');
    if (C.Mode = SOUND_EQ) and (FPlayback <> nil) then
      FPlayback.SetEqualizer(FPlayback.EqualizerProfile, False, FPlayback.EqualizerName);
    if AFromOutside and (FTone <> nil) then FTone.SetSound(NewMode, CurrentSoundChoice.Profile);
  end;
  if AFromOutside and (FTone <> nil) then FTone.SetValues(T);
  AppSettings.Data.Audio.ToneDirect := T.DirectMode;
  AppSettings.Data.Audio.ToneBassDB := T.BassDB;
  AppSettings.Data.Audio.ToneLowMidDB := T.LowMidDB;
  AppSettings.Data.Audio.ToneMidDB := T.MidDB;
  AppSettings.Data.Audio.ToneHighMidDB := T.HighMidDB;
  AppSettings.Data.Audio.ToneTrebleDB := T.TrebleDB;
  AppSettings.Data.Audio.ToneBassHz := T.BassHz;
  AppSettings.Data.Audio.ToneLowMidHz := T.LowMidHz;
  AppSettings.Data.Audio.ToneMidHz := T.MidHz;
  AppSettings.Data.Audio.ToneHighMidHz := T.HighMidHz;
  AppSettings.Data.Audio.ToneTrebleHz := T.TrebleHz;
  AppSettings.Data.Audio.ToneLowMidWidth := T.LowMidWidth;
  AppSettings.Data.Audio.ToneMidWidth := T.MidWidth;
  AppSettings.Data.Audio.ToneHighMidWidth := T.HighMidWidth;
  if FPlayback <> nil then
  begin
    FPlayback.SetToneControl(T);
    FPlayback.Config := AppSettings.Data.Audio;
  end;
  UpdateToneButton;
end;

{ ---- what plays through the device: off, tone control or equalizer ---- }

function TMainForm.CurrentSoundKey: string;
begin
  Result := SoundDeviceKey(AppSettings.Data.OutputApi, AppSettings.Data.Audio.DeviceID);
end;

{ the device's remembered choice; a device nobody chose for has the tone
  control as its own switch says }
function TMainForm.CurrentSoundChoice: TSoundChoice;
begin
  Result := SoundChoiceFor(AppSettings.Data.SoundChoices, CurrentSoundKey, not AppSettings.Data.Audio.ToneDirect);
end;

{ AMode with the profile into the engine (the tone control is off unless it
  is the mode; its own settings are kept), the tone button follows.
  ARecord: remembered for the device in use. }
procedure TMainForm.ApplySound(AMode: Integer; const AProfileName: string; const AProfile: TEqProfile;
  ARecord: Boolean);
var
  T: TToneState;
begin
  if ARecord then
  begin
    SetSoundChoice(AppSettings.Data.SoundChoices, CurrentSoundKey, AMode, AProfileName);
    FCompareMode := -1;
  end;
  T := ToneStateFromSettings;
  T.DirectMode := AMode <> SOUND_TONE;
  AppSettings.Data.Audio.ToneDirect := T.DirectMode;
  if FPlayback <> nil then
  begin
    FPlayback.SetToneControl(T);
    FPlayback.Config := AppSettings.Data.Audio;
    FPlayback.SetEqualizer(AProfile, AMode = SOUND_EQ, AProfileName);
  end;
  UpdateToneButton;
end;

{ the device in use changed (or the program starts): its choice, with its
  profile read from the store - a profile that cannot be read plays nothing }
procedure TMainForm.ApplySoundForDevice;
var
  C: TSoundChoice;
  P: TEqProfile;
  Why: string;
begin
  FSoundKey := CurrentSoundKey;
  FCompareMode := -1;
  C := CurrentSoundChoice;
  P := EqFlatProfile;
  if (C.Mode = SOUND_EQ) and ((C.Profile = '') or (FEqStore = nil) or not FEqStore.Load(C.Profile, P, Why)) then
  begin
    if C.Profile <> '' then AddLog('[Equalizer] The profile "' + C.Profile + '" cannot be read: ' + Why);
    P := EqFlatProfile;
  end;
  ApplySound(C.Mode, C.Profile, P, False);
  if (FTone <> nil) and FTone.Visible then
  begin
    FTone.SetDeviceName(CurrentDeviceName);
    FTone.SetSound(C.Mode, C.Profile);
  end;
end;

{ the mode, the profile or its filters changed in the Tone Control }
procedure TMainForm.ToneSoundChanged(Sender: TObject);
begin
  if FTone = nil then Exit;
  ApplySound(FTone.SoundMode, FTone.ProfileName, FTone.Profile, True);
end;

{ a profile was renamed or deleted: the devices that chose it follow }
procedure TMainForm.ToneProfileRenamed(Sender: TObject; const AOld, ANew: string);
begin
  RenameInSoundChoices(AppSettings.Data.SoundChoices, AOld, ANew);
end;

{ ---- the quick choice ---- }

{ what plays now: the device's choice, or Off while it is compared with off }
function TMainForm.ShownSoundChoice: TSoundChoice;
begin
  Result := CurrentSoundChoice;
  if FCompareMode >= 0 then Result.Mode := SOUND_OFF;
end;

{ Off, Tone control, the profiles of the store (the one that plays ticked),
  Compare with off; AWithWindow: the Tone Control window last }
procedure TMainForm.FillSoundMenu(M: TAuMenu; AWithWindow: Boolean);
var
  C: TSoundChoice;
  I: Integer;
  It: TAuMenuItem;
begin
  if M = nil then Exit;
  M.Clear;
  C := ShownSoundChoice;
  It := M.Add('Off', @SoundPickOff);
  It.Checked := C.Mode = SOUND_OFF;
  It := M.Add('5-band EQ', @SoundPickTone);
  It.Checked := C.Mode = SOUND_TONE;
  M.AddSeparator;
  FSoundNames.Clear;
  if FEqStore <> nil then FEqStore.List(FSoundNames);
  for I := 0 to FSoundNames.Count - 1 do
  begin
    It := M.Add(FSoundNames[I], @SoundPickProfile, icNone, '', I);
    It.Checked := (C.Mode = SOUND_EQ) and SameText(FSoundNames[I], C.Profile);
  end;
  if FSoundNames.Count = 0 then
  begin
    It := M.Add('No parametric EQ profiles yet', nil);
    It.Enabled := False;
  end;
  M.AddSeparator;
  It := M.Add('Compare with off', @MnCompare, icNone, 'Ctrl+Shift+T');
  It.Checked := FCompareMode >= 0;
  It.Enabled := (FCompareMode >= 0) or (C.Mode <> SOUND_OFF);
  if AWithWindow then M.Add('EQ...', @ToneClick, icSliders, 'Ctrl+T');
end;

procedure TMainForm.ToneMenuClick(Sender: TObject);
begin
  FreeAndNil(FToneMenu);
  FToneMenu := TAuMenu.Create;
  FillSoundMenu(FToneMenu, True);
  FToneMenu.PopupBelow(FTransport.BtnToneMenu, True);
end;

{ a right-click on the Tone Control button (or the menu key while it has the
  focus): the same menu }
procedure TMainForm.ToneContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
begin
  Handled := True;
  FreeAndNil(FToneMenu);
  FToneMenu := TAuMenu.Create;
  FillSoundMenu(FToneMenu, True);
  if (MousePos.X < 0) and (MousePos.Y < 0) then FToneMenu.PopupBelow(FTransport.BtnTone)
  else FToneMenu.PopupAtCursor;
end;

{ the right-click menu of the seek bars (main window, full screen view, mini
  player): Stop after current track, and two switches of how the bar shows
  the track }
procedure TMainForm.SeekContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
var
  It: TAuMenuItem;
begin
  Handled := True;
  FreeAndNil(FSeekMenu);
  FSeekMenu := TAuMenu.Create;
  It := FSeekMenu.Add('Stop after current track', @MnStopAfter, icNone, 'Ctrl+E');
  It.Checked := (FPlayback <> nil) and FPlayback.StopAfterCurrent;
  FSeekMenu.AddSeparator;
  It := FSeekMenu.Add('Waveform in the seek bar', @MnViewWaveform);
  It.Checked := AppSettings.Data.WaveformSeekBar;
  It := FSeekMenu.Add('Show remaining time', @MnSeekRemaining);
  It.Checked := AppSettings.Data.ShowRemainingTime;
  { the menu key or Shift+F10: below the bar }
  if (MousePos.X < 0) and (MousePos.Y < 0) and (Sender is TControl) then
    FSeekMenu.PopupBelow(TControl(Sender))
  else
    FSeekMenu.PopupAtCursor;
end;


procedure TMainForm.MnSeekRemaining(Sender: TObject);
begin
  AppSettings.Data.ShowRemainingTime := not AppSettings.Data.ShowRemainingTime;
  FLastPlaySec := -2;     // the times are written anew
  UpdatePosition;
  PushNowPosition;
end;

{ the time right of the seek bar: the track's length, or what is left of it
  with a minus in front (Show remaining time); position + rest = length }
function TMainForm.TotalTimeText(AProg, ADur: Double): string;
begin
  if AppSettings.Data.ShowRemainingTime then
    Result := '-' + FormatDuration(RemainingSeconds(AProg, ADur))
  else
    Result := FormatDuration(Round(ADur));
end;

procedure TMainForm.SoundPickOff(Sender: TObject);
begin
  SoundPicked(SOUND_OFF, '');
end;

procedure TMainForm.SoundPickTone(Sender: TObject);
begin
  SoundPicked(SOUND_TONE, '');
end;

procedure TMainForm.SoundPickProfile(Sender: TObject);
var
  I: Integer;
begin
  I := TAuMenuItem(Sender).Tag;
  if (I < 0) or (I >= FSoundNames.Count) then Exit;
  SoundPicked(SOUND_EQ, FSoundNames[I]);
end;

{ a choice from a menu: remembered for the device, heard at once, and the
  Tone Control window shows it }
procedure TMainForm.SoundPicked(AMode: Integer; const AProfileName: string);
var
  P: TEqProfile;
  Why: string;
begin
  P := EqFlatProfile;
  if AMode = SOUND_EQ then
    if (FEqStore = nil) or not FEqStore.Load(AProfileName, P, Why) then
    begin
      AuMessage('The profile "' + AProfileName + '" cannot be read: ' + Why, amError, abOK, 'Parametric EQ');
      Exit;
    end;
  ApplySound(AMode, AProfileName, P, True);
  if (FTone <> nil) and FTone.Visible then FTone.SetSound(AMode, CurrentSoundChoice.Profile);
end;

{ Ctrl+Shift+T: what plays is switched off for a moment, and on again - to
  hear what it does. Nothing is remembered as the device's choice; any other
  choice ends the comparison. }
procedure TMainForm.MnCompare(Sender: TObject);
var
  C: TSoundChoice;
  M: Integer;
  N, Why: string;
  P: TEqProfile;
begin
  if FCompareMode >= 0 then
  begin
    M := FCompareMode;
    N := FCompareProfile;
    FCompareMode := -1;
    P := EqFlatProfile;
    if (M = SOUND_EQ) and ((FEqStore = nil) or not FEqStore.Load(N, P, Why)) then P := EqFlatProfile;
    ApplySound(M, N, P, False);
  end
  else
  begin
    C := CurrentSoundChoice;
    if C.Mode = SOUND_OFF then Exit;
    { (remembered first: a device nobody chose for keeps its tone control
      across a restart in the middle of a comparison) }
    SetSoundChoice(AppSettings.Data.SoundChoices, CurrentSoundKey, C.Mode, C.Profile);
    FCompareMode := C.Mode;
    FCompareProfile := C.Profile;
    ApplySound(SOUND_OFF, C.Profile, EqFlatProfile, False);
  end;
  if (FTone <> nil) and FTone.Visible then FTone.SetSound(ShownSoundChoice.Mode, CurrentSoundChoice.Profile);
end;

{ ---- shuffle / repeat ---- }

procedure TMainForm.UpdateModeButtons;
begin
  if FPlayback = nil then Exit;
  case FPlayback.ShuffleMode of
    smTrack: begin FTransport.BtnShuffle.Active := True; FTransport.BtnShuffle.ShowDot := False; FTransport.BtnShuffle.Hint := HINT_SHUFFLE_TRACKS; end;
    smAlbum: begin FTransport.BtnShuffle.Active := True; FTransport.BtnShuffle.ShowDot := True; FTransport.BtnShuffle.Hint := HINT_SHUFFLE_ALBUMS; end;
  else
    begin FTransport.BtnShuffle.Active := False; FTransport.BtnShuffle.ShowDot := False; FTransport.BtnShuffle.Hint := HINT_SHUFFLE_OFF; end;
  end;
  FTransport.BtnShuffle.Invalidate;
  case FPlayback.RepeatMode of
    rmAll: FTransport.SetRepeatMode(1);
    rmOne: FTransport.SetRepeatMode(2);
  else
    FTransport.SetRepeatMode(0);
  end;
  case FPlayback.RepeatMode of
    rmAll: FTransport.BtnRepeat.Hint := HINT_REPEAT_ALL;
    rmOne: FTransport.BtnRepeat.Hint := HINT_REPEAT_TRACK;
  else
    FTransport.BtnRepeat.Hint := HINT_REPEAT_OFF;
  end;
end;

{ ---- the manager's events ---- }

procedure TMainForm.ManagerTrackChange(const Item: TQueueItem; const Meta: TAudioMetadata);
begin
  { the track before counts as played (30 s or half of it) }
  CommitPlay;
  FCurrentMeta := Meta;
  FPlayingPath := Item.FilePath;
  FPlayingId := Item.TrackId;
  if FCurrentMeta.Title = '' then FCurrentMeta.Title := ChangeFileExt(ExtractFileName(Item.FilePath), '');
  FCurrentMeta.Artist := NormalizeSemicolons(FCurrentMeta.Artist);
  if FCurrentMeta.Artist = '' then FCurrentMeta.Artist := LBL_UNKNOWN_ARTIST;
  FCurrentMeta.AlbumArtist := NormalizeSemicolons(FCurrentMeta.AlbumArtist);
  if FCurrentMeta.AlbumArtist = '' then FCurrentMeta.AlbumArtist := FCurrentMeta.Artist;
  if FCurrentMeta.Album = '' then FCurrentMeta.Album := LBL_UNKNOWN_ALBUM;
  FIsCurrentDsd := IsDSDFile(Item.FilePath);
  { more than two channels are mixed as PCM, whatever the DSD setting }
  FIsCurrentDoP := FIsCurrentDsd and AppSettings.Data.Audio.UseDoP and (Meta.Channels <= 2);
  FIsCurrentDsdToPcm := FIsCurrentDsd and not FIsCurrentDoP;
  FTrackTick := GetTickCount64;
  FPl.PlayingEntry := FPl.IndexOfId(Item.TrackId);
  { the selection goes with the track, and the track
    comes into view - only in the playlist that plays, and only when
    "Cursor follows playback" is on (Preferences > Playlists) }
  if AppSettings.Data.CursorFollowsPlayback and SameText(FShownPl, FPlayingPl) and
     (FPl.PlayingEntry >= 0) then
    FPl.FollowEntry(FPl.PlayingEntry);
  FRateShown := False;
  FScrobblePath := FPlayingPath;
  FScrobbleMeta := FCurrentMeta;
  Caption := StringReplace(FORMAT_MAIN_CAPTION, '%title%', FCurrentMeta.Title, []);
  UpdateBanner;
  UpdateRateLine;
  UpdateVolumeUI;
  UpdateToneButton;
  UpdateNowViews;
end;

procedure TMainForm.ManagerTrackInfoRefreshed(const Item: TQueueItem; const Meta: TAudioMetadata);
begin
  if (FPlayingPath = '') or not SameText(Item.FilePath, FPlayingPath) then Exit;
  FCurrentMeta := Meta;
  if FCurrentMeta.Title = '' then FCurrentMeta.Title := ChangeFileExt(ExtractFileName(FPlayingPath), '');
  UpdateBanner;
  UpdateNowViews;
end;

procedure TMainForm.ManagerStateChange(NewState: TPlaybackState);
begin
  if FShuttingDown or (FPlayback = nil) then Exit;
  case NewState of
    psPlaying: FTransport.SetPlaying(True);
    psPaused: FTransport.SetPlaying(False);
    psStopped:
      begin
        if not FPlayback.IsOpening then EndOpeningUI(False);
        FTransport.SetPlaying(False);
        CommitPlay;
        FPlayingPath := '';
        FPlayingId := 0;
        FCurrentMeta := Default(TAudioMetadata);
        FIsCurrentDsd := False;
        FIsCurrentDoP := False;
        FIsCurrentDsdToPcm := False;
        UpdateToneButton;
        FPl.PlayingEntry := -1;
        FStatus.EngineText := '';
        Caption := IdleCaption;
        FRateShown := False;
        UpdateBanner;
        UpdateRateLine;
        UpdateVolumeUI;
        UpdatePosition;
      end;
  end;
  UpdateNowViews;
  PushNowPosition;
  UpdateTimerPace;
end;

procedure TMainForm.ManagerModeChange(RepeatMode: TRepeatMode; ShuffleMode: TShuffleMode);
begin
  AppSettings.Data.ShuffleMode := Ord(ShuffleMode);
  AppSettings.Data.RepeatMode := Ord(RepeatMode);
  UpdateModeButtons;
end;

procedure TMainForm.ManagerBackgroundRequest(Sender: TObject);
begin
  if (FPlayback <> nil) and FPlayback.IsOpening then
  begin
    if (FOpeningSince = 0) or not SameText(FOpeningFile, FPlayback.OpeningFilePath) then
    begin
      FOpeningSince := GetTickCount64;
      FOpeningFile := FPlayback.OpeningFilePath;
    end;
    FRateShown := False;
    UpdateBannerNotice;
  end;
  UpdateTimerPace;
end;

{ the DAC refused the sample rate: offer to resample }
procedure TMainForm.ManagerSampleRateError(AttemptedRate: Integer; AIsDSD: Boolean);
var
  F: TAuForm;
  L: TAuLabel;
  Cb: TAuCombo;
  B1, B2: TAuButton;
  Taken, Pick: TRateArray;
  Known: Boolean;
  Verdict: TRateRefusal;
  Others: string;
  I, Chosen: Integer;
  IsDoP, IsDsdToPcm: Boolean;
begin
  EndOpeningUI(False);
  AddLog(SafeFormat(FMT_LOG_FALLBACK_REFUSED, [FormatRateKHz(AttemptedRate)]));
  { what the device says it takes (WASAPI; an ASIO driver is not asked) }
  Taken := nil;
  Known := False;
  if AppSettings.Data.OutputApi = 0 then
    Taken := WasapiExclusiveRates(AppSettings.Data.Audio.DeviceID, DeviceRateCandidates, Known);
  if Known then
  begin
    if Length(Taken) = 0 then AddLog(LOG_DEVICE_TAKES_NOTHING)
    else AddLog(SafeFormat(FMT_LOG_DEVICE_TAKES, [RateListText(Taken)]));
  end;
  Verdict := JudgeRefusedRate(AttemptedRate, Taken, Known, Pick);
  if Verdict = rrNothingTaken then
  begin
    ALMessageDlg(TITLE_PLAYBACK_ERROR, MSG_DEVICE_NO_EXCLUSIVE, mkError);
    Exit;
  end;
  IsDoP := AIsDSD and AppSettings.Data.Audio.UseDoP;
  IsDsdToPcm := AIsDSD and not AppSettings.Data.Audio.UseDoP;
  if IsDoP or (IsDsdToPcm and AppSettings.Data.Audio.DisableResampleForDSD) then
  begin
    if IsDoP then
      ALMessageDlg(TITLE_PLAYBACK_ERROR, SafeFormat('The DAC does not accept %s as DoP.' + LineEnding + LineEnding +
        'Turn off "Play DSD natively" in Preferences > DSD to convert DSD to PCM.',
        [FormatRateKHz(AttemptedRate)]), mkError)
    else
      ALMessageDlg(TITLE_PLAYBACK_ERROR, SafeFormat('The DAC does not support %s.', [FormatRateKHz(AttemptedRate)]), mkError);
    Exit;
  end;
  if Verdict = rrOtherRatesOnly then
  begin
    { rates it takes, none of them one this track can be resampled to }
    Others := RateListText(Taken, AttemptedRate);
    if Others = '' then
      ALMessageDlg(TITLE_PLAYBACK_ERROR, SafeFormat('The DAC does not support %s.', [FormatRateKHz(AttemptedRate)]), mkError)
    else
      ALMessageDlg(TITLE_PLAYBACK_ERROR, SafeFormat(FMT_MSG_DEVICE_OTHER_RATES,
        [FormatRateKHz(AttemptedRate), Others]), mkError);
    Exit;
  end;
  F := TAuForm.CreateAu(Self, 'Sample rate not supported', 480, 210);
  try
    L := F.AddLabel(F, SafeFormat('The DAC does not support %s.' + LineEnding +
      'Play it resampled to another rate? (Preferences > Resampler keeps this choice.)',
      [FormatRateKHz(AttemptedRate)]), 24, 20, 432, False);
    L.Height := S(60);
    L.WordWrap := True;
    L.VAlign := 0;
    Cb := F.AddCombo(F, 24, 92, 220, []);
    for I := 0 to High(Pick) do Cb.Items.Add(FormatRateKHz(Pick[I]));
    { the highest rate below the refused one }
    Cb.ItemIndex := 0;
    for I := 0 to High(Pick) do
      if Pick[I] < AttemptedRate then Cb.ItemIndex := I;
    B2 := F.AddButton(F, 'Cancel', 252, 154, 100);
    B2.ModalResult := mrCancel;
    B1 := F.AddButton(F, 'Resample', 360, 154, 100, bkPrimary);
    B1.ModalResult := mrOK;
    F.DefaultButton := B1;
    F.ActiveControl := Cb;
    if F.ShowModal <> mrOK then
    begin
      AddLog(LOG_FALLBACK_CANCELLED);
      Exit;
    end;
    Chosen := Pick[EnsureRange(Cb.ItemIndex, 0, High(Pick))];
  finally
    F.Free;
  end;
  ChooseResampleRate(Chosen);
  if PrefsOpen then
  begin
    // already at work: OK of the open dialog has nothing to apply for these
    FPrefsOld.Audio.ResamplePCM := AppSettings.Data.Audio.ResamplePCM;
    FPrefsOld.Audio.TargetSampleRate44 := AppSettings.Data.Audio.TargetSampleRate44;
    FPrefsOld.Audio.TargetSampleRate48 := AppSettings.Data.Audio.TargetSampleRate48;
  end;
  AddLog(SafeFormat(FMT_LOG_FALLBACK_RESAMPLE, [FormatRateKHz(Chosen)]));
  UpdateManagerConfig;
  FPlayback.RetryCurrent;
end;

{ ---- transport ---- }

procedure TMainForm.PlayPause;
var
  E: Integer;
begin
  if FPlayback = nil then Exit;
  case FPlayback.State of
    psPaused: FPlayback.Resume;
    psPlaying: FPlayback.Pause;
  else
    begin
      E := FPl.EntryOfRow(FPl.List.FocusedRow);
      if E < 0 then E := 0;
      if E < FPl.EntryCount then PlayEntry(E);
    end;
  end;
end;

procedure TMainForm.StopPlayback;
begin
  if FPlayback = nil then Exit;
  { stopped by hand: the wish to stop after this track is fulfilled }
  FPlayback.StopAfterCurrent := False;
  FPlayback.Stop;
end;

{ "Stop after current track": the playing track is the last one. It can be
  set while nothing plays: it then holds for the track that is started. }
procedure TMainForm.MnStopAfter(Sender: TObject);
begin
  if FPlayback <> nil then FPlayback.StopAfterCurrent := not FPlayback.StopAfterCurrent;
end;

{ the tick in the menu and the mark on the Stop button }
procedure TMainForm.ManagerStopAfterChange(Sender: TObject);
var
  On_: Boolean;
begin
  if FShuttingDown or (FPlayback = nil) then Exit;
  On_ := FPlayback.StopAfterCurrent;
  if FStopAfterItem <> nil then FStopAfterItem.Checked := On_;
  FTransport.BtnStop.Active := On_;
  FTransport.BtnStop.ShowDot := On_;
  if On_ then FTransport.BtnStop.Hint := 'Stop (stops after this track)'
  else FTransport.BtnStop.Hint := 'Stop';
  FTransport.BtnStop.Invalidate;
end;

{ Playback stopped at the end of the track, as asked. The track that would
  have followed becomes the selected one, so Play goes on from there. }
procedure TMainForm.ManagerStoppedAfter(ANextTrackId: Integer);
var
  E: Integer;
begin
  if FShuttingDown or (ANextTrackId = 0) then Exit;
  { only in the playlist that was playing: the ids are that playlist's }
  if not SameText(FShownPl, FPlayingPl) then Exit;
  E := FPl.IndexOfId(ANextTrackId);
  if E >= 0 then FPl.SelectEntry(E);
end;

procedure TMainForm.NextTrack;
begin
  if FPlayback = nil then Exit;
  Screen.Cursor := crHourGlass;
  try
    FPlayback.PlayNext(True);
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure TMainForm.PrevTrack;
begin
  if FPlayback = nil then Exit;
  Screen.Cursor := crHourGlass;
  try
    FPlayback.PlayPrev;
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure TMainForm.SeekBy(Seconds: Double);
var
  Dur: Double;
begin
  if (FPlayback = nil) or not (FPlayback.State in [psPlaying, psPaused]) then Exit;
  Dur := FPlayback.GetDuration;
  if Dur <= 0 then Exit;
  FPlayback.Seek(EnsureRange(FPlayback.GetProgress + Seconds / Dur, 0, 0.999));
end;

procedure TMainForm.SeekChange(Sender: TObject);
var
  Dur: Double;
begin
  { while dragging: the time under the thumb }
  if (FPlayback = nil) or not FTransport.Seek.Dragging then Exit;
  Dur := FPlayback.GetDuration;
  if Dur > 0 then FTransport.LblPos.Caption := FormatDuration(Trunc(FTransport.Seek.Position * Dur));
end;

procedure TMainForm.SeekEnd(Sender: TObject);
begin
  if (FPlayback = nil) or not (FPlayback.State in [psPlaying, psPaused]) then Exit;
  FPlayback.Seek(EnsureRange(FTransport.Seek.Position, 0, 0.999));
  FLastPlaySec := -2;
end;
