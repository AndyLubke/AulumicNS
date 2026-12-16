{%MainUnit AuMainForm.pas}
{ ==============================================================================
  AulumicNS - AuMainForm_remote.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  AuMainForm_remote.inc - TMainForm: the remote control's side of the main
  window:
    StartRemote, CheckRemote, RemoteTick, RunRemoteCommand, PushRemoteState,
    the lists (RemoteMakeQueue, RemoteMakeLists, RemoteMakeListRows,
    RemoteAnswer) and what a device does with them (RemoteQueuePlay,
    RemoteQueueRemove, RemoteQueueRemoveAllBut, RemoteListPlay,
    RemoteLibAction - one row, several, or all of a list but some);
    in a debug build --remote-demo.
  Everything here runs on the main thread, from the UI timer. A device's
  command goes to the routines the main window's own buttons and keys use.
  The queue of the remote is the play queue in its play order; it is the
  playlist that plays, so a track taken out of it leaves that playlist, as
  with the Delete key.
  =============================================================================}

{ The remote control at the start: who was let in comes from the settings,
  and the server starts when it is switched on. Not in a tool mode: nothing
  of a test run listens on the network. }
procedure TMainForm.StartRemote;
begin
  RemoteAccess.LoadText(AppSettings.Data.RemoteCode, AppSettings.Data.RemoteDevices);
  RemoteLink.SetThumbDir(AppCacheThumbsDir);
  RemoteAppVersion := GetAppVersion;
  RemoteAppBuilt := GetAppBuildDate;
  FRemoteLoaded := True;
  {$IFDEF DEBUG}
  FRemoteDemo := Application.HasOption('remote-demo');
  if FRemoteDemo then
  begin
    FRemoteDemoNow := Default(TRemoteNow);
    FRemoteDemoNow.HasTrack := True;
    FRemoteDemoNow.Rating := 4;
    FRemoteDemoNow.Favourite := True;
    FRemoteDemoNow.Volume := 620;
    { made-up settings: three tone presets, the second one in use }
    SetLength(FRemoteDemoNow.Presets, 3);
    FRemoteDemoNow.Presets[0] := 'Evening';
    FRemoteDemoNow.Presets[1] := 'Late night';
    FRemoteDemoNow.Presets[2] := 'Speech';
    FRemoteDemoNow.PresetVer := 1;
    FRemoteDemoNow.PresetText := 'Late night';
    FRemoteDemoNow.ToneOn := True;
    { ... and the 5-band EQ playing, with three made-up profiles to choose }
    FRemoteDemoNow.EqMode := SOUND_TONE;
    FRemoteDemoNow.EqVer := 1;
    FRemoteDemoNow.ReplayGain := 2;
    FRemoteDemoQList := 0;
    FRemoteDemoQ := Copy(RemoteDemoListRows(0));
    FRemoteDemoQVer := 1;
    FRemoteDemoLVer := 1;
    RemoteDemoShow(0);
  end;
  {$ENDIF}
  if AppSettings.Data.RemoteEnabled and not ErrorBoxesOff then
    RemoteApply(True, AppSettings.Data.RemotePort);
end;

{ the server's state goes into the log when it changes }
procedure TMainForm.CheckRemote;
var
  State: TRemoteState;
begin
  State := RemoteState;
  if Ord(State) = FRemoteSeen then Exit;
  FRemoteSeen := Ord(State);
  case State of
    rsRunning: AddLog(Format('[Remote] The remote control is running at %s', [RemoteAddressText(RemoteServerPort)]));
    rsPortInUse, rsFailed: AddLog('[Remote] Error: the remote control did not start. ' + RemoteError);
    rsOff: AddLog('[Remote] The remote control is off.');
  end;
end;

{ wrong codes: a pause that began goes into the log, with the address }
procedure TMainForm.CheckRemotePauses;
var
  Peer: string;
begin
  Peer := RemoteAccess.TakePauseNote;
  if Peer = '' then Exit;
  if Peer = 'all' then
    AddLog(Format('[Remote] Warning: many wrong codes from several addresses. No code is taken for %d s.', [REMOTE_PAUSE_SEC]))
  else
    AddLog(Format('[Remote] Warning: %d wrong codes from %s. No code is taken from there for %d s.',
      [REMOTE_TRIES, Peer, REMOTE_PAUSE_SEC]));
end;

{ The remote control while it runs, from the UI timer: what the devices asked
  for is done, and they get the player's state - at once after a command,
  else four times a second (the text only goes out when it changed). }
procedure TMainForm.RemoteTick;
const
  PUSH_MS = 250;
  HELD_MAX = 16;
  PENDING_MAX = 128;
  { a question can mean a whole list made again, a change a playlist stored:
    so many of each at one tick, the rest at the next ones - the window
    stays alive whatever a device sends }
  QUESTIONS_PER_TICK = 4;
  QUESTIONS = [rcQueueRows, rcQueueGroups, rcLists, rcListRows, rcLibOpen, rcLibRows, rcLibUp, rcLibFind,
    rcLibGroups, rcListGroups, rcQueueFind, rcListFind, rcLibGo, rcEqList];
  CHANGES = [rcQueuePlay, rcQueueRemove, rcListPlay, rcLibPlay, rcLibNext, rcLibAdd, rcLibSome, rcQueueRemoveSome,
    rcLibAll, rcQueueRemoveAll, rcListSome, rcListAll, rcLibSomeTo, rcLibAllTo, rcListSomeTo, rcListAllTo];
  SOUND = [rcTone, rcPreset, rcReplayGain, rcEq];
  TRACK = [rcPlayPause, rcNext, rcPrev, rcSeek];
var
  Got, Cmds: TRemoteCommands;
  C: TRemoteCommand;
  I, N, Asked, Done: Integer;
  Blocked, Waiting, DidChange: Boolean;
begin
  { a command can open a window that handles messages (a drive that is
    waited for): the timer then comes here again }
  if FRemoteBusy or (RemoteState <> rsRunning) then Exit;
  FRemoteBusy := True;
  try
    CheckRemotePauses;
    Got := RemoteLink.Take;
    { what changes the playlists or the sound waits while a window of the
      program is open or a drive is waited for, as files handed over by
      Explorer do: the playlist would be switched underneath it }
    Blocked := (Application.ModalLevel > 0) or InputBlocked or DriveWaitShowing;
    { ... and while the program takes no input itself (a drive is waited
      for, a track is being started) nothing starts or changes a track: the
      program's own keys and buttons cannot either }
    Waiting := InputBlocked or DriveWaitShowing;
    { what waits: first what was held, then what is left from the ticks
      before, then the new commands }
    Cmds := nil;
    if not Blocked then
    begin
      Cmds := FRemoteHeld;
      FRemoteHeld := nil;
    end;
    N := Length(Cmds);
    SetLength(Cmds, N + Length(FRemotePending) + Length(Got));
    for I := 0 to High(FRemotePending) do Cmds[N + I] := FRemotePending[I];
    N := N + Length(FRemotePending);
    for I := 0 to High(Got) do Cmds[N + I] := Got[I];
    if Length(Cmds) > PENDING_MAX then SetLength(Cmds, PENDING_MAX);
    FRemotePending := nil;
    Asked := 0;
    DidChange := False;
    Done := 0;
    for I := 0 to High(Cmds) do
    begin
      if FShuttingDown or (FPlayback = nil) then Exit;
      C := Cmds[I];
      if Blocked and (C.Kind in CHANGES + SOUND) then
      begin
        if Length(FRemoteHeld) < HELD_MAX then
        begin
          SetLength(FRemoteHeld, Length(FRemoteHeld) + 1);
          FRemoteHeld[High(FRemoteHeld)] := C;
        end;
        Inc(Done);
        Continue;
      end;
      if Waiting and (C.Kind in TRACK) then
      begin
        { passed over: a Next carried out half a minute later would surprise }
        Inc(Done);
        Continue;
      end;
      if C.Kind in QUESTIONS then
      begin
        if Asked >= QUESTIONS_PER_TICK then Break;
        Inc(Asked);
      end
      else if C.Kind in CHANGES then
      begin
        if DidChange then Break;
        DidChange := True;
      end;
      Inc(Done);
      RunRemoteCommand(C);
      if C.Kind in QUESTIONS + CHANGES then KeepWindowAlive;
    end;
    { what did not get its turn waits for the next tick }
    SetLength(FRemotePending, Length(Cmds) - Done);
    for I := Done to High(Cmds) do FRemotePending[I - Done] := Cmds[I];
    if (Length(Got) = 0) and (Done = 0) and (GetTickCount64 - FRemotePushTick < PUSH_MS) then Exit;
    FRemotePushTick := GetTickCount64;
    PushRemoteState;
  finally
    FRemoteBusy := False;
  end;
end;

{ a command of a device: the routines the main window's own buttons use }
procedure TMainForm.RunRemoteCommand(const ACmd: TRemoteCommand);
var
  Primary, Fallback: string;
begin
  {$IFDEF DEBUG}
  if FRemoteDemo then
  begin
    RemoteDemoCommand(ACmd);
    Exit;
  end;
  {$ENDIF}
  case ACmd.Kind of
    rcPlayPause: PlayPause;
    rcNext: NextTrack;
    rcPrev: PrevTrack;
    rcSeek:
      if (FPlayback.State in [psPlaying, psPaused]) and (FPlayback.GetDuration > 0) then
      begin
        FPlayback.Seek(EnsureRange(ACmd.Value / REMOTE_SEEK_MAX, 0, 0.999));
        FLastPlaySec := -2;
      end;
    rcVolume:
      if not IsVolumeLocked then
      begin
        AppSettings.Data.Volume := EnsureRange(ACmd.Value, 0, 1000);
        AppSettings.Data.Muted := False;
        UpdateVolumeUI;
      end;
    rcRate:
      if (FPlayingPath <> '') and (UserStatsManager <> nil) then
      begin
        { a library track has two keys; a file outside the library the key
          of its tags }
        if (FLibrary <> nil) and FLibrary.TrackStatsKeys(FPlayingPath, Primary, Fallback) then
          UserStatsManager.SetRatingOf(Primary, Fallback, EnsureRange(ACmd.Value, 0, REMOTE_RATING_MAX))
        else
          UserStatsManager.SetRating(UserStatsManager.GenerateFingerprint(FCurrentMeta.AlbumArtist,
            FCurrentMeta.Album, FCurrentMeta.Title), EnsureRange(ACmd.Value, 0, REMOTE_RATING_MAX));
        FPl.RefreshRatings;
      end;
    rcHeart: BannerHeart(nil);
    rcQueueRows, rcQueueGroups, rcLists, rcListRows, rcListGroups, rcQueueFind, rcListFind,
    rcEqList: RemoteAnswer(ACmd);
    rcQueuePlay: RemoteQueuePlay(ACmd.Value);
    rcQueueRemove: RemoteQueueRemove([ACmd.Value]);
    rcQueueRemoveSome: RemoteQueueRemove(ACmd.Rows);
    rcQueueRemoveAll: RemoteQueueRemoveAllBut(ACmd.Value, ACmd.Rows);
    rcListPlay: RemoteListPlay(ACmd.Value, ACmd.Value2, ACmd.Value3);
    rcLibOpen, rcLibRows, rcLibUp, rcLibFind, rcLibGroups, rcLibGo: RemoteLibAnswer(ACmd);
    rcLibPlay, rcLibNext, rcLibAdd, rcLibSome, rcLibAll: RemoteLibAction(ACmd);
    rcListSome, rcListAll: RemoteListAction(ACmd);
    rcQueueTrack, rcListTrack, rcLibTrack: RemoteTrack(ACmd);
    rcLibSomeTo, rcLibAllTo, rcListSomeTo, rcListAllTo: RemoteToList(ACmd);
    rcTone, rcPreset, rcReplayGain, rcShuffle, rcRepeat, rcStopAfter, rcEq: RemoteSetting(ACmd);
  end;
end;

{ A setting changed on a device: by the routines the menus and the Tone
  Control window use, so the window, the buttons and the settings file
  follow. The tone control, a preset and ReplayGain wait while a window of
  the program is open (RemoteTick): Preferences would write its own older
  values back. }
procedure TMainForm.RemoteSetting(const ACmd: TRemoteCommand);
var
  T: TToneState;
  L: TTonePresets;
  I: Integer;
begin
  case ACmd.Kind of
    rcTone:
      begin
        T := ToneStateFromSettings;
        T.DirectMode := ACmd.Value = 0;
        ApplyToneState(T, True);
      end;
    rcPreset:
      begin
        { the list the device saw; another one: nothing (it sees the new one) }
        if ACmd.Value <> FRemotePresetVer then Exit;
        L := AppSettings.Data.TonePresets;
        T := ToneStateFromSettings;
        if ACmd.Value2 = 0 then
        begin
          { Flat: all bands to 0 dB, frequencies and widths stay }
          T.BassDB := 0;
          T.LowMidDB := 0;
          T.MidDB := 0;
          T.HighMidDB := 0;
          T.TrebleDB := 0;
        end
        else if ACmd.Value2 <= Length(L) then ApplyTonePreset(L[ACmd.Value2 - 1], T)
        else Exit;
        ApplyToneState(T, True);
      end;
    rcEq:
      begin
        { the list the device saw; another one: nothing (it sees the new one) }
        if ACmd.Value <> FRemoteEqVer then Exit;
        if ACmd.Value2 = 0 then RemotePickSound(SOUND_OFF, '')
        else if ACmd.Value2 = 1 then RemotePickSound(SOUND_TONE, '')
        else if ACmd.Value2 - REMOTE_EQ_FIRST_PROFILE <= High(FRemoteEqNames) then
          RemotePickSound(SOUND_EQ, FRemoteEqNames[ACmd.Value2 - REMOTE_EQ_FIRST_PROFILE]);
      end;
    rcReplayGain:
      if AppSettings.Data.Audio.ReplayGainMode <> ACmd.Value then
      begin
        AppSettings.Data.Audio.ReplayGainMode := EnsureRange(ACmd.Value, 0, High(REPLAYGAIN_OPTIONS));
        AddLog('[Remote] ReplayGain: ' + REPLAYGAIN_OPTIONS[AppSettings.Data.Audio.ReplayGainMode].DisplayName);
        UpdateManagerConfig;
        { as Preferences does it: the playing track starts again with it }
        if (FPlayback <> nil) and (FPlayback.State <> psStopped) then
        begin
          FPlayback.RestartCurrent;
          FRateShown := False;
        end;
      end;
    rcShuffle:
      for I := 1 to Ord(High(TShuffleMode)) do
        if Ord(FPlayback.ShuffleMode) <> ACmd.Value then FPlayback.ToggleShuffle;
    rcRepeat:
      for I := 1 to Ord(High(TRepeatMode)) do
        if Ord(FPlayback.RepeatMode) <> ACmd.Value then FPlayback.ToggleRepeat;
    rcStopAfter:
      FPlayback.StopAfterCurrent := ACmd.Value = 1;
  end;
end;

{ The names of the parametric EQ's profiles, as the quick menu lists them.
  The folder is looked at when a device asks for the list (ANow) and else at
  most every few seconds; the list gets a new number when it changes. }
procedure TMainForm.RemoteMakeEqList(ANow: Boolean);
const
  LOOK_MS = 3000;
var
  L: TStringList;
  I: Integer;
  Sig: string;
begin
  if (not ANow) and (FRemoteEqVer > 0) and (GetTickCount64 - FRemoteEqLooked < LOOK_MS) then Exit;
  FRemoteEqLooked := GetTickCount64;
  L := TStringList.Create;
  try
    if FEqStore <> nil then FEqStore.List(L);
    Sig := '';
    for I := 0 to L.Count - 1 do Sig := Sig + L[I] + #1;
    if (Sig = FRemoteEqSig) and (FRemoteEqVer > 0) then Exit;
    FRemoteEqSig := Sig;
    SetLength(FRemoteEqNames, L.Count);
    for I := 0 to L.Count - 1 do FRemoteEqNames[I] := L[I];
    if FRemoteEqVer >= REMOTE_NUMBER_MAX then FRemoteEqVer := 0;
    Inc(FRemoteEqVer);
  finally
    L.Free;
  end;
end;

{ What plays through the EQ, chosen on a device: as a choice from the quick
  menu - remembered for the output device, heard at once, shown by an open
  EQ window - but without a message window: a profile that cannot be read is
  logged, and nothing changes. }
procedure TMainForm.RemotePickSound(AMode: Integer; const AProfileName: string);
var
  P: TEqProfile;
  Why: string;
begin
  P := EqFlatProfile;
  if AMode = SOUND_EQ then
    if (FEqStore = nil) or not FEqStore.Load(AProfileName, P, Why) then
    begin
      AddLog('[Remote] The EQ profile "' + AProfileName + '" cannot be read: ' + Why);
      Exit;
    end;
  FCompareMode := -1;
  ApplySound(AMode, AProfileName, P, True);
  if (FTone <> nil) and FTone.Visible then FTone.SetSound(AMode, CurrentSoundChoice.Profile);
end;

{ the settings the Settings tab shows }
procedure TMainForm.RemoteFillSettings(var N: TRemoteNow);
var
  T: TToneState;
  L: TTonePresets;
  I, K: Integer;
  Sig: string;
begin
  T := ToneStateFromSettings;
  L := AppSettings.Data.TonePresets;
  N.ToneOn := not T.DirectMode;
  N.ToneDsd := FIsCurrentDoP;
  K := MatchTonePreset(L, T);
  if K >= 0 then N.PresetText := L[K].Name
  else if not ToneAnyGain(T) then N.PresetText := TONE_PRESET_FLAT
  else N.PresetText := TONE_PRESET_CUSTOM;
  SetLength(N.Presets, Length(L));
  Sig := '';
  for I := 0 to High(L) do
  begin
    N.Presets[I] := L[I].Name;
    Sig := Sig + L[I].Name + #1;
  end;
  { a preset is asked for by its place: the list gets a new number when it
    changes }
  if Sig <> FRemotePresetSig then
  begin
    FRemotePresetSig := Sig;
    if FRemotePresetVer >= REMOTE_NUMBER_MAX then FRemotePresetVer := 0;
    Inc(FRemotePresetVer);
  end;
  N.PresetVer := FRemotePresetVer;
  { what plays through the EQ, and the version of the list of profiles }
  RemoteMakeEqList(False);
  N.EqMode := ShownSoundChoice.Mode;
  if N.EqMode = SOUND_EQ then N.EqName := ShownSoundChoice.Profile else N.EqName := '';
  N.EqVer := FRemoteEqVer;
  N.ReplayGain := AppSettings.Data.Audio.ReplayGainMode;
  if FPlayback <> nil then
  begin
    N.Shuffle := Ord(FPlayback.ShuffleMode);
    N.RepeatMode := Ord(FPlayback.RepeatMode);
    N.StopAfter := FPlayback.StopAfterCurrent;
  end;
end;

{ the player as the devices show it. The cover is the picture the banner
  shows, made smaller: it is in memory with the track, no file is read. }
procedure TMainForm.PushRemoteState;
const
  COVER_SIDE = 640;
var
  N: TRemoteNow;
  Info: TNowInfo;
  St: PUserTrackStats;
  P: PStoredPlaylist;
  Dur: Double;
  Key, Jpeg: string;
  B: TGfxBitmap;
  Bytes: TBytes;
  I: Integer;
  Sum: Cardinal;
begin
  {$IFDEF DEBUG}
  if FRemoteDemo then
  begin
    RemoteDemoPush;
    Exit;
  end;
  {$ENDIF}
  N := Default(TRemoteNow);
  Info := NowInfo;
  N.HasTrack := Info.HasTrack;
  N.Volume := EnsureRange(AppSettings.Data.Volume, 0, 1000);
  N.VolumeFixed := IsVolumeLocked;
  N.Muted := AppSettings.Data.Muted and not N.VolumeFixed;
  Key := '';
  if Info.HasTrack then
  begin
    N.Playing := FPlayback.State = psPlaying;
    N.Title := Info.Title;
    if N.Title = '' then N.Title := ExtractFileName(CueRealFile(FPlayingPath));
    N.Artist := Info.Artist;
    N.Album := Info.Album;
    N.Source := Info.Source;
    case FBanner.Badge of
      bbBitPerfect: N.Signal := REMOTE_SIGNAL_BITPERFECT;
      bbProcessed: N.Signal := REMOTE_SIGNAL_CHANGED;
    end;
    { the banner's rate line, only where it says what is done: for a
      bit-perfect stream it would repeat the badge }
    if FBanner.Badge = bbProcessed then N.SignalLine := FBanner.RateText;
    St := TrackStats(FPlayingPath, FCurrentMeta);
    if St <> nil then N.Rating := EnsureRange(St^.Rating, 0, REMOTE_RATING_MAX);
    N.Favourite := FBanner.Favorite;
    Dur := FPlayback.GetDuration;
    if Dur > 0 then
    begin
      N.DurSec := Round(Dur);
      N.PosSec := Trunc(FPlayback.GetProgress * Dur);
    end;
    { which picture: its length and a checksum of its bytes (made once per
      track: the tracks of an album bring the same picture again and again) }
    if (Length(Info.Cover) > 0) and (Pointer(Info.Cover) = Pointer(FRemoteCoverBytes)) then Key := FRemoteCoverKey
    else if Length(Info.Cover) > 0 then
    begin
      FRemoteCoverBytes := Info.Cover;
      Sum := 2166136261;
      {$push}{$R-}{$Q-}
      for I := 0 to High(Info.Cover) do Sum := (Sum xor Info.Cover[I]) * 16777619;
      {$pop}
      Key := IntToStr(Length(Info.Cover)) + '-' + IntToHex(Sum, 8);
    end;
  end;
  if Key = '' then FRemoteCoverBytes := nil;
  if Key <> FRemoteCoverKey then
  begin
    FRemoteCoverKey := Key;
    Jpeg := '';
    if Key <> '' then
    begin
      B := ImageFromBytes(Info.Cover, COVER_SIDE);
      if B <> nil then
      try
        Bytes := BitmapToBytes(B, True);
        if Length(Bytes) > 0 then SetString(Jpeg, PAnsiChar(@Bytes[0]), Length(Bytes));
      finally
        DisposeBitmap(B);
      end;
    end;
    RemoteLink.SetCover(Jpeg);
  end;
  N.CoverId := RemoteLink.CoverId;

  { the queue and the playlists: made again only while a device is there to
    see them (a large queue takes a moment) }
  if RemoteDeviceCount > 0 then
  begin
    RemoteMakeQueue;
    RemoteCheckLists;
    RemoteLibCheck;
  end;
  N.QueueVer := FRemoteQVer;
  N.QueueCount := Length(FRemoteQRows);
  N.QueueSec := FRemoteQSec;
  N.QueuePos := -1;
  N.QueueNext := -1;
  if (FPlayback.State <> psStopped) and (N.QueueCount > 0) then
  begin
    N.QueuePos := FPlayback.CurrentIndex;
    N.QueueNext := FPlayback.NextIndex;
  end;
  if N.QueueCount > 0 then
  begin
    N.QueueName := FPlayingPl;
    P := nil;
    if FPlaylists <> nil then P := FPlaylists.Find(FPlayingPl);
    N.QueueAuto := (P <> nil) and (P^.Kind = pkAuto);
  end;
  N.ListsVer := FRemoteLVer;
  N.LibVer := FRemoteLibVer;
  N.CanAdd := RemoteCanAdd(N.CanNext);
  RemoteFillSettings(N);
  RemoteLink.SetState(RemoteStateJson(N));
end;

{ ---- the lists ---- }

function TMainForm.RemoteLibChange: Integer;
begin
  if FLibrary = nil then Result := 0 else Result := FLibrary.ChangeCount;
end;

{ a row of a library track }
procedure RemoteRowOfTrack(const T: TTrackInfo; var ARow: TRemoteRow);
begin
  ARow.Title := T.Title;
  if ARow.Title = '' then ARow.Title := ChangeFileExt(ExtractFileName(CueRealFile(T.FilePath)), '');
  ARow.Sub := RemoteSubText(T.Artist, T.Album);
  ARow.Seconds := TimeStrToSecs(T.DurationStr);
  ARow.Artist := T.Artist;
  ARow.Album := T.Album;
  ARow.AlbumArtist := T.AlbumArtist;
  ARow.TrackNum := T.TrackNumber;
  ARow.DiscNum := T.DiscNumber;
end;

{ the album a library track belongs to, as the album tiles decide it, the
  name of that album's small cover picture, and the name its heading shows
  (files without an album are the album of their folder) }
procedure RemoteAlbumOfTrack(const T: TTrackInfo; var ARow: TRemoteRow);
begin
  ARow.AlbumKey := AlbumKeyOf(T);
  ARow.Hash := GenerateAlbumHash(T.AlbumArtist, T.Album, T.FolderDir);
  ARow.Album := RemoteAlbumShown(T.Album, T.FolderDir, LBL_UNKNOWN_ALBUM);
end;

{ the album of a file the library does not have: from the tags its playlist
  entry holds and its folder; it has no cover picture }
procedure RemoteAlbumOfFile(const APath: string; var ARow: TRemoteRow);
var
  T: TTrackInfo;
begin
  T := Default(TTrackInfo);
  T.Album := ARow.Album;
  T.AlbumArtist := ARow.AlbumArtist;
  T.FolderDir := ExtractFilePath(CueRealFile(APath));
  ARow.AlbumKey := AlbumKeyOf(T);
  ARow.Hash := '';
  ARow.Album := RemoteAlbumShown(T.Album, T.FolderDir, LBL_UNKNOWN_ALBUM);
end;

{ a row of a playlist pane's entry }
function RemoteRowOfEntry(const E: TPlEntry): TRemoteRow;
begin
  Result := Default(TRemoteRow);
  Result.Id := E.Id;
  Result.Title := E.Title;
  Result.Sub := RemoteSubText(E.Artist, E.Album);
  Result.Seconds := E.Seconds;
  Result.Path := E.FilePath;
  Result.Artist := E.Artist;
  Result.Album := E.Album;
  Result.AlbumArtist := E.AlbumArtist;
  Result.TrackNum := E.TrackNum;
  Result.DiscNum := E.DiscNum;
end;

{ the list of playlists and the rows of a playlist were made from these: a
  change anywhere counts their version up (the page then asks again) }
procedure TMainForm.RemoteCheckLists;
var
  Sig: string;
begin
  if FPlaylists = nil then Exit;
  Sig := IntToStr(FPlaylists.Revision) + '|' + IntToStr(RemoteLibChange) + '|'
    + IntToStr(FRemotePlEdits) + '|' + FPlayingPl;
  if Sig = FRemoteLSig then Exit;
  FRemoteLSig := Sig;
  if FRemoteLVer = High(Integer) then FRemoteLVer := 1 else Inc(FRemoteLVer);
end;

{ the entries of the playlist that plays, for the files of the queue that are
  not in the library: as the pane holds them when it is shown, else as they
  are stored. The table gives a file (in small letters) its place + 1. }
function TMainForm.RemotePlayingEntries(out AKnown: TRemoteRows): TObject;
var
  Seen: TFPDataHashTable;
  P: PStoredPlaylist;
  T: TTrackInfo;
  I, N: Integer;
  Key: string;
begin
  AKnown := nil;
  N := 0;
  if SameText(FShownPl, FPlayingPl) then
  begin
    SetLength(AKnown, FPl.EntryCount);
    for I := 0 to FPl.EntryCount - 1 do AKnown[I] := RemoteRowOfEntry(FPl.Entry(I));
    N := FPl.EntryCount;
  end
  else if FPlaylists <> nil then
  begin
    P := FPlaylists.Find(FPlayingPl);
    if P <> nil then
    begin
      N := Length(P^.Entries);
      SetLength(AKnown, N);
      for I := 0 to N - 1 do
      begin
        T := TrackFromEntry(P^.Entries[I]);
        AKnown[I] := Default(TRemoteRow);
        AKnown[I].Path := T.FilePath;
        RemoteRowOfTrack(T, AKnown[I]);
      end;
    end;
  end;
  Seen := TFPDataHashTable.CreateWith(N * 2 + 97, @RSHash);
  for I := 0 to N - 1 do
  begin
    Key := LowerCase(AKnown[I].Path);
    if Seen.Items[Key] = nil then Seen.Items[Key] := Pointer(PtrUInt(I + 1));
  end;
  Result := Seen;
end;

{ The queue's rows in the play order and its albums, made again when the
  queue, the library or the shown playlist changed. A library track's row
  comes from its record, any other from the playlist; no file is read. The
  tracks of an album follow each other and share the texts of their tags, so
  a track with the album texts of the one before takes that one's album.
  The player builds its play order again when a track of the queue is played;
  a queue that then holds the same tracks in the same places keeps its rows
  and its version, so a device asks for nothing again. }
procedure TMainForm.RemoteMakeQueue;

  function SameQueue: Boolean;
  var
    Ids: array of Integer;
    Paths: array of string;
    Q: PQueueItem;
    I: Integer;
  begin
    if FPlayback.QueueCount <> Length(FRemoteQRows) then Exit(False);
    Ids := nil;
    Paths := nil;
    SetLength(Ids, Length(FRemoteQRows));
    SetLength(Paths, Length(FRemoteQRows));
    for I := 0 to High(Ids) do
    begin
      Q := FPlayback.QueueItemAt(I);
      if Q = nil then Exit(False);
      Ids[I] := Q^.TrackId;
      Paths[I] := Q^.FilePath;
    end;
    Result := (FPlayback.QueueItemAt(Length(Ids)) = nil) and RemoteSameQueue(Ids, Paths, FRemoteQRows);
  end;

var
  Sig, Rest: string;
  Same: Boolean;
  Rows, Known: TRemoteRows;
  Seen: TFPDataHashTable;
  Q: PQueueItem;
  T, PrevT: TTrackInfo;
  HavePrev: Boolean;
  I, N, K: Integer;
begin
  Rest := IntToStr(RemoteLibChange) + '|' + IntToStr(FRemotePlEdits) + '|' + FPlayingPl;
  Sig := IntToStr(FPlayback.QueueRevision) + '|' + IntToStr(FPlayback.QueueCount) + '|' + Rest;
  if Sig = FRemoteQSig then Exit;
  Same := (FRemoteQSig <> '') and (Rest = FRemoteQRest) and SameQueue;
  FRemoteQSig := Sig;
  FRemoteQRest := Rest;
  if Same then Exit;
  if FRemoteQVer = High(Integer) then FRemoteQVer := 1 else Inc(FRemoteQVer);
  Rows := nil;
  SetLength(Rows, FPlayback.QueueCount);
  Known := nil;
  Seen := nil;
  N := 0;
  HavePrev := False;
  PrevT := Default(TTrackInfo);
  try
    I := 0;
    while True do
    begin
      Q := FPlayback.QueueItemAt(I);
      if Q = nil then Break;
      Inc(I);
      if (I and 1023) = 0 then KeepWindowAlive;
      if N >= Length(Rows) then SetLength(Rows, N + 256);
      Rows[N] := Default(TRemoteRow);
      Rows[N].Id := Q^.TrackId;
      Rows[N].Path := Q^.FilePath;
      if LibLookup(Q^.FilePath, T) then
      begin
        RemoteRowOfTrack(T, Rows[N]);
        if HavePrev and (Pointer(T.Album) = Pointer(PrevT.Album))
          and (Pointer(T.AlbumArtist) = Pointer(PrevT.AlbumArtist))
          and (Pointer(T.FolderDir) = Pointer(PrevT.FolderDir)) then
        begin
          Rows[N].AlbumKey := Rows[N - 1].AlbumKey;
          Rows[N].Hash := Rows[N - 1].Hash;
          Rows[N].Album := Rows[N - 1].Album;
        end
        else
          RemoteAlbumOfTrack(T, Rows[N]);
        PrevT := T;
        HavePrev := True;
      end
      else
      begin
        HavePrev := False;
        if Seen = nil then Seen := TFPDataHashTable(RemotePlayingEntries(Known));
        K := Integer(PtrUInt(Seen.Items[LowerCase(Q^.FilePath)]));
        if K > 0 then
        begin
          Rows[N].Title := Known[K - 1].Title;
          Rows[N].Sub := Known[K - 1].Sub;
          Rows[N].Seconds := Known[K - 1].Seconds;
          Rows[N].Artist := Known[K - 1].Artist;
          Rows[N].Album := Known[K - 1].Album;
          Rows[N].AlbumArtist := Known[K - 1].AlbumArtist;
          Rows[N].TrackNum := Known[K - 1].TrackNum;
          Rows[N].DiscNum := Known[K - 1].DiscNum;
        end
        else
          Rows[N].Title := ChangeFileExt(ExtractFileName(CueRealFile(Q^.FilePath)), '');
        RemoteAlbumOfFile(Q^.FilePath, Rows[N]);
      end;
      Inc(N);
    end;
  finally
    Seen.Free;
  end;
  SetLength(Rows, N);
  FRemoteQGroups := RemoteMarkGroups(Rows);
  FRemoteQRows := Rows;
  FRemoteQSec := RemoteRowsSeconds(Rows);
end;

{ the playlists, then the auto-playlists, as the program's menus list them,
  each with the number of its tracks (an auto-playlist's is counted from the
  library) }
procedure TMainForm.RemoteMakeLists;
var
  Names: TStringList;
  P: PStoredPlaylist;
  L: TTrackList;
  I, N: Integer;
begin
  RemoteCheckLists;
  if FRemoteLItemsVer = FRemoteLVer then Exit;
  FRemoteLItemsVer := FRemoteLVer;
  FRemoteLItems := nil;
  if FPlaylists = nil then Exit;
  Names := TStringList.Create;
  try
    FPlaylists.GetNames(Names);
    SetLength(FRemoteLItems, Names.Count);
    N := 0;
    for I := 0 to Names.Count - 1 do
    begin
      P := FPlaylists.Find(Names[I]);
      if P = nil then Continue;
      FRemoteLItems[N] := Default(TRemoteListItem);
      FRemoteLItems[N].Name := P^.Name;
      FRemoteLItems[N].Auto := P^.Kind = pkAuto;
      FRemoteLItems[N].PlayTarget := SameText(P^.Name, LBL_DEFAULT_PLAYLIST);
      FRemoteLItems[N].Playing := (FPlayback <> nil) and (FPlayback.QueueCount > 0) and SameText(P^.Name, FPlayingPl);
      if SameText(P^.Name, FShownPl) then FRemoteLItems[N].Count := FPl.EntryCount
      else if P^.Kind <> pkAuto then FRemoteLItems[N].Count := Length(P^.Entries)
      else if FLibrary <> nil then
      begin
        KeepWindowAlive;
        L := TTrackList.Create;
        try
          FLibrary.GetTracksByQuery(P^.Query, L, True);
          FRemoteLItems[N].Count := L.Count;
        finally
          L.Free;
        end;
      end;
      Inc(N);
    end;
    SetLength(FRemoteLItems, N);
  finally
    Names.Free;
  end;
end;

{ The rows of the playlist at place AList of the list of playlists, in the
  order the program shows it: the pane's own when it is the one on screen,
  else from a pane that is never shown and filled the same way. False when
  there is no such playlist. }
function TMainForm.RemoteMakeListRows(AList: Integer): Boolean;
var
  PlName: string;
  P: PStoredPlaylist;
  Host: TForm;
  Pane: TPlaylistPane;
  T, PrevT: TTrackInfo;
  HavePrev: Boolean;
  I, Keep: Integer;
begin
  Result := False;
  RemoteMakeLists;
  if (AList < 0) or (AList > High(FRemoteLItems)) then Exit;
  Result := True;
  PlName := FRemoteLItems[AList].Name;
  if SameText(FRemoteRowsName, PlName) and (FRemoteRowsVer = FRemoteLVer) then Exit;
  { one of the few made last (another device looks at it) }
  for I := 0 to High(FRemoteRowsKept) do
    if (FRemoteRowsKept[I].Ver = FRemoteLVer) and (FRemoteRowsKept[I].Name <> '')
      and SameText(FRemoteRowsKept[I].Name, PlName) then
    begin
      FRemoteRows := FRemoteRowsKept[I].Rows;
      FRemoteRowsName := PlName;
      FRemoteRowsVer := FRemoteLVer;
      FRemoteRowsSec := FRemoteRowsKept[I].Sec;
      FRemoteRowsGroups := FRemoteRowsKept[I].Groups;
      FRemoteRowsKept[I].Used := GetTickCount64;
      Exit;
    end;
  FRemoteRows := nil;
  FRemoteRowsGroups := nil;
  if SameText(PlName, FShownPl) then
  begin
    SetLength(FRemoteRows, FPl.EntryCount);
    for I := 0 to FPl.EntryCount - 1 do FRemoteRows[I] := RemoteRowOfEntry(FPl.Entry(I));
  end
  else
  begin
    P := FPlaylists.Find(PlName);
    if P <> nil then
    begin
      Host := TForm.CreateNew(nil);
      try
        Host.SetBounds(0, 0, 800, 600);
        Pane := TPlaylistPane.Create(Host);
        Pane.Parent := Host;
        Pane.SetBounds(0, 0, 800, 600);
        Pane.OnLookup := @LibLookup;
        FillPlaylistPane(Pane, P);
        SetLength(FRemoteRows, Pane.EntryCount);
        for I := 0 to Pane.EntryCount - 1 do FRemoteRows[I] := RemoteRowOfEntry(Pane.Entry(I));
      finally
        Host.Free;
      end;
    end;
  end;
  { the album of each row - a library track's as the tiles decide it, any
    other from the entry's tags and its folder - and the albums they form }
  HavePrev := False;
  PrevT := Default(TTrackInfo);
  for I := 0 to High(FRemoteRows) do
  begin
    if (I and 1023) = 1023 then KeepWindowAlive;
    if LibLookup(FRemoteRows[I].Path, T) then
    begin
      if HavePrev and (Pointer(T.Album) = Pointer(PrevT.Album))
        and (Pointer(T.AlbumArtist) = Pointer(PrevT.AlbumArtist))
        and (Pointer(T.FolderDir) = Pointer(PrevT.FolderDir)) then
      begin
        FRemoteRows[I].AlbumKey := FRemoteRows[I - 1].AlbumKey;
        FRemoteRows[I].Hash := FRemoteRows[I - 1].Hash;
        FRemoteRows[I].Album := FRemoteRows[I - 1].Album;
      end
      else
        RemoteAlbumOfTrack(T, FRemoteRows[I]);
      PrevT := T;
      HavePrev := True;
    end
    else
    begin
      HavePrev := False;
      RemoteAlbumOfFile(FRemoteRows[I].Path, FRemoteRows[I]);
    end;
  end;
  FRemoteRowsGroups := RemoteMarkGroups(FRemoteRows);
  FRemoteRowsName := PlName;
  FRemoteRowsVer := FRemoteLVer;
  FRemoteRowsSec := RemoteRowsSeconds(FRemoteRows);
  { kept in the place of the one used longest ago }
  Keep := 0;
  for I := 1 to High(FRemoteRowsKept) do
    if FRemoteRowsKept[I].Used < FRemoteRowsKept[Keep].Used then Keep := I;
  FRemoteRowsKept[Keep].Name := PlName;
  FRemoteRowsKept[Keep].Ver := FRemoteLVer;
  FRemoteRowsKept[Keep].Sec := FRemoteRowsSec;
  FRemoteRowsKept[Keep].Rows := FRemoteRows;
  FRemoteRowsKept[Keep].Groups := FRemoteRowsGroups;
  FRemoteRowsKept[Keep].Used := GetTickCount64;
end;

{ a device's question, answered to that device }
procedure TMainForm.RemoteAnswer(const ACmd: TRemoteCommand);
var
  Found: TRemoteFound;
  N: Integer;
begin
  case ACmd.Kind of
    rcQueueFind:
      begin
        RemoteMakeQueue;
        if ACmd.Value <> FRemoteQVer then
          RemoteLink.Reply(ACmd.Conn, RemoteQueueFoundGoneJson(ACmd.Value, ACmd.Text))
        else
        begin
          Found := RemoteFindRows(FRemoteQRows, ACmd.Text, N);
          RemoteLink.Reply(ACmd.Conn, RemoteQueueFoundJson(FRemoteQVer, ACmd.Text, N, Found));
        end;
      end;
    rcListFind:
      begin
        RemoteCheckLists;
        if (ACmd.Value <> FRemoteLVer) or not RemoteMakeListRows(ACmd.Value2) then
          RemoteLink.Reply(ACmd.Conn, RemoteListGoneJson(ACmd.Value2))
        else
        begin
          Found := RemoteFindRows(FRemoteRows, ACmd.Text, N);
          RemoteLink.Reply(ACmd.Conn, RemoteListFoundJson(FRemoteLVer, ACmd.Value2, ACmd.Text, N, Found));
        end;
      end;
    rcQueueRows:
      begin
        RemoteMakeQueue;
        RemoteLink.Reply(ACmd.Conn, RemoteQueueJson(FRemoteQVer, ACmd.Value, FRemoteQRows));
      end;
    rcQueueGroups:
      begin
        RemoteMakeQueue;
        RemoteLink.Reply(ACmd.Conn, RemoteGroupsJson(FRemoteQVer, ACmd.Value, Length(FRemoteQRows), FRemoteQGroups));
      end;
    rcLists:
      begin
        RemoteMakeLists;
        RemoteLink.Reply(ACmd.Conn, RemoteListsJson(FRemoteLVer, FRemoteLItems));
      end;
    rcEqList:
      begin
        { asked for: the folder is looked at now }
        RemoteMakeEqList(True);
        RemoteLink.Reply(ACmd.Conn, RemoteEqListJson(FRemoteEqVer, FRemoteEqNames));
      end;
    rcListRows:
      begin
        RemoteCheckLists;
        if (ACmd.Value <> FRemoteLVer) or not RemoteMakeListRows(ACmd.Value2) then
          RemoteLink.Reply(ACmd.Conn, RemoteListGoneJson(ACmd.Value2))
        else
          RemoteLink.Reply(ACmd.Conn, RemoteListJson(FRemoteLVer, ACmd.Value2, ACmd.Value3,
            FRemoteLItems[ACmd.Value2], FRemoteRowsSec, FRemoteRows));
      end;
    rcListGroups:
      begin
        RemoteCheckLists;
        if (ACmd.Value <> FRemoteLVer) or not RemoteMakeListRows(ACmd.Value2) then
          RemoteLink.Reply(ACmd.Conn, RemoteListGoneJson(ACmd.Value2))
        else
          RemoteLink.Reply(ACmd.Conn, RemoteListGroupsJson(FRemoteLVer, ACmd.Value2, ACmd.Value3,
            Length(FRemoteRows), FRemoteRowsGroups));
      end;
  end;
end;

{ a track of the queue played: the queue stays as it is, playing goes on
  from there (as a double-click on it in the playlist) }
procedure TMainForm.RemoteQueuePlay(AId: Integer);
var
  I: Integer;
begin
  I := FPlayback.QueueOriginalIndexOf(AId);
  if I >= 0 then StartQueueAt(I);
end;

{ Items taken out of the queue (ADrop: one flag for each item of the queue as
  it was filled) leave the playlist that plays, as with the Delete key; never
  from an auto-playlist. A playlist on screen does it through its pane
  (stored, the queue follows); one that is not is changed in the store and
  the queue is given without the tracks - all of them in one go. }
procedure TMainForm.RemoteQueueDrop(const ADrop: array of Boolean);
var
  P: PStoredPlaylist;
  Q, NewQ: PQueueItem;
  Ids: TIntArray;
  Entries, Old: TPlaylistEntries;
  QPaths, EPaths: array of string;
  EntryDrop: TRemoteFlags;
  L: TList;
  I, K, N: Integer;

  { ascending: the pane sorts what it gets by insertion, quick only for
    numbers that already rise }
  procedure SortIds(ALo, AHi: Integer);
  var
    Lo, Hi, Mid, T: Integer;
  begin
    while ALo < AHi do
    begin
      Lo := ALo;
      Hi := AHi;
      Mid := Ids[ALo + (AHi - ALo) div 2];
      repeat
        while Ids[Lo] < Mid do Inc(Lo);
        while Ids[Hi] > Mid do Dec(Hi);
        if Lo <= Hi then
        begin
          T := Ids[Lo];
          Ids[Lo] := Ids[Hi];
          Ids[Hi] := T;
          Inc(Lo);
          Dec(Hi);
        end;
      until Lo > Hi;
      if Hi - ALo < AHi - Lo then
      begin
        SortIds(ALo, Hi);
        ALo := Lo;
      end
      else
      begin
        SortIds(Lo, AHi);
        AHi := Hi;
      end;
    end;
  end;

begin
  if (FPlaylists = nil) or (Length(ADrop) <> FPlayback.QueueCount) then Exit;
  P := FPlaylists.Find(FPlayingPl);
  if (P = nil) or (P^.Kind = pkAuto) then Exit;
  N := 0;
  for K := 0 to High(ADrop) do
    if ADrop[K] then Inc(N);
  if N = 0 then Exit;
  if SameText(FShownPl, FPlayingPl) then
  begin
    Ids := nil;
    SetLength(Ids, N);
    I := 0;
    for K := 0 to High(ADrop) do
      if ADrop[K] then
      begin
        Q := FPlayback.QueueOriginalItemAt(K);
        if Q = nil then Exit;
        Ids[I] := Q^.TrackId;
        Inc(I);
      end;
    SortIds(0, High(Ids));
    FPl.RemoveEntriesById(Ids);
    Exit;
  end;
  QPaths := nil;
  SetLength(QPaths, Length(ADrop));
  for K := 0 to High(ADrop) do
  begin
    Q := FPlayback.QueueOriginalItemAt(K);
    if Q = nil then Exit;
    QPaths[K] := Q^.FilePath;
  end;
  Old := P^.Entries;
  EPaths := nil;
  SetLength(EPaths, Length(Old));
  for K := 0 to High(Old) do EPaths[K] := Old[K].FilePath;
  { which copy of a file each one is, when the playlist holds it more than
    once; an item the playlist has no entry for: nothing is taken out }
  if not RemoteEntriesToDrop(QPaths, EPaths, ADrop, EntryDrop) then Exit;
  Entries := nil;
  SetLength(Entries, Length(Old) - N);
  I := 0;
  for K := 0 to High(Old) do
    if not EntryDrop[K] then
    begin
      Entries[I] := Old[K];
      Inc(I);
    end;
  L := TList.Create;
  try
    for K := 0 to High(ADrop) do
    begin
      if ADrop[K] then Continue;
      Q := FPlayback.QueueOriginalItemAt(K);
      New(NewQ);
      NewQ^ := Q^;
      L.Add(NewQ);
    end;
    FPlaylists.SetEntries(P, Entries);
    FPlayback.SyncQueue(L);   // takes the items
  finally
    L.Free;
  end;
end;

{ Tracks taken out of the queue by their entry numbers; never the playing
  track. }
procedure TMainForm.RemoteQueueRemove(const AIds: array of Integer);
var
  Cur: PQueueItem;
  Drop: array of Boolean;
  I, K: Integer;
begin
  if Length(AIds) = 0 then Exit;
  Cur := FPlayback.GetCurrentItem;
  Drop := nil;
  SetLength(Drop, FPlayback.QueueCount);
  for I := 0 to High(AIds) do
  begin
    if (Cur <> nil) and (Cur^.TrackId = AIds[I]) then Continue;
    K := FPlayback.QueueOriginalIndexOf(AIds[I]);
    if (K >= 0) and (K <= High(Drop)) then Drop[K] := True;
  end;
  RemoteQueueDrop(Drop);
end;

{ Every track of the queue taken out but the playing one and the entries
  AKeep (rising numbers). The device saw the queue in the version AVer: in
  another one "all" would be other tracks, so nothing is done. }
procedure TMainForm.RemoteQueueRemoveAllBut(AVer: Integer; const AKeep: array of Integer);
var
  Cur, Q: PQueueItem;
  Drop: array of Boolean;
  K, Lo, Hi, Mid: Integer;
  Kept: Boolean;
begin
  RemoteMakeQueue;
  if AVer <> FRemoteQVer then Exit;
  Cur := FPlayback.GetCurrentItem;
  Drop := nil;
  SetLength(Drop, FPlayback.QueueCount);
  for K := 0 to High(Drop) do
  begin
    Q := FPlayback.QueueOriginalItemAt(K);
    if Q = nil then Exit;
    if (Cur <> nil) and (Q^.TrackId = Cur^.TrackId) then Continue;
    Kept := False;
    Lo := 0;
    Hi := High(AKeep);
    while Lo <= Hi do
    begin
      Mid := Lo + (Hi - Lo) div 2;
      if AKeep[Mid] = Q^.TrackId then
      begin
        Kept := True;
        Break;
      end;
      if AKeep[Mid] < Q^.TrackId then Lo := Mid + 1 else Hi := Mid - 1;
    end;
    Drop[K] := not Kept;
  end;
  RemoteQueueDrop(Drop);
end;
{ A playlist played from one of its tracks, as a double-click on it does:
  the program shows that playlist and plays it. The track is known by its
  place in the rows the device got, checked against its file. }
procedure TMainForm.RemoteListPlay(AVer, AList, AIndex: Integer);
var
  PlName, Path: string;
  E: Integer;
begin
  RemoteCheckLists;
  if (AVer <> FRemoteLVer) or (FRemoteLItemsVer <> FRemoteLVer) or (AList < 0) or (AList > High(FRemoteLItems)) then Exit;
  PlName := FRemoteLItems[AList].Name;
  Path := '';
  if SameText(FRemoteRowsName, PlName) and (FRemoteRowsVer = AVer) and (AIndex >= 0) and (AIndex <= High(FRemoteRows)) then
    Path := FRemoteRows[AIndex].Path;
  ShowPlaylist(PlName);
  if not SameText(FShownPl, PlName) then Exit;
  E := AIndex;
  if (Path <> '') and ((E < 0) or (E >= FPl.EntryCount) or not SameText(FPl.Entry(E).FilePath, Path)) then
    E := FPl.IndexOfFile(Path, E);
  if (E >= 0) and (E < FPl.EntryCount) then PlayEntry(E);
end;

{ ---- the library ---- }

{ The lists of the library were made from the library's records and from
  which groups the tree shows: a change counts their version up and the
  hidden pane's tree is built again (its places are found again by their
  names). }
procedure TMainForm.RemoteLibCheck;
var
  Sig: string;
begin
  Sig := IntToStr(RemoteLibChange) + '|' + IntToStr(Ord(AppSettings.Data.ShowLibArtist))
    + IntToStr(Ord(AppSettings.Data.ShowLibComposer)) + IntToStr(Ord(AppSettings.Data.ShowLibAlbum))
    + IntToStr(Ord(AppSettings.Data.ShowLibGenre));
  if Sig = FRemoteLibSig then Exit;
  FRemoteLibSig := Sig;
  if FRemoteLibVer = High(Integer) then FRemoteLibVer := 1 else Inc(FRemoteLibVer);
  FRemoteTilesKey := '';
  FRemoteFoundKey := '';
  if FRemoteLibPane <> nil then FRemoteLibPane.Populate;
end;

{ The library pane of the remote: never shown, filled from the same library
  as the one on screen. Its tree gives the levels as the program lists them,
  its tiles the albums in the program's orders; it writes no setting. }
function TMainForm.RemoteLibPane: TLibraryPane;
begin
  if FRemoteLibPane = nil then
  begin
    FRemoteLibHost := TForm.CreateNew(nil);
    FRemoteLibHost.SetBounds(0, 0, 800, 600);
    FRemoteLibPane := TLibraryPane.Create(FRemoteLibHost);
    FRemoteLibPane.Parent := FRemoteLibHost;
    FRemoteLibPane.SetBounds(0, 0, 800, 600);
    FRemoteLibPane.Tiles.OnSortChange := nil;
    FRemoteLibPane.Tiles.OnClearScope := nil;
    FRemoteLibPane.Tiles.OnCrumbClick := nil;
    FRemoteLibPane.Init(FLibrary, False);
  end;
  Result := FRemoteLibPane;
end;

{ the number of the list for this place or search: the one it has, or a new
  one (the oldest list goes when there are many) }
function TMainForm.RemoteLibListId(const APlace, AQuery: string): Integer;
const
  LISTS_KEPT = 64;
var
  I: Integer;
begin
  for I := 0 to High(FRemoteLibs) do
    if (FRemoteLibs[I].Place = APlace) and (FRemoteLibs[I].Query = AQuery) then Exit(FRemoteLibs[I].Id);
  if Length(FRemoteLibs) >= LISTS_KEPT then
  begin
    for I := 0 to High(FRemoteLibs) - 1 do FRemoteLibs[I] := FRemoteLibs[I + 1];
    SetLength(FRemoteLibs, Length(FRemoteLibs) - 1);
  end;
  if FRemoteLibNext >= REMOTE_NUMBER_MAX then FRemoteLibNext := 0;
  Inc(FRemoteLibNext);
  SetLength(FRemoteLibs, Length(FRemoteLibs) + 1);
  FRemoteLibs[High(FRemoteLibs)].Id := FRemoteLibNext;
  FRemoteLibs[High(FRemoteLibs)].Place := APlace;
  FRemoteLibs[High(FRemoteLibs)].Query := AQuery;
  Result := FRemoteLibNext;
end;

function TMainForm.RemoteLibListOf(ALid: Integer; out APlace, AQuery: string): Boolean;
var
  I: Integer;
begin
  APlace := '';
  AQuery := '';
  for I := 0 to High(FRemoteLibs) do
    if FRemoteLibs[I].Id = ALid then
    begin
      APlace := FRemoteLibs[I].Place;
      AQuery := FRemoteLibs[I].Query;
      Exit(True);
    end;
  Result := False;
end;

{ the node of a place with its children loaded (nil: the top, or a place
  that is gone) }
function TMainForm.RemoteLibNode(const APlace: string): TAuTreeNode;
begin
  Result := nil;
  if APlace = '' then Exit;
  Result := RemoteLibPane.Tree.NodeAtPath(APlace, True);
  if Result <> nil then RemoteLibPane.Tree.Expand(Result);
end;

{ the hidden pane's tiles show the albums of this place or search in the
  order of AView - as the pane on screen makes its tiles: a search gives the
  albums of the tracks found, the top and a group all albums, any other
  place its own tracks (a virtual folder those it leads to) }
procedure TMainForm.RemoteLibTiles(const APlace, AQuery: string; AView: Integer);
var
  Key: string;
  Pane: TLibraryPane;
  L, MTrk: TTrackList;
  Found, MArt, MAlb, MGen, MFld: TStringList;
  N: TAuTreeNode;
  A: TAuTreeNodeArray;
  I: Integer;
begin
  Pane := RemoteLibPane;
  Key := APlace + #2 + AQuery + #2 + IntToStr(RemoteViewSort(AView)) + #2
    + IntToStr(Ord(RemoteViewReverse(AView))) + #2 + IntToStr(FRemoteLibVer);
  if Key = FRemoteTilesKey then Exit;
  FRemoteTilesKey := Key;
  Pane.Tiles.Sort := TTileSort(RemoteViewSort(AView));
  Pane.Tiles.Reverse := RemoteViewReverse(AView);
  if FLibrary = nil then
  begin
    Pane.Tiles.SetTracks(nil, nil, '', '', '', False);
    Exit;
  end;
  L := TTrackList.Create;
  MTrk := TTrackList.Create;
  Found := TStringList.Create;
  MArt := TStringList.Create;
  MAlb := TStringList.Create;
  MGen := TStringList.Create;
  MFld := TStringList.Create;
  try
    Found.UseLocale := False;
    Found.CaseSensitive := True;
    Found.Sorted := True;
    Found.Duplicates := dupIgnore;
    if AQuery <> '' then
    begin
      FLibrary.SearchLibrary(AQuery, MArt, MAlb, MGen, MFld, MTrk);
      for I := 0 to MTrk.Count - 1 do Found.Add(MTrk[I]^.FilePath);
      KeepWindowAlive;
      FLibrary.GetAlbumsOfTracks(MTrk, L);
      Pane.Tiles.SetTracks(L, Found, AQuery, '', '', False);
    end
    else
    begin
      N := RemoteLibNode(APlace);
      if (N <> nil) and (Pane.NodeType(N) = lntTrack) then N := N.Parent;
      if (N = nil) or (Pane.NodeType(N) = lntCategory) then FLibrary.GetAllTracks(L)
      else
      begin
        A := nil;
        SetLength(A, 1);
        A[0] := N;
        Pane.CollectTracks(A, L);
      end;
      Pane.Tiles.SetTracks(L, nil, '', '', '', False);
    end;
  finally
    MFld.Free;
    MGen.Free;
    MAlb.Free;
    MArt.Free;
    Found.Free;
    MTrk.Free;
    L.Free;
  end;
end;

{ The tracks a search finds, as rows: album by album, with the albums they
  form (none when nearly every album has one track: a plain list). The tracks
  of an album mostly follow each other in what the library finds and share
  the texts of their tags, so a track with the album texts of the one before
  takes that one's album. }
procedure TMainForm.RemoteLibSearch(const AQuery: string);
var
  Key: string;
  MTrk: TTrackList;
  MArt, MAlb, MGen, MFld: TStringList;
  Q: TRemoteRows;
  I, Keep: Integer;
begin
  Key := AQuery + #2 + IntToStr(FRemoteLibVer);
  if Key = FRemoteFoundKey then Exit;
  FRemoteFoundKey := Key;
  { one of the few searches made last (another device's) }
  for I := 0 to High(FRemoteFoundKept) do
    if FRemoteFoundKept[I].Key = Key then
    begin
      FRemoteFound := FRemoteFoundKept[I].Rows;
      FRemoteFoundPaths := FRemoteFoundKept[I].Paths;
      FRemoteFoundGroups := FRemoteFoundKept[I].Groups;
      FRemoteFoundKept[I].Used := GetTickCount64;
      Exit;
    end;
  FRemoteFound := nil;
  FRemoteFoundPaths := nil;
  FRemoteFoundGroups := nil;
  if FLibrary = nil then Exit;
  MTrk := TTrackList.Create;
  MArt := TStringList.Create;
  MAlb := TStringList.Create;
  MGen := TStringList.Create;
  MFld := TStringList.Create;
  try
    FLibrary.SearchLibrary(AQuery, MArt, MAlb, MGen, MFld, MTrk);
    Q := nil;
    SetLength(Q, MTrk.Count);
    for I := 0 to MTrk.Count - 1 do
    begin
      if (I and 1023) = 1023 then KeepWindowAlive;
      Q[I] := Default(TRemoteRow);
      RemoteRowOfTrack(MTrk[I]^, Q[I]);
      Q[I].Path := MTrk[I]^.FilePath;
      if (I > 0) and (Pointer(MTrk[I]^.Album) = Pointer(MTrk[I - 1]^.Album))
        and (Pointer(MTrk[I]^.AlbumArtist) = Pointer(MTrk[I - 1]^.AlbumArtist))
        and (Pointer(MTrk[I]^.FolderDir) = Pointer(MTrk[I - 1]^.FolderDir)) then
      begin
        Q[I].AlbumKey := Q[I - 1].AlbumKey;
        Q[I].Hash := Q[I - 1].Hash;
        Q[I].Album := Q[I - 1].Album;
      end
      else
        RemoteAlbumOfTrack(MTrk[I]^, Q[I]);
    end;
    RemoteSortFound(Q);
    FRemoteFoundGroups := RemoteMarkGroups(Q);
    SetLength(FRemoteFound, Length(Q));
    SetLength(FRemoteFoundPaths, Length(Q));
    for I := 0 to High(Q) do
    begin
      FRemoteFound[I] := Default(TRemoteLibRow);
      FRemoteFound[I].Kind := REMOTE_LIB_TRACK;
      FRemoteFound[I].Caption := Q[I].Title;
      FRemoteFound[I].Sub := Q[I].Sub;
      FRemoteFound[I].Under := Q[I].Under;
      FRemoteFound[I].No := Q[I].No;
      FRemoteFound[I].Count := 1;
      FRemoteFoundPaths[I] := Q[I].Path;
    end;
    Keep := 0;
    for I := 1 to High(FRemoteFoundKept) do
      if FRemoteFoundKept[I].Used < FRemoteFoundKept[Keep].Used then Keep := I;
    FRemoteFoundKept[Keep].Key := Key;
    FRemoteFoundKept[Keep].Rows := FRemoteFound;
    FRemoteFoundKept[Keep].Paths := FRemoteFoundPaths;
    FRemoteFoundKept[Keep].Groups := FRemoteFoundGroups;
    FRemoteFoundKept[Keep].Used := GetTickCount64;
  finally
    MFld.Free;
    MGen.Free;
    MAlb.Free;
    MArt.Free;
    MTrk.Free;
  end;
end;

{ what a node of the tree is, for the page's picture of it }
function RemoteKindOfNode(APane: TLibraryPane; N: TAuTreeNode): Integer;
begin
  case APane.NodeType(N) of
    lntCategory: Result := REMOTE_LIB_GROUP;
    lntArtist: Result := REMOTE_LIB_ARTIST;
    lntGenre: Result := REMOTE_LIB_GENRE;
    lntComposer: Result := REMOTE_LIB_COMPOSER;
    lntTrack: Result := REMOTE_LIB_TRACK;
    lntFolder: if APane.IsVirtualLink(N) then Result := REMOTE_LIB_LINK else Result := REMOTE_LIB_FOLDER;
  else
    Result := REMOTE_LIB_ALBUM;
  end;
end;

{ a piece of a library list, for the device that asked }
procedure TMainForm.RemoteLibReply(AConn, ALid, AView, AFrom: Integer);
var
  Place, Query: string;
  Pane: TLibraryPane;
  N, C: TAuTreeNode;
  Rows: TRemoteLibRows;
  Path: TRemoteNames;
  Parts: TStringList;
  T: PLibTile;
  I, Count, Last: Integer;
begin
  RemoteLibCheck;
  if not RemoteLibListOf(ALid, Place, Query) then
  begin
    RemoteLink.Reply(AConn, RemoteLibGoneJson(ALid));
    Exit;
  end;
  Pane := RemoteLibPane;
  if AFrom < 0 then AFrom := 0;
  Rows := nil;
  Count := 0;
  if RemoteViewTiles(AView) then
  begin
    RemoteLibTiles(Place, Query, AView);
    Count := Pane.Tiles.TileCount;
    Last := Min(Count, AFrom + REMOTE_ROWS_PAGE) - 1;
    if Last >= AFrom then SetLength(Rows, Last - AFrom + 1);
    for I := AFrom to Last do
    begin
      T := Pane.Tiles.Tile(I);
      Rows[I - AFrom] := Default(TRemoteLibRow);
      if T = nil then Continue;
      Rows[I - AFrom].Caption := T^.Title;
      Rows[I - AFrom].Sub := T^.Artist;
      Rows[I - AFrom].Count := T^.PathCount;
      Rows[I - AFrom].Found := T^.Found;
      Rows[I - AFrom].Hash := GenerateAlbumHash(T^.RawArtist, T^.RawAlbum, T^.FolderDir);
    end;
  end
  else if Query <> '' then
  begin
    RemoteLibSearch(Query);
    Count := Length(FRemoteFound);
    Last := Min(Count, AFrom + REMOTE_ROWS_PAGE) - 1;
    if Last >= AFrom then SetLength(Rows, Last - AFrom + 1);
    for I := AFrom to Last do Rows[I - AFrom] := FRemoteFound[I];
  end
  else
  begin
    N := RemoteLibNode(Place);
    if Place = '' then Count := Pane.Tree.RootCount
    else if N <> nil then Count := N.Count;
    Last := Min(Count, AFrom + REMOTE_ROWS_PAGE) - 1;
    if Last >= AFrom then SetLength(Rows, Last - AFrom + 1);
    for I := AFrom to Last do
    begin
      if Place = '' then C := Pane.Tree.Roots(I) else C := N[I];
      Rows[I - AFrom] := Default(TRemoteLibRow);
      Rows[I - AFrom].Kind := RemoteKindOfNode(Pane, C);
      Rows[I - AFrom].Caption := C.Caption;
      Rows[I - AFrom].HasChildren := C.CanExpand;
    end;
  end;
  Path := nil;
  if Place <> '' then
  begin
    Parts := TStringList.Create;
    try
      Parts.Delimiter := #1;
      Parts.StrictDelimiter := True;
      Parts.DelimitedText := Place;
      SetLength(Path, Parts.Count);
      for I := 0 to Parts.Count - 1 do Path[I] := Parts[I];
    finally
      Parts.Free;
    end;
  end;
  RemoteLink.Reply(AConn, RemoteLibJson(ALid, AView, FRemoteLibVer, AFrom, Count, Path, Query, Rows));
end;

{ a device's question about the library }
procedure TMainForm.RemoteLibAnswer(const ACmd: TRemoteCommand);
var
  Place, Query: string;
  N: TAuTreeNode;
  I, P: Integer;
begin
  Place := '';
  Query := '';
  RemoteLibCheck;
  case ACmd.Kind of
    rcLibRows: RemoteLibReply(ACmd.Conn, ACmd.Value, ACmd.Value2, ACmd.Value3);
    rcLibGo: RemoteLibGo(ACmd, FPlayingPath);
    rcLibFind: RemoteLibReply(ACmd.Conn, RemoteLibListId('', Trim(ACmd.Text)), ACmd.Value, 0);
    rcLibGroups:
      { the albums of a found list; any other list has none }
      if not RemoteLibListOf(ACmd.Value, Place, Query) then
        RemoteLink.Reply(ACmd.Conn, RemoteLibGoneJson(ACmd.Value))
      else if (Query = '') or RemoteViewTiles(ACmd.Value2) then
        RemoteLink.Reply(ACmd.Conn, RemoteLibGroupsJson(ACmd.Value, ACmd.Value2, FRemoteLibVer, 0, 0, nil))
      else
      begin
        RemoteLibSearch(Query);
        RemoteLink.Reply(ACmd.Conn, RemoteLibGroupsJson(ACmd.Value, ACmd.Value2, FRemoteLibVer, ACmd.Value3,
          Length(FRemoteFound), FRemoteFoundGroups));
      end;
    rcLibOpen:
      begin
        { list 0 is the top of the library; else the row of a level of the tree }
        if ACmd.Value = 0 then
        begin
          RemoteLibReply(ACmd.Conn, RemoteLibListId('', ''), ACmd.Value3, 0);
          Exit;
        end;
        if not RemoteLibListOf(ACmd.Value, Place, Query) or (Query <> '') then
        begin
          RemoteLink.Reply(ACmd.Conn, RemoteLibGoneJson(ACmd.Value));
          Exit;
        end;
        { a row seen in another version of the library may be another one
          now: the list as it is, and the device chooses again }
        if ACmd.Value4 <> FRemoteLibVer then
        begin
          RemoteLibReply(ACmd.Conn, ACmd.Value, ACmd.Value3, 0);
          Exit;
        end;
        N := RemoteLibNode(Place);
        if Place = '' then
        begin
          if ACmd.Value2 >= RemoteLibPane.Tree.RootCount then Exit;
          N := RemoteLibPane.Tree.Roots(ACmd.Value2);
        end
        else
        begin
          if (N = nil) or (ACmd.Value2 >= N.Count) then Exit;
          N := N[ACmd.Value2];
        end;
        if not N.CanExpand then Exit;
        RemoteLibReply(ACmd.Conn, RemoteLibListId(RemoteLibPane.Tree.NodePath(N), ''), ACmd.Value3, 0);
      end;
    rcLibUp:
      begin
        if not RemoteLibListOf(ACmd.Value, Place, Query) then
        begin
          RemoteLink.Reply(ACmd.Conn, RemoteLibGoneJson(ACmd.Value));
          Exit;
        end;
        { a search leads back to the top; a place loses its last names }
        if Query <> '' then Place := ''
        else
          for I := 1 to ACmd.Value2 do
          begin
            P := LastDelimiter(#1, Place);
            if P = 0 then
            begin
              Place := '';
              Break;
            end;
            Place := Copy(Place, 1, P - 1);
          end;
        RemoteLibReply(ACmd.Conn, RemoteLibListId(Place, ''), ACmd.Value3, 0);
      end;
  end;
end;

{ the tracks of the rows ARows of a list as a device sees it in AView: a
  tile's album, a track a search found, or a row of the tree with all below
  it. Every row must be one the page offers this for, or nothing is given.
  AAllBut: every row of the list but ARows (rising numbers, maybe none).
  AName: the name of the row when it is one. }
function TMainForm.RemoteLibCollect(ALid, AView: Integer; const ARows: array of Integer; AAllBut: Boolean;
  AList: TTrackList; out AName: string): Boolean;
var
  Place, Query: string;
  Pane: TLibraryPane;
  N, C: TAuTreeNode;
  A: TAuTreeNodeArray;
  T: PLibTile;
  Tr: TTrackInfo;
  Paths: array of string;
  First: TRemoteFlags;
  All, Rest: TTrackList;
  Gone: TStringList;
  I, K, R, At: Integer;

  { R is one of ARows }
  function Named(ARow: Integer): Boolean;
  var
    Lo, Hi, Mid: Integer;
  begin
    Lo := 0;
    Hi := High(ARows);
    while Lo <= Hi do
    begin
      Mid := Lo + (Hi - Lo) div 2;
      if ARows[Mid] = ARow then Exit(True);
      if ARows[Mid] < ARow then Lo := Mid + 1 else Hi := Mid - 1;
    end;
    Result := False;
  end;

  procedure AddTile(ARow: Integer);
  var
    P: Integer;
  begin
    AName := T^.Title;
    for P := 0 to T^.PathCount - 1 do
      if FLibrary.TryGetTrack(T^.Paths[P], Tr) then AList.Add(Tr);
    if (ARow and 255) = 0 then KeepWindowAlive;
  end;

begin
  Result := False;
  AName := '';
  RemoteLibCheck;
  if (FLibrary = nil) or ((Length(ARows) = 0) and not AAllBut) or not RemoteLibListOf(ALid, Place, Query) then Exit;
  for K := 0 to High(ARows) do
    if ARows[K] < 0 then Exit;
  Pane := RemoteLibPane;
  if RemoteViewTiles(AView) then
  begin
    RemoteLibTiles(Place, Query, AView);
    if AAllBut then
    begin
      if (Length(ARows) > 0) and (ARows[High(ARows)] >= Pane.Tiles.TileCount) then Exit;
      for R := 0 to Pane.Tiles.TileCount - 1 do
      begin
        if Named(R) then Continue;
        T := Pane.Tiles.Tile(R);
        if T = nil then Exit;
        AddTile(R);
      end;
    end
    else
      for K := 0 to High(ARows) do
      begin
        T := Pane.Tiles.Tile(ARows[K]);
        if T = nil then Exit;
        AddTile(K);
      end;
  end
  else if Query <> '' then
  begin
    RemoteLibSearch(Query);
    if AAllBut then
    begin
      if (Length(ARows) > 0) and (ARows[High(ARows)] > High(FRemoteFound)) then Exit;
      for R := 0 to High(FRemoteFound) do
        if not Named(R) and FLibrary.TryGetTrack(FRemoteFoundPaths[R], Tr) then AList.Add(Tr);
    end
    else
      for K := 0 to High(ARows) do
      begin
        R := ARows[K];
        if R > High(FRemoteFound) then Exit;
        AName := FRemoteFound[R].Caption;
        if FLibrary.TryGetTrack(FRemoteFoundPaths[R], Tr) then AList.Add(Tr);
      end;
  end
  else
  begin
    N := RemoteLibNode(Place);
    if (Place <> '') and (N = nil) then Exit;
    A := nil;
    if AAllBut then
    begin
      { the top of the tree holds only the groups: the page offers none }
      if N = nil then Exit;
      if (Length(ARows) > 0) and (ARows[High(ARows)] >= N.Count) then Exit;
      if Pane.NodeType(N) <> lntCategory then
      begin
        { a level below a row is what that row leads to: taken as a whole in
          one go, not row by row (a row that is a folder is a walk over the
          library), and what the rows left out lead to is taken away again }
        SetLength(A, 1);
        A[0] := N;
        Pane.CollectTracks(A, AList);
        if (Length(ARows) > 0) and (AList.Count > 0) then
        begin
          SetLength(A, Length(ARows));
          for K := 0 to High(ARows) do A[K] := N[ARows[K]];
          Rest := TTrackList.Create;
          Gone := TStringList.Create;
          All := TTrackList.Create;
          try
            Pane.CollectTracks(A, Rest);
            Gone.UseLocale := False;
            Gone.CaseSensitive := True;
            Gone.Sorted := True;
            Gone.Duplicates := dupIgnore;
            for I := 0 to Rest.Count - 1 do Gone.Add(LowerCase(Rest[I]^.FilePath));
            All.AddList(AList);
            AList.Clear;
            for I := 0 to All.Count - 1 do
              if not Gone.Find(LowerCase(All[I]^.FilePath), At) then AList.Add(All[I]^);
          finally
            All.Free;
            Gone.Free;
            Rest.Free;
          end;
        end;
      end
      else
      begin
        { a group (all artists ...): its rows one by one }
        SetLength(A, N.Count);
        I := 0;
        for R := 0 to N.Count - 1 do
          if not Named(R) then
          begin
            A[I] := N[R];
            Inc(I);
          end;
        SetLength(A, I);
        Pane.CollectTracks(A, AList);
      end;
    end
    else
    begin
      SetLength(A, Length(ARows));
      for K := 0 to High(ARows) do
      begin
        R := ARows[K];
        if Place = '' then
        begin
          if R >= Pane.Tree.RootCount then Exit;
          C := Pane.Tree.Roots(R);
        end
        else
        begin
          if R >= N.Count then Exit;
          C := N[R];
        end;
        { not a whole group (all artists, all albums): the page offers none }
        if Pane.NodeType(C) = lntCategory then Exit;
        AName := C.Caption;
        A[K] := C;
      end;
      Pane.CollectTracks(A, AList);
    end;
  end;
  { several rows have no one name, and a track that two of them lead to (a
    piece under each of its composers) is given once }
  if (Length(ARows) > 1) or AAllBut then
  begin
    AName := '';
    Paths := nil;
    SetLength(Paths, AList.Count);
    for I := 0 to AList.Count - 1 do Paths[I] := AList[I]^.FilePath;
    First := RemoteFirstOfEach(Paths);
    K := 0;
    for I := 0 to High(First) do
      if First[I] then Inc(K);
    if K < AList.Count then
    begin
      All := TTrackList.Create;
      try
        All.AddList(AList);
        AList.Clear;
        for I := 0 to All.Count - 1 do
          if First[I] then AList.Add(All[I]^);
      finally
        All.Free;
      end;
    end;
  end;
  Result := AList.Count > 0;
end;
{ tracks can be added to the queue: it comes from a playlist that takes
  tracks. ACanNext: also right behind the playing track - not with shuffle
  (what follows is then not what lies behind it) and not in a playlist that
  is shown in another order than it was filled (it places tracks itself). }
function TMainForm.RemoteCanAdd(out ACanNext: Boolean): Boolean;
var
  P: PStoredPlaylist;
  SM: TPlSortMode;
  Rev, Sorted: Boolean;
begin
  ACanNext := False;
  Result := False;
  if (FPlayback = nil) or (FPlaylists = nil) or (FPlayback.QueueCount = 0) then Exit;
  P := FPlaylists.Find(FPlayingPl);
  if (P = nil) or (P^.Kind = pkAuto) then Exit;
  Result := True;
  if (FPlayback.ShuffleMode <> smOff) or (FPlayback.State = psStopped) or (FPlayback.GetCurrentItem = nil) then Exit;
  if SameText(FShownPl, FPlayingPl) then Sorted := FPl.SortActive
  else if PlGroupMode(P) = gmFlat then Sorted := P^.FlatSort <> ''
  else
  begin
    DecodeSort(P^.SortMode, SM, Rev);
    Sorted := (SM <> psAdded) or Rev;
  end;
  ACanNext := not Sorted;
end;

{ Tracks into the playlist that plays, at its end or (ANext) behind the
  playing track. A playlist on screen takes them through its pane (stored,
  the queue follows); one that is not gets them into its stored entries and
  the queue at the same place. }
procedure TMainForm.RemoteAddTracks(AList: TTrackList; ANext: Boolean);
var
  P: PStoredPlaylist;
  Cur, Q, NewQ: PQueueItem;
  Entries, Old: TPlaylistEntries;
  L: TList;
  CanNext: Boolean;
  I, K, At, MaxId: Integer;
begin
  if (AList.Count = 0) or not RemoteCanAdd(CanNext) then Exit;
  if ANext and not CanNext then Exit;
  P := FPlaylists.Find(FPlayingPl);
  Cur := FPlayback.GetCurrentItem;
  if SameText(FShownPl, FPlayingPl) then
  begin
    At := -1;
    if ANext and (Cur <> nil) then
    begin
      K := FPl.IndexOfId(Cur^.TrackId);
      if K >= 0 then At := K + 1;
    end;
    FPl.AddTracks(AList, At);
    Exit;
  end;
  Old := P^.Entries;
  At := Length(Old);
  { the queue was made from these entries in their order: the playing
    track's place is the same in both }
  if ANext and (Cur <> nil) and (FPlayback.QueueCount = Length(Old)) then
  begin
    K := FPlayback.QueueOriginalIndexOf(Cur^.TrackId);
    if K >= 0 then At := K + 1;
  end;
  Entries := nil;
  SetLength(Entries, Length(Old) + AList.Count);
  for I := 0 to At - 1 do Entries[I] := Old[I];
  for I := 0 to AList.Count - 1 do Entries[At + I] := uPlaylistRows.EntryFromTrack(AList[I]^);
  for I := At to High(Old) do Entries[I + AList.Count] := Old[I];
  MaxId := 0;
  for I := 0 to FPlayback.QueueCount - 1 do
  begin
    Q := FPlayback.QueueOriginalItemAt(I);
    if (Q <> nil) and (Q^.TrackId > MaxId) then MaxId := Q^.TrackId;
  end;
  L := TList.Create;
  try
    if FPlayback.QueueCount <> Length(Old) then At := FPlayback.QueueCount;
    for I := 0 to FPlayback.QueueCount do
    begin
      if I = At then
        for K := 0 to AList.Count - 1 do
        begin
          New(NewQ);
          NewQ^.FilePath := AList[K]^.FilePath;
          NewQ^.Album := LowerCase(AList[K]^.Album + '|' + ExcludeTrailingPathDelimiter(ExtractFilePath(AList[K]^.FilePath)));
          NewQ^.TrackId := MaxId + K + 1;
          NewQ^.SourceID := FPlayingPl;
          L.Add(NewQ);
        end;
      Q := FPlayback.QueueOriginalItemAt(I);
      if Q = nil then Continue;
      New(NewQ);
      NewQ^ := Q^;
      L.Add(NewQ);
    end;
    FPlaylists.SetEntries(P, Entries);
    FPlayback.SyncQueue(L);   // takes the items
  finally
    L.Free;
  end;
end;

{ how many tracks the playlist that plays has }
function TMainForm.RemotePlayingCount: Integer;
var
  P: PStoredPlaylist;
begin
  Result := 0;
  if SameText(FShownPl, FPlayingPl) then Exit(FPl.EntryCount);
  if FPlaylists = nil then Exit;
  P := FPlaylists.Find(FPlayingPl);
  if P <> nil then Result := Length(P^.Entries);
end;

{ what a device does with a row of the library, or with several: play them
  now (as Play in the library: the Default playlist is emptied, filled and
  played), put them behind the playing track, or add them to the queue. The
  tracks go in the order of the rows. The device hears what was done. }
procedure TMainForm.RemoteLibAction(const ACmd: TRemoteCommand);
var
  L: TTrackList;
  What, Note: string;
  Kind: TRemoteCmdKind;
  Rows: TRemoteNumbers;
begin
  L := TTrackList.Create;
  try
    Note := '';
    RemoteLibCheck;
    Kind := RemoteLibActionOf(ACmd, Rows);
    { the rows were seen in another version of the library: they may be
      other albums now, so nothing is done with them }
    if ACmd.Value4 <> FRemoteLibVer then Note := 'The library changed. Choose again.'
    else if not RemoteLibCollect(ACmd.Value, ACmd.Value2, Rows, RemoteAllBut(ACmd), L, What) then Note := 'Nothing to play there.'
    else Note := RemoteTracksAction(Kind, L, What);
    if (Note <> '') and (ACmd.Conn > 0) then RemoteLink.Reply(ACmd.Conn, RemoteNoteJson(Note));
  finally
    L.Free;
  end;
end;

{ Tracks played now (the Default playlist is replaced, as Play in the library
  does), put behind the playing track or added to the queue; the line for the
  device that asked. AWhat: a name for what is played ('' counts the tracks). }
function TMainForm.RemoteTracksAction(AKind: TRemoteCmdKind; AList: TTrackList; const AWhat: string): string;
var
  CanNext: Boolean;
begin
  Result := '';
  case AKind of
    rcLibPlay:
      begin
        LibPlayTracks(AList);
        if AWhat <> '' then Result := 'Playing ' + AWhat
        else if AList.Count = 1 then Result := 'Playing 1 track'
        else Result := Format('Playing %d tracks', [AList.Count]);
      end;
    rcLibNext, rcLibAdd:
      if not RemoteCanAdd(CanNext) or ((AKind = rcLibNext) and not CanNext) then
        Result := 'Not possible now.'
      else if not RemoteAddAllowed(AList.Count, RemotePlayingCount) then
        Result := Format('Too many tracks at once (%d). Add a smaller part.', [AList.Count])
      else
      begin
        RemoteAddTracks(AList, AKind = rcLibNext);
        if AList.Count = 1 then Result := '1 track ' else Result := IntToStr(AList.Count) + ' tracks ';
        if AKind = rcLibNext then Result := Result + 'will play next'
        else Result := Result + 'added to the queue';
      end;
  end;
end;

{ Rows of a playlist - several, or all but some - played, put behind the
  playing track or added to the queue. The playlist itself is not changed.
  Only tracks the library has can go: a file outside it is passed over. }
procedure TMainForm.RemoteListAction(const ACmd: TRemoteCommand);
var
  L: TTrackList;
  Picked: TRemoteFlags;
  Tr: TTrackInfo;
  Note: string;
  Kind: TRemoteCmdKind;
  I: Integer;
begin
  L := TTrackList.Create;
  try
    Note := '';
    RemoteCheckLists;
    case ACmd.Value3 of
      REMOTE_SELECT_PLAY: Kind := rcLibPlay;
      REMOTE_SELECT_NEXT: Kind := rcLibNext;
    else
      Kind := rcLibAdd;
    end;
    { rows seen in another version of the playlists may be other tracks now }
    if (ACmd.Value <> FRemoteLVer) or not RemoteMakeListRows(ACmd.Value2) then
      Note := 'The playlist changed. Choose again.'
    else if not RemoteSelectionAllowed(FRemoteLItems[ACmd.Value2], ACmd.Value3) then
      Note := 'Play now would replace this playlist. Play a track of it instead.'
    else if not RemotePickRows(Length(FRemoteRows), ACmd.Rows, RemoteAllBut(ACmd), Picked) then
      Note := 'Nothing to play there.'
    else
    begin
      if FLibrary <> nil then
        for I := 0 to High(FRemoteRows) do
        begin
          if (I and 1023) = 1023 then KeepWindowAlive;
          if Picked[I] and FLibrary.TryGetTrack(FRemoteRows[I].Path, Tr) then L.Add(Tr);
        end;
      if L.Count = 0 then Note := 'Nothing to play there.'
      else Note := RemoteTracksAction(Kind, L, '');
    end;
    if (Note <> '') and (ACmd.Conn > 0) then RemoteLink.Reply(ACmd.Conn, RemoteNoteJson(Note));
  finally
    L.Free;
  end;
end;

{ The place of a folder in the tree of the library, found from the library
  folders downwards ('' when it is not below one of them). }
function TMainForm.RemoteLibFolderPlace(const ADir: string): string;
var
  Pane: TLibraryPane;
  N, C, Deeper: TAuTreeNode;
  Dir, P: string;
  I, Depth: Integer;
begin
  Result := '';
  Pane := RemoteLibPane;
  Dir := ExcludeTrailingPathDelimiter(ADir);
  N := nil;
  for I := 0 to Pane.Tree.RootCount - 1 do
    if Pane.Category(Pane.Tree.Roots(I)) = lcFolders then N := Pane.Tree.Roots(I);
  if (N = nil) or (Dir = '') then Exit;
  for Depth := 0 to 64 do
  begin
    Pane.Tree.Expand(N);
    Deeper := nil;
    for I := 0 to N.Count - 1 do
    begin
      C := N[I];
      if (Pane.NodeType(C) <> lntFolder) or Pane.IsVirtualLink(C) then Continue;
      P := ExcludeTrailingPathDelimiter(C.Path);
      if SameText(P, Dir) then Exit(Pane.Tree.NodePath(C));
      if SameText(Copy(Dir, 1, Length(P) + 1), P + PathDelim) then
      begin
        Deeper := C;
        Break;
      end;
    end;
    if Deeper = nil then Exit;
    N := Deeper;
  end;
end;

{ the place of an artist in the Artists group of the tree: the album artist,
  else the artist ('' when the group is not shown or has neither) }
function TMainForm.RemoteLibArtistPlace(const AAlbumArtist, AArtist: string): string;
var
  Pane: TLibraryPane;
  N: TAuTreeNode;
  Names: array[0..1] of string;
  I, K: Integer;
begin
  Result := '';
  Pane := RemoteLibPane;
  N := nil;
  for I := 0 to Pane.Tree.RootCount - 1 do
    if Pane.Category(Pane.Tree.Roots(I)) = lcArtists then N := Pane.Tree.Roots(I);
  if N = nil then Exit;
  Pane.Tree.Expand(N);
  Names[0] := AAlbumArtist;
  Names[1] := AArtist;
  for K := 0 to 1 do
    if Names[K] <> '' then
      for I := 0 to N.Count - 1 do
        if SameText(N[I].Text, Names[K]) then Exit(Pane.Tree.NodePath(N[I]));
end;

{ The library opened where the track APath belongs: at the folder of its
  album, or at its artist - the artist's place in the tree, else what a search
  for the name finds. The device gets that list as if it had opened it, or a
  line that says why not. }
procedure TMainForm.RemoteLibGo(const ACmd: TRemoteCommand; const APath: string);
var
  T: TTrackInfo;
  Place, Shown: string;
begin
  RemoteLibCheck;
  if (APath = '') or (FLibrary = nil) or not FLibrary.TryGetTrack(APath, T) then
  begin
    RemoteLink.Reply(ACmd.Conn, RemoteNoteJson('This track is not in the library.'));
    Exit;
  end;
  if ACmd.Value = REMOTE_GO_ARTIST then
  begin
    Place := RemoteLibArtistPlace(T.AlbumArtist, T.Artist);
    if Place = '' then
    begin
      Shown := Trim(T.AlbumArtist);
      if Shown = '' then Shown := Trim(T.Artist);
      Shown := Copy(Shown, 1, REMOTE_SEARCH_MAX);
      if Length(Shown) < REMOTE_SEARCH_MIN then
        RemoteLink.Reply(ACmd.Conn, RemoteNoteJson('This track names no artist.'))
      else
        RemoteLibReply(ACmd.Conn, RemoteLibListId('', Shown), ACmd.Value2, 0);
      Exit;
    end;
  end
  else
  begin
    Place := RemoteLibFolderPlace(ExtractFilePath(CueRealFile(T.FilePath)));
    if Place = '' then
    begin
      RemoteLink.Reply(ACmd.Conn, RemoteNoteJson('The folder of this album is not in the library.'));
      Exit;
    end;
  end;
  RemoteLibReply(ACmd.Conn, RemoteLibListId(Place, ''), ACmd.Value2, 0);
end;

{ One track's rating and heart, asked for or set by a device: a track of the
  queue, of a playlist or of the library's list view. Only a track the
  library has can have them; the device hears what the track has now. }
procedure TMainForm.RemoteTrack(const ACmd: TRemoteCommand);
var
  L: TTrackList;
  T: TTrackInfo;
  St: PUserTrackStats;
  Path, Shown, Primary, Fallback: string;
  Known, Fav: Boolean;
  I, Rating: Integer;
begin
  Path := '';
  case ACmd.Kind of
    rcQueueTrack:
      begin
        RemoteMakeQueue;
        for I := 0 to High(FRemoteQRows) do
          if FRemoteQRows[I].Id = ACmd.Value2 then
          begin
            Path := FRemoteQRows[I].Path;
            Break;
          end;
      end;
    rcListTrack:
      begin
        RemoteCheckLists;
        if (ACmd.Value2 = FRemoteLVer) and RemoteMakeListRows(ACmd.Value3) and (ACmd.Value4 <= High(FRemoteRows)) then
          Path := FRemoteRows[ACmd.Value4].Path;
      end;
    rcLibTrack:
      begin
        RemoteLibCheck;
        if ACmd.Value3 = FRemoteLibVer then
        begin
          L := TTrackList.Create;
          try
            { the list view (view 0): a row that is one track }
            if RemoteLibCollect(ACmd.Value2, 0, [ACmd.Value4], False, L, Shown) and (L.Count = 1) then
              Path := L[0]^.FilePath;
          finally
            L.Free;
          end;
        end;
      end;
  end;
  Known := (Path <> '') and (FLibrary <> nil) and (UserStatsManager <> nil) and FLibrary.TryGetTrack(Path, T)
    and FLibrary.TrackStatsKeys(Path, Primary, Fallback);
  if Known and (ACmd.Value >= REMOTE_TRACK_ALBUM) then
  begin
    RemoteAlbumOfTrackRated(ACmd, T);
    Exit;
  end;
  if Known and (ACmd.Value >= REMOTE_TRACK_RATE) then
    UserStatsManager.SetRatingOf(Primary, Fallback, EnsureRange(ACmd.Value - REMOTE_TRACK_RATE, 0, REMOTE_RATING_MAX))
  else if Known and (ACmd.Value = REMOTE_TRACK_HEART) then
    FLibrary.ToggleAlbumFavorite(T.AlbumArtist, T.Album, T.Title);
  if Known and (ACmd.Value <> REMOTE_TRACK_ASK) then
  begin
    FPl.RefreshRatings;
    PlRatingChanged(nil);
  end;
  Rating := 0;
  Fav := False;
  if Known then
  begin
    St := UserStatsManager.PeekStatsOf(Primary, Fallback);
    if St <> nil then
    begin
      Rating := EnsureRange(St^.Rating, 0, REMOTE_RATING_MAX);
      Fav := St^.IsFavorite;
    end;
  end;
  if ACmd.Conn > 0 then RemoteLink.Reply(ACmd.Conn, RemoteTrackJson(RemoteTrackOf(ACmd), Known, Rating, Fav));
end;

{ The rating and heart of the whole album a track belongs to (an album as the
  album tiles have it), asked for or set. Stars go to every track. The heart
  is the program's own album heart: it is on while one track of the album is
  a favourite; turning it on makes the tracks without a rating favourites
  with five stars and leaves the ratings of 1 to 4, turning it off takes the
  favourites and their five stars away. }
procedure TMainForm.RemoteAlbumOfTrackRated(const ACmd: TRemoteCommand; const ATrack: TTrackInfo);
var
  One, All: TTrackList;
  What, Common, I, Unrated, Five, Fav: Integer;
  Mixed: Boolean;

  { what the album's tracks have now; the first track without a rating, with
    five stars and that is a favourite (-1: none) }
  procedure Gather;
  var
    K, R: Integer;
    P, F: string;
    St: PUserTrackStats;
    IsFav: Boolean;
  begin
    Common := -1;
    Mixed := False;
    Unrated := -1;
    Five := -1;
    Fav := -1;
    for K := 0 to All.Count - 1 do
    begin
      R := 0;
      IsFav := False;
      if FLibrary.TrackStatsKeys(All[K]^.FilePath, P, F) then
      begin
        St := UserStatsManager.PeekStatsOf(P, F);
        if St <> nil then
        begin
          R := EnsureRange(St^.Rating, 0, REMOTE_RATING_MAX);
          IsFav := St^.IsFavorite;
        end;
      end;
      if Common < 0 then Common := R
      else if R <> Common then Mixed := True;
      if (R = 0) and (Unrated < 0) then Unrated := K;
      if (R = REMOTE_RATING_MAX) and (Five < 0) then Five := K;
      if IsFav and (Fav < 0) then Fav := K;
    end;
    if (Common < 0) or Mixed then Common := 0;
  end;

var
  P, F: string;
begin
  What := ACmd.Value - REMOTE_TRACK_ALBUM;
  One := TTrackList.Create;
  All := TTrackList.Create;
  try
    One.Add(ATrack);
    FLibrary.GetAlbumsOfTracks(One, All);
    Gather;
    if (What >= REMOTE_TRACK_RATE) and (All.Count > 0) then
    begin
      for I := 0 to All.Count - 1 do
        if FLibrary.TrackStatsKeys(All[I]^.FilePath, P, F) then
          UserStatsManager.SetRatingOf(P, F, EnsureRange(What - REMOTE_TRACK_RATE, 0, REMOTE_RATING_MAX));
    end
    else if (What = REMOTE_TRACK_HEART) and (All.Count > 0) then
    begin
      { the program's heart is turned for one track and takes the album with
        it: to turn it off a track that is a favourite is named; to turn it
        on one without a rating, so that no rating of 1 to 4 is overwritten }
      if Fav >= 0 then I := Fav
      else if Unrated >= 0 then I := Unrated
      else I := Five;
      { every track has its own rating of 1 to 4: the heart would have to
        change one of them, so it stays off and the device hears why }
      if I >= 0 then FLibrary.ToggleAlbumFavorite(All[I]^.AlbumArtist, All[I]^.Album, All[I]^.Title)
      else if ACmd.Conn > 0 then
        RemoteLink.Reply(ACmd.Conn, RemoteNoteJson('Every track of this album has its own rating. The heart would change one of them.'));
    end;
    if What <> REMOTE_TRACK_ASK then
    begin
      FPl.RefreshRatings;
      PlRatingChanged(nil);
      Gather;
    end;
    if ACmd.Conn > 0 then
      RemoteLink.Reply(ACmd.Conn, RemoteAlbumJson(RemoteTrackOf(ACmd), All.Count, Common, Mixed, Fav >= 0));
  finally
    All.Free;
    One.Free;
  end;
end;

{ Rows of the library or of a playlist added at the end of a playlist, as
  Add to playlist in the program does. The playlist that plays takes them
  into the queue too. Only tracks the library has can go. }
procedure TMainForm.RemoteToList(const ACmd: TRemoteCommand);
var
  L: TTrackList;
  Picked: TRemoteFlags;
  Tr: TTrackInfo;
  Note, What, Shown: string;
  FromList, CanNext: Boolean;
  I, Source, ListsVer: Integer;
begin
  L := TTrackList.Create;
  try
    Note := '';
    RemoteCheckLists;
    RemoteMakeLists;
    FromList := ACmd.Kind in [rcListSomeTo, rcListAllTo];
    if FromList then
    begin
      Source := ACmd.Value2;
      ListsVer := ACmd.Value;
    end
    else
    begin
      Source := -1;
      ListsVer := ACmd.Value3;
    end;
    { a playlist seen in another version of the list may be another one now }
    if ListsVer <> FRemoteLVer then Note := 'The playlists changed. Choose again.'
    else if not RemoteAddTarget(FRemoteLItems, ACmd.Value5, Source) then Note := 'Nothing can be added to that playlist.'
    else if FromList then
    begin
      if not RemoteMakeListRows(Source) or not RemotePickRows(Length(FRemoteRows), ACmd.Rows, RemoteAllBut(ACmd), Picked) then
        Note := 'Nothing to add there.'
      else if FLibrary <> nil then
        for I := 0 to High(FRemoteRows) do
        begin
          if (I and 1023) = 1023 then KeepWindowAlive;
          if Picked[I] and FLibrary.TryGetTrack(FRemoteRows[I].Path, Tr) then L.Add(Tr);
        end;
    end
    else
    begin
      RemoteLibCheck;
      if ACmd.Value4 <> FRemoteLibVer then Note := 'The library changed. Choose again.'
      else if not RemoteLibCollect(ACmd.Value, ACmd.Value2, ACmd.Rows, RemoteAllBut(ACmd), L, What) then
        Note := 'Nothing to add there.';
    end;
    if Note = '' then
    begin
      Shown := FRemoteLItems[ACmd.Value5].Name;
      if L.Count = 0 then Note := 'Nothing to add there.'
      else if not RemoteAddAllowed(L.Count, FRemoteLItems[ACmd.Value5].Count) then
        Note := Format('Too many tracks at once (%d). Add a smaller part.', [L.Count])
      else
      begin
        if SameText(Shown, FPlayingPl) and RemoteCanAdd(CanNext) then RemoteAddTracks(L, False)
        else AddTracksToPlaylist(Shown, L);
        if L.Count = 1 then Note := '1 track added to ' + Shown
        else Note := Format('%d tracks added to %s', [L.Count, Shown]);
      end;
    end;
    if (Note <> '') and (ACmd.Conn > 0) then RemoteLink.Reply(ACmd.Conn, RemoteNoteJson(Note));
  finally
    L.Free;
  end;
end;

{$IFDEF DEBUG}
{ ---- --remote-demo: the remote control shows and changes made-up playlists
  and a made-up queue of the demo library; nothing is played and nothing of
  the player is touched ---- }
const
  REMOTE_DEMO_TITLES: array[0..2] of string =
    ('Blue Hour', 'Sleeper Car', 'Concerto No. 2 "Tide": II. Adagio');
  REMOTE_DEMO_SOURCES: array[0..2] of string =
    ('FLAC  •  16 bit / 44.1 kHz', 'FLAC  •  24 bit / 96 kHz', 'FLAC  •  24 bit / 192 kHz');
  REMOTE_DEMO_SIGNALS: array[0..2] of Integer =
    (REMOTE_SIGNAL_BITPERFECT, REMOTE_SIGNAL_CHANGED, REMOTE_SIGNAL_BITPERFECT);
  REMOTE_DEMO_LINES: array[0..2] of string = ('', 'Resample: 192 kHz', '');
  { the albums of the made-up rows, with the cover of the demo library each has }
  REMOTE_DEMO_ARTISTS: array[0..2] of string =
    ('The Example Quartet', 'The Example Quartet', 'Northbound Chamber Orchestra');
  REMOTE_DEMO_ALBUM_NAMES: array[0..2] of string = ('First Light', 'Night Train', 'Seasons in Blue');
  REMOTE_DEMO_COVERS: array[0..2] of Integer = (0, 1, 3);
  REMOTE_DEMO_WORDS: array[0..15] of string = ('Quiet Harbour', 'Sunday Waltz', 'Lamplighter',
    'First Light', 'Night Train', 'Sleeper Car', 'Low Tide', 'Moon Pool', 'After Hours', 'Salt in the Air',
    'Ropes and Rain', 'Blue Hour', 'Northern Lights', 'Paper Boats', 'Slow River', 'Last Ferry');
  { name, tracks, auto-playlist: in the order of the program's menus }
  REMOTE_DEMO_LISTS = 5;
  { the made-up profiles of the parametric EQ }
  REMOTE_DEMO_EQS: array[0..2] of string = ('Headphones A', 'Living room', 'Desk speakers');
  REMOTE_DEMO_LIST_NAMES: array[0..REMOTE_DEMO_LISTS - 1] of string =
    ('Default Playlist', 'Evening', 'Everything', 'Favourites', 'Recently added');
  REMOTE_DEMO_LIST_COUNTS: array[0..REMOTE_DEMO_LISTS - 1] of Integer = (12, 8, 45000, 40, 250);
  REMOTE_DEMO_LIST_AUTO: array[0..REMOTE_DEMO_LISTS - 1] of Boolean = (False, False, False, True, True);

function TMainForm.RemoteDemoListItems: TRemoteListItems;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, REMOTE_DEMO_LISTS);
  for I := 0 to REMOTE_DEMO_LISTS - 1 do
  begin
    Result[I].Name := REMOTE_DEMO_LIST_NAMES[I];
    Result[I].Count := REMOTE_DEMO_LIST_COUNTS[I];
    Result[I].Auto := REMOTE_DEMO_LIST_AUTO[I];
    Result[I].Playing := I = FRemoteDemoQList;
    Result[I].PlayTarget := I = 0;
  end;
end;

{ the rows of made-up playlist AList (the last one asked for is kept); the
  album of a row is in its Path as its number }
function TMainForm.RemoteDemoListRows(AList: Integer): TRemoteRows;
var
  I, G: Integer;
begin
  if FRemoteDemoRowsN = AList + 1 then Exit(FRemoteDemoRows);
  Result := nil;
  if (AList < 0) or (AList >= REMOTE_DEMO_LISTS) then Exit;
  SetLength(Result, REMOTE_DEMO_LIST_COUNTS[AList]);
  for I := 0 to High(Result) do
  begin
    if (AList = 0) and (I < 3) then
    begin
      G := I;
      Result[I].Title := REMOTE_DEMO_TITLES[I];
    end
    else
    begin
      G := (I div 8 + AList) mod 3;
      Result[I].Title := REMOTE_DEMO_WORDS[(I * 5 + AList * 3) mod 16];
      if I >= 16 then Result[I].Title := Result[I].Title + ' ' + IntToStr(I div 16 + 1);
    end;
    Result[I].Id := I + 1;
    Result[I].Sub := RemoteSubText(REMOTE_DEMO_ARTISTS[G], REMOTE_DEMO_ALBUM_NAMES[G]);
    Result[I].Artist := REMOTE_DEMO_ARTISTS[G];
    Result[I].AlbumArtist := REMOTE_DEMO_ARTISTS[G];
    Result[I].Album := REMOTE_DEMO_ALBUM_NAMES[G];
    Result[I].AlbumKey := 'demo' + IntToStr(G);
    Result[I].Seconds := 140 + (I * 37 + AList * 11) mod 320;
    Result[I].Path := IntToStr(G);
  end;
  { each row's number and artist under its album's heading }
  RemoteMarkGroups(Result);
  FRemoteDemoRows := Result;
  FRemoteDemoRowsN := AList + 1;
end;

{ the made-up track at place ATrack of the made-up queue }
procedure TMainForm.RemoteDemoShow(ATrack: Integer);
var
  Bytes: TBytes;
  Jpeg, A, B: string;
  G: Integer;
begin
  if Length(FRemoteDemoQ) = 0 then Exit;
  ATrack := ((ATrack mod Length(FRemoteDemoQ)) + Length(FRemoteDemoQ)) mod Length(FRemoteDemoQ);
  FRemoteDemoTrack := ATrack;
  G := StrToIntDef(FRemoteDemoQ[ATrack].Path, 0);
  FRemoteDemoNow.Title := FRemoteDemoQ[ATrack].Title;
  FRemoteDemoNow.Artist := REMOTE_DEMO_ARTISTS[G];
  FRemoteDemoNow.Album := REMOTE_DEMO_ALBUM_NAMES[G];
  FRemoteDemoNow.Source := REMOTE_DEMO_SOURCES[G];
  FRemoteDemoNow.DurSec := FRemoteDemoQ[ATrack].Seconds;
  FRemoteDemoNow.Signal := REMOTE_DEMO_SIGNALS[G];
  FRemoteDemoNow.SignalLine := REMOTE_DEMO_LINES[G];
  Bytes := DemoAlbumCover(REMOTE_DEMO_COVERS[G], 640, A, B);
  Jpeg := '';
  if Length(Bytes) > 0 then SetString(Jpeg, PAnsiChar(@Bytes[0]), Length(Bytes));
  FRemoteDemoNow.CoverId := RemoteLink.SetCover(Jpeg);
  FRemoteDemoPos := 0;
  FRemoteDemoAt := GetTickCount64;
end;

procedure TMainForm.RemoteDemoCommand(const ACmd: TRemoteCommand);
var
  I, K, N, At: Integer;
  Items: TRemoteListItems;
  Rows, Add: TRemoteRows;
  L: TTrackList;
  What, Note: string;
  Kind: TRemoteCmdKind;
  Picked: TRemoteNumbers;
  Keep: TRemoteRows;
  Gone: Boolean;
  Flags: TRemoteFlags;
  Found: TRemoteFound;

  { rows played now (they become the made-up queue), put behind the playing
    track or added to it; the line for the device }
  function DemoPut(AKind: TRemoteCmdKind; const ARows: TRemoteRows; const AWhat: string): string;
  var
    J, Old, Place: Integer;
  begin
    if AKind = rcLibPlay then
    begin
      FRemoteDemoQ := Copy(ARows);
      FRemoteDemoQList := 0;
      Inc(FRemoteDemoLVer);
      if AWhat <> '' then Result := 'Playing ' + AWhat
      else if Length(ARows) = 1 then Result := 'Playing 1 track'
      else Result := Format('Playing %d tracks', [Length(ARows)]);
    end
    else
    begin
      if AKind = rcLibNext then Place := Min(FRemoteDemoTrack + 1, Length(FRemoteDemoQ))
      else Place := Length(FRemoteDemoQ);
      Old := Length(FRemoteDemoQ);
      SetLength(FRemoteDemoQ, Old + Length(ARows));
      for J := Old - 1 downto Place do FRemoteDemoQ[J + Length(ARows)] := FRemoteDemoQ[J];
      for J := 0 to High(ARows) do FRemoteDemoQ[Place + J] := ARows[J];
      if Length(ARows) = 1 then Result := '1 track ' else Result := IntToStr(Length(ARows)) + ' tracks ';
      if AKind = rcLibNext then Result := Result + 'will play next' else Result := Result + 'added to the queue';
    end;
    for J := 0 to High(FRemoteDemoQ) do FRemoteDemoQ[J].Id := J + 1;
    Inc(FRemoteDemoQVer);
    if AKind = rcLibPlay then
    begin
      RemoteDemoShow(0);
      FRemoteDemoNow.Playing := True;
    end;
  end;

begin
  case ACmd.Kind of
    { rows of a made-up playlist: its albums, and what is done with a
      selection of them }
    rcListGroups:
      if (ACmd.Value <> FRemoteDemoLVer) or (ACmd.Value2 >= REMOTE_DEMO_LISTS) then
        RemoteLink.Reply(ACmd.Conn, RemoteListGoneJson(ACmd.Value2))
      else
      begin
        Rows := RemoteDemoListRows(ACmd.Value2);
        RemoteLink.Reply(ACmd.Conn, RemoteListGroupsJson(FRemoteDemoLVer, ACmd.Value2, ACmd.Value3,
          Length(Rows), RemoteMarkGroups(Rows)));
      end;
    rcListSome, rcListAll:
      begin
        case ACmd.Value3 of
          REMOTE_SELECT_PLAY: Kind := rcLibPlay;
          REMOTE_SELECT_NEXT: Kind := rcLibNext;
        else
          Kind := rcLibAdd;
        end;
        Rows := nil;
        if (ACmd.Value = FRemoteDemoLVer) and (ACmd.Value2 < REMOTE_DEMO_LISTS) then
          Rows := RemoteDemoListRows(ACmd.Value2);
        if (ACmd.Value <> FRemoteDemoLVer) or (ACmd.Value2 >= REMOTE_DEMO_LISTS) then
          Note := 'The playlist changed. Choose again.'
        else if (ACmd.Value2 = 0) and (ACmd.Value3 = REMOTE_SELECT_PLAY) then
          Note := 'Play now would replace this playlist. Play a track of it instead.'
        else if not RemotePickRows(Length(Rows), ACmd.Rows, RemoteAllBut(ACmd), Flags) then
          Note := 'Nothing to play there.'
        else
        begin
          Add := nil;
          N := 0;
          SetLength(Add, Length(Rows));
          for I := 0 to High(Rows) do
            if Flags[I] then
            begin
              Add[N] := Rows[I];
              Inc(N);
            end;
          SetLength(Add, N);
          if (Kind <> rcLibPlay) and REMOTE_DEMO_LIST_AUTO[FRemoteDemoQList] then Note := 'Not possible now.'
          else if (Kind <> rcLibPlay) and not RemoteAddAllowed(N, Length(FRemoteDemoQ)) then
            Note := Format('Too many tracks at once (%d). Add a smaller part.', [N])
          else Note := DemoPut(Kind, Add, '');
        end;
        if ACmd.Conn > 0 then RemoteLink.Reply(ACmd.Conn, RemoteNoteJson(Note));
      end;
    { the library is the real one (a scratch copy has the demo library);
      what is done with a row, or with several, changes the made-up queue }
    rcLibOpen, rcLibRows, rcLibUp, rcLibFind, rcLibGroups: RemoteLibAnswer(ACmd);
    { the made-up playing track has no file: a track of its album stands for it }
    rcLibGo:
      begin
        What := '';
        L := TTrackList.Create;
        try
          if FLibrary <> nil then FLibrary.GetAllTracks(L);
          for I := 0 to L.Count - 1 do
            if SameText(L[I]^.Album, FRemoteDemoNow.Album) then
            begin
              What := L[I]^.FilePath;
              Break;
            end;
        finally
          L.Free;
        end;
        RemoteLibGo(ACmd, What);
      end;
    { ratings and hearts are kept per row as the device names it, and lost at the end }
    rcQueueTrack, rcListTrack, rcLibTrack:
      begin
        What := RemoteTrackOf(ACmd);
        K := -1;
        for I := 0 to High(FRemoteDemoMarks) do
          if FRemoteDemoMarks[I].Key = What then K := I;
        N := ACmd.Value;
        if N >= REMOTE_TRACK_ALBUM then Dec(N, REMOTE_TRACK_ALBUM);
        if (K < 0) and (N <> REMOTE_TRACK_ASK) then
        begin
          K := Length(FRemoteDemoMarks);
          SetLength(FRemoteDemoMarks, K + 1);
          FRemoteDemoMarks[K].Key := What;
          { an album whose heart alone was turned keeps its differing ratings (-1) }
          if ACmd.Value >= REMOTE_TRACK_ALBUM then FRemoteDemoMarks[K].Rating := -1 else FRemoteDemoMarks[K].Rating := 0;
          FRemoteDemoMarks[K].Fav := False;
        end;
        if N >= REMOTE_TRACK_RATE then FRemoteDemoMarks[K].Rating := N - REMOTE_TRACK_RATE
        else if N = REMOTE_TRACK_HEART then FRemoteDemoMarks[K].Fav := not FRemoteDemoMarks[K].Fav;
        if ACmd.Conn > 0 then
        begin
          { an album of eight tracks: until its stars are set, their ratings differ }
          if ACmd.Value >= REMOTE_TRACK_ALBUM then
          begin
            if K < 0 then RemoteLink.Reply(ACmd.Conn, RemoteAlbumJson(What, 8, 0, True, False))
            else RemoteLink.Reply(ACmd.Conn, RemoteAlbumJson(What, 8, Max(0, FRemoteDemoMarks[K].Rating),
              FRemoteDemoMarks[K].Rating < 0, FRemoteDemoMarks[K].Fav));
          end
          else if K < 0 then RemoteLink.Reply(ACmd.Conn, RemoteTrackJson(What, True, 0, False))
          else RemoteLink.Reply(ACmd.Conn, RemoteTrackJson(What, True, FRemoteDemoMarks[K].Rating, FRemoteDemoMarks[K].Fav));
        end;
      end;
    { tracks for a playlist are counted and named; the made-up playlists stay as they are }
    rcLibSomeTo, rcLibAllTo, rcListSomeTo, rcListAllTo:
      begin
        Items := RemoteDemoListItems;
        N := 0;
        if ACmd.Kind in [rcListSomeTo, rcListAllTo] then
        begin
          if (ACmd.Value <> FRemoteDemoLVer) or (ACmd.Value2 >= REMOTE_DEMO_LISTS) then Note := 'The playlists changed. Choose again.'
          else if not RemoteAddTarget(Items, ACmd.Value5, ACmd.Value2) then Note := 'Nothing can be added to that playlist.'
          else if not RemotePickRows(REMOTE_DEMO_LIST_COUNTS[ACmd.Value2], ACmd.Rows, RemoteAllBut(ACmd), Flags) then
            Note := 'Nothing to add there.'
          else
          begin
            for I := 0 to High(Flags) do
              if Flags[I] then Inc(N);
            Note := '';
          end;
        end
        else
        begin
          RemoteLibCheck;
          L := TTrackList.Create;
          try
            if ACmd.Value3 <> FRemoteDemoLVer then Note := 'The playlists changed. Choose again.'
            else if not RemoteAddTarget(Items, ACmd.Value5, -1) then Note := 'Nothing can be added to that playlist.'
            else if ACmd.Value4 <> FRemoteLibVer then Note := 'The library changed. Choose again.'
            else if not RemoteLibCollect(ACmd.Value, ACmd.Value2, ACmd.Rows, RemoteAllBut(ACmd), L, What) then Note := 'Nothing to add there.'
            else
            begin
              N := L.Count;
              Note := '';
            end;
          finally
            L.Free;
          end;
        end;
        if Note = '' then
        begin
          if N = 0 then Note := 'Nothing to add there.'
          else if not RemoteAddAllowed(N, Items[ACmd.Value5].Count) then Note := Format('Too many tracks at once (%d). Add a smaller part.', [N])
          else if N = 1 then Note := '1 track added to ' + Items[ACmd.Value5].Name
          else Note := Format('%d tracks added to %s', [N, Items[ACmd.Value5].Name]);
        end;
        if ACmd.Conn > 0 then RemoteLink.Reply(ACmd.Conn, RemoteNoteJson(Note));
      end;
    rcLibPlay, rcLibNext, rcLibAdd, rcLibSome, rcLibAll:
      begin
        L := TTrackList.Create;
        try
          RemoteLibCheck;
          Kind := RemoteLibActionOf(ACmd, Picked);
          if ACmd.Value4 <> FRemoteLibVer then Note := 'The library changed. Choose again.'
          else if not RemoteLibCollect(ACmd.Value, ACmd.Value2, Picked, RemoteAllBut(ACmd), L, What) then Note := 'Nothing to play there.'
          else if (Kind <> rcLibPlay) and REMOTE_DEMO_LIST_AUTO[FRemoteDemoQList] then Note := 'Not possible now.'
          else if (Kind <> rcLibPlay) and not RemoteAddAllowed(L.Count, Length(FRemoteDemoQ)) then
            Note := Format('Too many tracks at once (%d). Add a smaller part.', [L.Count])
          else
          begin
            Add := nil;
            SetLength(Add, L.Count);
            for I := 0 to L.Count - 1 do
            begin
              Add[I] := Default(TRemoteRow);
              RemoteRowOfTrack(L[I]^, Add[I]);
              RemoteAlbumOfTrack(L[I]^, Add[I]);
              Add[I].Path := IntToStr(I mod 3);
            end;
            Note := DemoPut(Kind, Add, What);
          end;
          if ACmd.Conn > 0 then RemoteLink.Reply(ACmd.Conn, RemoteNoteJson(Note));
        finally
          L.Free;
        end;
      end;
    rcPlayPause:
      begin
        if FRemoteDemoNow.Playing then
          FRemoteDemoPos := FRemoteDemoPos + (GetTickCount64 - FRemoteDemoAt) / 1000;
        FRemoteDemoAt := GetTickCount64;
        FRemoteDemoNow.Playing := not FRemoteDemoNow.Playing;
      end;
    rcNext: RemoteDemoShow(FRemoteDemoTrack + 1);
    rcPrev: RemoteDemoShow(FRemoteDemoTrack - 1);
    rcSeek:
      begin
        FRemoteDemoPos := ACmd.Value / REMOTE_SEEK_MAX * FRemoteDemoNow.DurSec;
        FRemoteDemoAt := GetTickCount64;
      end;
    rcVolume: FRemoteDemoNow.Volume := ACmd.Value;
    rcRate: FRemoteDemoNow.Rating := ACmd.Value;
    rcHeart: FRemoteDemoNow.Favourite := not FRemoteDemoNow.Favourite;
    rcTone:
      begin
        FRemoteDemoNow.ToneOn := ACmd.Value = 1;
        FRemoteDemoNow.EqMode := SoundModeAfterTone(FRemoteDemoNow.EqMode, FRemoteDemoNow.ToneOn);
        if FRemoteDemoNow.EqMode <> SOUND_EQ then FRemoteDemoNow.EqName := '';
      end;
    rcEq:
      if (ACmd.Value = FRemoteDemoNow.EqVer) and
         (ACmd.Value2 - REMOTE_EQ_FIRST_PROFILE <= High(REMOTE_DEMO_EQS)) then
      begin
        FRemoteDemoNow.EqMode := Min(ACmd.Value2, SOUND_EQ);
        FRemoteDemoNow.ToneOn := FRemoteDemoNow.EqMode = SOUND_TONE;
        if ACmd.Value2 >= REMOTE_EQ_FIRST_PROFILE then
          FRemoteDemoNow.EqName := REMOTE_DEMO_EQS[ACmd.Value2 - REMOTE_EQ_FIRST_PROFILE]
        else
          FRemoteDemoNow.EqName := '';
      end;
    rcEqList:
      RemoteLink.Reply(ACmd.Conn, RemoteEqListJson(FRemoteDemoNow.EqVer, REMOTE_DEMO_EQS));
    rcPreset:
      if ACmd.Value = FRemoteDemoNow.PresetVer then
      begin
        if ACmd.Value2 = 0 then FRemoteDemoNow.PresetText := TONE_PRESET_FLAT
        else if ACmd.Value2 <= Length(FRemoteDemoNow.Presets) then
          FRemoteDemoNow.PresetText := FRemoteDemoNow.Presets[ACmd.Value2 - 1];
      end;
    rcReplayGain: FRemoteDemoNow.ReplayGain := ACmd.Value;
    rcShuffle: FRemoteDemoNow.Shuffle := ACmd.Value;
    rcRepeat: FRemoteDemoNow.RepeatMode := ACmd.Value;
    rcStopAfter: FRemoteDemoNow.StopAfter := ACmd.Value = 1;
    rcQueueRows:
      begin
        RemoteMarkGroups(FRemoteDemoQ);
        RemoteLink.Reply(ACmd.Conn, RemoteQueueJson(FRemoteDemoQVer, ACmd.Value, FRemoteDemoQ));
      end;
    rcQueueGroups:
      RemoteLink.Reply(ACmd.Conn, RemoteGroupsJson(FRemoteDemoQVer, ACmd.Value, Length(FRemoteDemoQ),
        RemoteMarkGroups(FRemoteDemoQ)));
    rcQueueFind:
      if ACmd.Value <> FRemoteDemoQVer then
        RemoteLink.Reply(ACmd.Conn, RemoteQueueFoundGoneJson(ACmd.Value, ACmd.Text))
      else
      begin
        Found := RemoteFindRows(FRemoteDemoQ, ACmd.Text, N);
        RemoteLink.Reply(ACmd.Conn, RemoteQueueFoundJson(FRemoteDemoQVer, ACmd.Text, N, Found));
      end;
    rcListFind:
      if (ACmd.Value <> FRemoteDemoLVer) or (ACmd.Value2 >= REMOTE_DEMO_LISTS) then
        RemoteLink.Reply(ACmd.Conn, RemoteListGoneJson(ACmd.Value2))
      else
      begin
        Rows := RemoteDemoListRows(ACmd.Value2);
        Found := RemoteFindRows(Rows, ACmd.Text, N);
        RemoteLink.Reply(ACmd.Conn, RemoteListFoundJson(FRemoteDemoLVer, ACmd.Value2, ACmd.Text, N, Found));
      end;
    rcLists:
      RemoteLink.Reply(ACmd.Conn, RemoteListsJson(FRemoteDemoLVer, RemoteDemoListItems));
    rcListRows:
      if (ACmd.Value <> FRemoteDemoLVer) or (ACmd.Value2 >= REMOTE_DEMO_LISTS) then
        RemoteLink.Reply(ACmd.Conn, RemoteListGoneJson(ACmd.Value2))
      else
      begin
        Items := RemoteDemoListItems;
        Rows := RemoteDemoListRows(ACmd.Value2);
        RemoteLink.Reply(ACmd.Conn, RemoteListJson(FRemoteDemoLVer, ACmd.Value2, ACmd.Value3,
          Items[ACmd.Value2], RemoteRowsSeconds(Rows), Rows));
      end;
    rcQueuePlay:
      for I := 0 to High(FRemoteDemoQ) do
        if FRemoteDemoQ[I].Id = ACmd.Value then
        begin
          RemoteDemoShow(I);
          FRemoteDemoNow.Playing := True;
          { the program builds its play order again: with shuffle on that is
            another order, a new version of the queue }
          if FRemoteDemoNow.Shuffle <> 0 then Inc(FRemoteDemoQVer);
          Break;
        end;
    rcQueueRemove:
      if not REMOTE_DEMO_LIST_AUTO[FRemoteDemoQList] then
        for I := 0 to High(FRemoteDemoQ) do
          if (FRemoteDemoQ[I].Id = ACmd.Value) and (I <> FRemoteDemoTrack) then
          begin
            for K := I to High(FRemoteDemoQ) - 1 do FRemoteDemoQ[K] := FRemoteDemoQ[K + 1];
            SetLength(FRemoteDemoQ, Length(FRemoteDemoQ) - 1);
            if I < FRemoteDemoTrack then Dec(FRemoteDemoTrack);
            Inc(FRemoteDemoQVer);
            Break;
          end;
    { several at once: every entry named leaves but the playing one - or,
      for all of the queue as it was seen, every entry that is not named }
    rcQueueRemoveSome, rcQueueRemoveAll:
      if not REMOTE_DEMO_LIST_AUTO[FRemoteDemoQList]
        and ((ACmd.Kind = rcQueueRemoveSome) or (ACmd.Value = FRemoteDemoQVer)) then
      begin
        Keep := nil;
        SetLength(Keep, Length(FRemoteDemoQ));
        K := 0;
        At := FRemoteDemoTrack;
        for I := 0 to High(FRemoteDemoQ) do
        begin
          Gone := False;
          if I <> FRemoteDemoTrack then
          begin
            for N := 0 to High(ACmd.Rows) do
              if ACmd.Rows[N] = FRemoteDemoQ[I].Id then
              begin
                Gone := True;
                Break;
              end;
            if ACmd.Kind = rcQueueRemoveAll then Gone := not Gone;
          end;
          if Gone then
          begin
            if I < FRemoteDemoTrack then Dec(At);
            Continue;
          end;
          Keep[K] := FRemoteDemoQ[I];
          Inc(K);
        end;
        if K < Length(FRemoteDemoQ) then
        begin
          SetLength(Keep, K);
          FRemoteDemoQ := Keep;
          FRemoteDemoTrack := At;
          Inc(FRemoteDemoQVer);
        end;
      end;
    rcListPlay:
      if (ACmd.Value = FRemoteDemoLVer) and (ACmd.Value2 < REMOTE_DEMO_LISTS) then
      begin
        Rows := RemoteDemoListRows(ACmd.Value2);
        if ACmd.Value3 > High(Rows) then Exit;
        FRemoteDemoQ := Copy(Rows);
        FRemoteDemoQList := ACmd.Value2;
        Inc(FRemoteDemoQVer);
        Inc(FRemoteDemoLVer);
        RemoteDemoShow(ACmd.Value3);
        FRemoteDemoNow.Playing := True;
      end;
  end;
end;

procedure TMainForm.RemoteDemoPush;
var
  P: Double;
begin
  P := FRemoteDemoPos;
  if FRemoteDemoNow.Playing then P := P + (GetTickCount64 - FRemoteDemoAt) / 1000;
  { the end of the track: the next one, as an album plays on }
  if P >= FRemoteDemoNow.DurSec then
  begin
    RemoteDemoShow(FRemoteDemoTrack + 1);
    P := 0;
  end;
  FRemoteDemoNow.PosSec := Trunc(P);
  FRemoteDemoNow.QueueVer := FRemoteDemoQVer;
  FRemoteDemoNow.QueueCount := Length(FRemoteDemoQ);
  FRemoteDemoNow.QueueSec := RemoteRowsSeconds(FRemoteDemoQ);
  FRemoteDemoNow.QueuePos := FRemoteDemoTrack;
  FRemoteDemoNow.QueueNext := -1;
  if Length(FRemoteDemoQ) > 1 then FRemoteDemoNow.QueueNext := (FRemoteDemoTrack + 1) mod Length(FRemoteDemoQ);
  FRemoteDemoNow.QueueName := REMOTE_DEMO_LIST_NAMES[FRemoteDemoQList];
  FRemoteDemoNow.QueueAuto := REMOTE_DEMO_LIST_AUTO[FRemoteDemoQList];
  FRemoteDemoNow.ListsVer := FRemoteDemoLVer;
  if RemoteDeviceCount > 0 then RemoteLibCheck;
  FRemoteDemoNow.LibVer := FRemoteLibVer;
  FRemoteDemoNow.CanAdd := (Length(FRemoteDemoQ) > 0) and not REMOTE_DEMO_LIST_AUTO[FRemoteDemoQList];
  FRemoteDemoNow.CanNext := FRemoteDemoNow.CanAdd;
  RemoteLink.SetState(RemoteStateJson(FRemoteDemoNow));
end;
{$ENDIF}
