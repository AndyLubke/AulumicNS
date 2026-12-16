{%MainUnit AuMainForm.pas}
{ ==============================================================================
  AulumicNS - AuMainForm_library.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  AuMainForm_library.inc - TMainForm: the library:
    InitLibrary, AskFileInUse, FreeLibrary, LibLookup, RequestLibraryScan,
    LibraryScanProgress, LibraryScanDone, StateStatus, StateClearThumbs,
    RestartWatcher, CheckWatcher, LibPlay, LibAdd, TreeActivate,
    TreeContext and its menu items, MnLibraryFolders, MnRefresh, MnRescan,
    CountPlay, CommitPlay, TrackStats, BannerHeart
  =============================================================================}

const
  { after the tag writer's batch the folder changes are its own
    writes for this long (CheckWatcher) }
  OWN_WRITES_GRACE_MS = 3000;

{ A file of the program's data is held by another program at the start. It is
  not damaged, so nothing is started on an empty copy of it: True = read it
  again; Quit ends the start (EQuitAtStart). The tool modes show no window
  and go on - a store that could not read its file writes nothing.
  The debug build's --test-in-use=quit / retry answers without the window. }
function TMainForm.AskFileInUse(const AWhat, AFile: string): Boolean;
begin
  Result := False;
  {$IFDEF DEBUG}
  if Application.HasOption('test-in-use') then
  begin
    if Application.GetOptionValue('test-in-use') = 'retry' then
    begin
      Sleep(200);
      Exit(True);
    end;
    raise EQuitAtStart.Create('');
  end;
  {$ENDIF}
  if ErrorBoxesOff then Exit;
  if ALMessageDlg(TITLE_FILE_IN_USE, SafeFormat(FMT_MSG_FILE_IN_USE, [AWhat, AFile]),
       BTN_TRY_AGAIN, BTN_QUIT, False, mbYes, mkWarning) <> mrYes then
    raise EQuitAtStart.Create('');
  Result := True;
end;

procedure TMainForm.InitLibrary;
var
  StartTick: QWord;
  Err: string;
begin
  ForceDirectories(AppLibraryDir);
  UserStatsManager := TUserStatsManager.Create(AppLibraryDir + FILE_USER_STATS);
  UserStatsManager.LoadFromFile;
  while UserStatsManager.FileInUse and AskFileInUse(FILE_IN_USE_STATS, UserStatsManager.FilePath) do
    UserStatsManager.LoadFromFile;
  { the peaks the automatic headroom has learned (a damaged
    file: they are learned again) }
  HeadroomBook := THeadroomBook.Create(AppLibraryDir + HEADROOM_FILE);
  if not HeadroomBook.Load(Err) then
    AddLog(SafeFormat(FMT_LOG_HEADROOM_LOAD_FAILED, [Err]), False, True);
  FLibrary := TLibraryManager.Create(AppLibraryDir + FILE_DB);
  StartTick := GetTickCount64;
  FLibrary.LoadDatabase;
  while FLibrary.DatabaseInUse and AskFileInUse(FILE_IN_USE_LIBRARY, FLibrary.DatabaseFile) do
  begin
    StartTick := GetTickCount64;
    FLibrary.LoadDatabase;
  end;
  AddLog(FLibrary.GetLoadSummary, StartTick);
  FLibrary.OnScanProgress := @LibraryScanProgress;
  FLibrary.OnScanDone := @LibraryScanDone;
  if AppStateManager <> nil then
  begin
    AppStateManager.OnRequestLibraryScan := @RequestLibraryScan;
    AppStateManager.OnClearThumbCache := @StateClearThumbs;
    AppStateManager.OnStatusUpdate := @StateStatus;
  end;
end;

{ at exit (FormCloseQuery): the scan stopped, the library and the stats saved }
procedure TMainForm.FreeLibrary;
begin
  StopLibraryWatcher(FWatcher);
  CommitPlay;
  if AppStateManager <> nil then
  begin
    AppStateManager.OnRequestLibraryScan := nil;
    AppStateManager.OnClearThumbCache := nil;
    AppStateManager.OnStatusUpdate := nil;
  end;
  if FLibrary <> nil then
  begin
    FLibrary.OnScanProgress := nil;
    FLibrary.OnScanDone := nil;
    FLibrary.BeginShutdown;
    FLibrary.StopScan;
    FLibrary.SaveDatabase;
  end;
  if UserStatsManager <> nil then UserStatsManager.SaveToFile;
  SaveHeadroom;
end;

{ the peaks the automatic headroom learned since the last
  save (ALHeadroom; at a track change, a stop and at exit). A few KB, and
  only when something was learned. }
procedure TMainForm.SaveHeadroom;
var
  Err: string;
begin
  if (HeadroomBook = nil) or not HeadroomBook.Dirty then Exit;
  if not HeadroomBook.Save(Err) then
    AddLog(SafeFormat(FMT_LOG_HEADROOM_SAVE_FAILED, [Err]), False, True);
end;

function TMainForm.LibLookup(const APath: string; out ATrack: TTrackInfo): Boolean;
begin
  Result := (FLibrary <> nil) and FLibrary.TryGetTrack(APath, ATrack);
end;

{ starts or queues a library scan: SilentQueue = no message when a scan is
  already running (it is queued) }
procedure TMainForm.RequestLibraryScan(FullRebuild, SilentQueue: Boolean);
begin
  if FShuttingDown or (FLibrary = nil) then Exit;
  FPl.ClearThumbCache;
  FLib.ShowScanning(True);
  FLibrary.QueueOrStartScan(FullRebuild, SilentQueue);
  if not FLibrary.IsScanning then FLib.ShowScanning(False);
end;

procedure TMainForm.LibraryScanProgress(Sender: TObject; const ScanMsg: string;
  const CurrentFolder: string; TrackCount, TotalTracks: Integer);
var
  T: string;
begin
  UseDpiOf(Self);
  if TrackCount < 0 then
  begin
    T := ScanMsg;
    FStatus.Progress := -1;
  end
  else if TrackCount = 0 then
  begin
    T := SafeFormat(FMT_STATUS_SCAN_FOUND, [ScanMsg, TotalTracks]);
    FStatus.Progress := -1;
  end
  else
  begin
    T := SafeFormat(FMT_STATUS_SCAN_TRACKS, [ScanMsg, TrackCount, TotalTracks]);
    if TotalTracks > 0 then FStatus.Progress := TrackCount / TotalTracks
    else FStatus.Progress := -1;
  end;
  FStatus.StatusText := T;
  PrefsScanStatus(T);
end;

{ the cue files that were read in another code page than this PC's, each once:
  one line per file for the log }
procedure TMainForm.LogCueCodePages;
var
  Notes: TStringList;
  I, P: Integer;
begin
  if CueNotesWaiting = 0 then Exit;
  Notes := TStringList.Create;
  try
    CueTakeCodePageNotes(Notes);
    for I := 0 to Notes.Count - 1 do
    begin
      P := Pos(#9, Notes[I]);
      if P > 0 then
        AddLogMeasure(SafeFormat(LOG_CUE_CODE_PAGE, [Copy(Notes[I], 1, P - 1),
          CodePageName(StrToIntDef(Copy(Notes[I], P + 1, MaxInt), 0))]));
    end;
  finally
    Notes.Free;
  end;
end;

procedure TMainForm.LibraryScanDone(Sender: TObject; HasChanges: Boolean);
begin
  UseDpiOf(Self);
  if FShuttingDown then Exit;
  PrefsScanStatus('');
  FLib.ShowScanning(False);
  { the scan has looked for cue sheets inside the music files it knew }
  if not CueRecheckEmbedded then AppSettings.Data.CueEmbeddedChecked := True;
  { ... and has read the cue files that are not Unicode in their code page }
  if not CueRecheckCodePages then AppSettings.Data.CueCodePagesChecked := True;
  LogCueCodePages;
  FStatus.Progress := -1;
  if FPlayback.State = psStopped then FStatus.StatusText := STATUS_IDLE
  else FStatus.StatusText := '';
  { also when folders were shown while their drive was missing }
  if HasChanges or FLib.HasOfflineFolders or FLibrary.LastScanHadUnavailableRoots or
     (FLib.Tree.RootCount = 0) then
    FLib.RefreshLibrary;
  { the scan may have made covers that were missing }
  FPl.ClearThumbCache;
  { the playlist's texts (date added, statistics) again only
    when the library changed (after every scan it would be, with a very
    large playlist, a pause of 0.1 .. 0.2 s for nothing) }
  if HasChanges then
  begin
    { an auto-playlist is what its query finds in the library: with tracks
      added, removed or changed it is built again (selection and playing
      track are kept, as after a tag edit) }
    if FPl.ReadOnly and (FShownPl <> '') then ShowPlaylist(FShownPl, True);
    FPl.RefreshRatings;
  end;
  { a new library folder may be reachable now }
  if HasChanges then RestartWatcher;
  {$IF DEFINED(DEBUG) or DEFINED(MEMTEST)}
  if FMemTest <> '' then
  begin
    Inc(FMemStep);
    MemTestNote(SafeFormat('scan %d done (changes=%d, tracks=%d)', [FMemStep, Ord(HasChanges), FLibrary.GetTrackCount]));
    Application.QueueAsyncCall(@MemTestLater, FMemStep);
  end;
  {$ENDIF}
end;

{$IF DEFINED(DEBUG) or DEFINED(MEMTEST)}
type
  TMemCounters = record
    cb, PageFaultCount: DWORD;
    PeakWorkingSetSize, WorkingSetSize, QuotaPeakPagedPoolUsage, QuotaPagedPoolUsage,
    QuotaPeakNonPagedPoolUsage, QuotaNonPagedPoolUsage, PagefileUsage, PeakPagefileUsage,
    PrivateUsage: PtrUInt;
  end;

function K32GetProcessMemoryInfo(AProcess: THandle; out ACounters: TMemCounters;
  ASize: DWORD): BOOL; stdcall; external 'kernel32.dll';

{ one line: the process as Task Manager sees it, and the Pascal heap (how much
  of what it took from Windows is in use) }
procedure TMainForm.MemTestNote(const AWhat: string);
var
  C: TMemCounters;
  H: TFPCHeapStatus;
  F: TextFile;
begin
  if FMemStart = 0 then FMemStart := GetTickCount64;
  C := Default(TMemCounters);
  C.cb := SizeOf(C);
  K32GetProcessMemoryInfo(GetCurrentProcess, C, SizeOf(C));
  H := GetFPCHeapStatus;
  AssignFile(F, FMemTest);
  if FileExists(FMemTest) then Append(F) else Rewrite(F);
  WriteLn(F, SafeFormat('%5d s  %-40s private=%4d MB peak=%4d MB workingset=%4d MB | heap size=%4d MB used=%4d MB free=%4d MB max=%4d MB',
    [Integer((GetTickCount64 - FMemStart) div 1000), AWhat, Integer(C.PrivateUsage shr 20), Integer(C.PeakPagefileUsage shr 20), Integer(C.WorkingSetSize shr 20),
     Integer(H.CurrHeapSize shr 20), Integer(H.CurrHeapUsed shr 20), Integer(H.CurrHeapFree shr 20), Integer(H.MaxHeapSize shr 20)]));
  CloseFile(F);
end;

procedure TMainForm.MemTestLater(Data: PtrInt);
var
  T: QWord;
begin
  { the save and the tree are done after a few seconds }
  T := GetTickCount64;
  while GetTickCount64 - T < 4000 do
  begin
    Application.ProcessMessages;
    Sleep(20);
  end;
  MemTestNote(SafeFormat('  4 s after scan %d', [Integer(Data)]));
  if FMemStep < StrToIntDef(Application.GetOptionValue('test-repair-count'), 2) then
    RequestLibraryScan(True, True)                      // repairs: does it grow each time?
  else Close;
end;
{$ENDIF}

procedure TMainForm.StateStatus(const AMsg: string; ProgressPct: Double);
begin
  UseDpiOf(Self);
  if FShuttingDown then Exit;
  FStatus.StatusText := AMsg;
  if ProgressPct < 0 then FStatus.Progress := -1 else FStatus.Progress := ProgressPct / 100;
end;

procedure TMainForm.StateClearThumbs;
begin
  if not FShuttingDown then
  begin
    FPl.ClearThumbCache;
    FLib.Tiles.ClearThumbCache;
  end;
end;

{ ---- watching the library folders (local folders only) ---- }

procedure TMainForm.RestartWatcher;
var
  SL: TStringList;
begin
  StopLibraryWatcher(FWatcher);
  {$IFDEF DEBUG}
  if FShotDir <> '' then Exit;
  {$ENDIF}
  if (FLibrary = nil) or (not AppSettings.Data.WatchFolders) or (not FLibrary.HasScanFolders) then Exit;
  SL := TStringList.Create;
  try
    FLibrary.GetScanFolders(SL);
    FWatcher := TLibraryWatcher.Create(SL);
  finally
    SL.Free;
  end;
end;

{ What the folder watcher has seen up to now, and sees in the next
  OWN_WRITES_GRACE_MS, is a write of the program itself, which has put the
  change into the library already: no refresh scan for it }
procedure TMainForm.MuteWatcherForOwnWrites;
begin
  FWatchMuteUntil := GetTickCount64 + OWN_WRITES_GRACE_MS;
  if FWatcher <> nil then FWatcher.Discard;
end;

procedure TMainForm.CheckWatcher;
const
  WATCH_QUIET_MS = 4000;     // the files are copied, then the refresh starts
begin
  if (FWatcher = nil) or (FLibrary = nil) or FLibrary.IsScanning then Exit;
  { the program's own tag / ReplayGain writes must not start a
    library scan after every save: while the tag writer works and for
    OWN_WRITES_GRACE_MS after its batch (BackgroundIOBatchFinished) the
    changes are forgotten; the writer updates the library records itself }
  if (FOwnWrites > 0) or ((AppStateManager <> nil) and AppStateManager.HasState(esBackgroundIOBusy)) then
    FWatchMuteUntil := GetTickCount64 + OWN_WRITES_GRACE_MS;
  if GetTickCount64 < FWatchMuteUntil then
  begin
    FWatcher.Discard;
    Exit;
  end;
  if FWatcher.TakeChange(WATCH_QUIET_MS) then
  begin
    AddLog('[Library] Changes in the library folders: refreshing the library.');
    RequestLibraryScan(False, True);
  end;
end;

{ ---- tree actions (Play, Add to / Replace current playlist) ---- }

{ the tracks of the nodes replace the play list and play from the first }
procedure TMainForm.LibPlay(const ANodes: TAuTreeNodeArray);
var
  L: TTrackList;
begin
  L := TTrackList.Create;
  BeginBusy;
  try
    FLib.CollectTracks(ANodes, L);
    LibPlayTracks(L);
  finally
    EndBusy;
    L.Free;
  end;
end;

{ these tracks replace the Default playlist and play from the first }
procedure TMainForm.LibPlayTracks(AList: TTrackList);
begin
  if AList.Count = 0 then Exit;
  if FPlayback <> nil then FPlayback.Stop;
  { played from the library at once: in the Default playlist }
  ShowPlaylist(LBL_DEFAULT_PLAYLIST);
  FPl.Clear;
  FPl.AddTracks(AList);
  PlayEntry(0);
  FPl.List.EnsureVisible(0);
end;

{ Add (AReplace = False) or Send (AReplace = True) to the current playlist }
procedure TMainForm.LibAdd(const ANodes: TAuTreeNodeArray; AReplace: Boolean);
var
  L: TTrackList;
  First: Integer;
begin
  if FPl.ReadOnly then Exit;       // an auto-playlist on screen
  L := TTrackList.Create;
  BeginBusy;
  try
    FLib.CollectTracks(ANodes, L);
    if L.Count = 0 then Exit;
    if AReplace then FPl.Clear;
    First := FPl.EntryCount;
    FPl.AddTracks(L);             // OnChange: stored, the queue follows
    if FPl.LastAddedIndex >= 0 then First := FPl.LastAddedIndex;
    FToast.ShowToast(SafeFormat('%d tracks added', [L.Count]), FPl.BtnPlaylist.Caption, icPlaylist, 1800);
    if First < FPl.EntryCount then FPl.List.EnsureVisible(FPl.RowOfEntry(First));
  finally
    EndBusy;
    L.Free;
  end;
end;

procedure TMainForm.TreeActivate(Sender: TObject; Node: TAuTreeNode; var Handled: Boolean);
var
  A: TAuTreeNodeArray;
begin
  { double click / Enter: "Play Immediately" or "Expand / Collapse" (Preferences) }
  if (AppSettings.Data.DoubleClickAction <> 0) or (FLib.NodeType(Node) = lntCategory) then Exit;
  Handled := True;
  SetLength(A, 1);
  A[0] := Node;
  LibPlay(A);
end;

function TMainForm.CtxNode: TAuTreeNode;
begin
  if FCtxPath = '' then Exit(nil);
  { the node that was clicked while no node left the tree since (two entries
    of one name under one parent are told apart only this way); after a
    rebuild the node of its path }
  if (FCtxNode <> nil) and (FLib.Tree.Removals = FCtxRemovals) then Exit(FCtxNode);
  FCtxNode := nil;
  Result := FLib.Tree.NodeAtPath(FCtxPath, True);
end;

procedure TMainForm.TreeContext(Sender: TObject; Node: TAuTreeNode; ScreenPt: TPoint);
var
  It: TAuMenuItem;
  Sub: TAuMenu;
  IsRoot, IsTrack, OneNode: Boolean;
begin
  { the right-clicked node becomes the selection (unless it is in it) }
  if (Node <> nil) and not Node.Selected then FLib.Tree.SelectNode(Node);
  if Node <> nil then FCtxPath := FLib.Tree.NodePath(Node) else FCtxPath := '';
  FCtxNode := Node;
  FCtxRemovals := FLib.Tree.Removals;
  IsRoot := (Node <> nil) and (Node.Level = 0);
  IsTrack := (Node <> nil) and (FLib.NodeType(Node) = lntTrack);
  OneNode := FLib.Tree.SelCount <= 1;
  { the menu runs its item after the popup is gone: kept in FCtxMenu }
  FCtxMenu.Free;
  FCtxMenu := TAuMenu.Create;
  { the groups in the order of the tiles' and the playlist's menus: play,
    the files, what changes something, the view, Properties last }
  It := FCtxMenu.Add('Play', @MnLibPlay, icPlay, 'Enter');
  It.Enabled := (Node <> nil) and not IsRoot;
  It := FCtxMenu.Add('Add to current playlist', @MnLibAdd, icPlus);
  It.Enabled := (Node <> nil) and not IsRoot and not FPl.ReadOnly;
  It := FCtxMenu.Add('Replace current playlist', @MnLibSend, icPlaylist);
  It.Enabled := (Node <> nil) and not IsRoot and not FPl.ReadOnly;
  if (Node <> nil) and not IsRoot and (FPlaylists <> nil) then
    AddToPlaylistMenu(FCtxMenu.AddSub('Add to playlist', icPlaylist), @MnLibAddTo);
  FCtxMenu.AddSeparator;
  { no disk access here: only whether the drive / share is there }
  It := FCtxMenu.Add('Open folder...', @MnLibOpenFolder, icFolder);
  It.Enabled := (Node <> nil) and OneNode and (Node.Path <> '') and
    FLibrary.IsRootAvailable(Node.Path);
  { what works on the selection as a whole }
  Sub := FCtxMenu.AddSub('Tools', icSliders);
  It := Sub.Add('Calculate ReplayGain...', @MnLibReplayGain, icWave);
  It.Enabled := (Node <> nil) and not IsRoot;
  It := Sub.Add('Check tag consistency...', @MnCheckTags, icDocument);
  It.Enabled := Node <> nil;
  if ConverterAvailable then
  begin
    It := Sub.Add('Convert to another format...', @MnLibConvert, icExport);
    It.Enabled := (Node <> nil) and not IsRoot;
  end;
  FCtxMenu.AddSeparator;
  if (Node <> nil) and FLib.IsVirtualLink(Node) then
  begin
    It := FCtxMenu.Add('Edit Virtual Folder...', @MnVirtualFolder, icLink);
    It.Enabled := OneNode;
    It := FCtxMenu.Add('Remove Virtual Folder...', @MnRemoveVirtualFolder, icTrash);
    It.Enabled := OneNode;
  end
  else
  begin
    It := FCtxMenu.Add('Create Virtual Folder...', @MnVirtualFolder, icLink);
    It.Enabled := (Node <> nil) and OneNode and (FLib.NodeType(Node) = lntFolder) and
      (not IsRoot) and not FLib.IsInsideVirtualLink(Node);
  end;
  FCtxMenu.AddSeparator;
  if (Node <> nil) and Node.Expanded then
    It := FCtxMenu.Add(LBL_COLLAPSE_NODE, @MnLibToggle, icTriDown)
  else
    It := FCtxMenu.Add(LBL_EXPAND_NODE, @MnLibToggle, icTriRight);
  It.Enabled := (Node <> nil) and not IsTrack;
  It := FCtxMenu.Add('Expand all', @MnLibExpandAll, icTriDown);
  It.Enabled := (Node <> nil) and not IsTrack;
  It := FCtxMenu.Add('Collapse all', @MnLibCollapseAll, icTriRight);
  It.Enabled := FLib.Tree.RootCount > 0;
  { the setting of Preferences > Appearance > Main window, at hand }
  It := FCtxMenu.Add('Auto-collapse other nodes', @MnLibAccordion);
  It.Checked := AppSettings.Data.AccordionEnabled;
  { the groups of the tree, as the four switches of the same card }
  Sub := FCtxMenu.AddSub('Show', icEye);
  Sub.Add(NODE_ARTISTS, @MnLibShowGroup, icArtist, '', 0).Checked := AppSettings.Data.ShowLibArtist;
  Sub.Add(NODE_COMPOSERS, @MnLibShowGroup, icComposer, '', 1).Checked := AppSettings.Data.ShowLibComposer;
  Sub.Add(NODE_ALBUMS, @MnLibShowGroup, icAlbum, '', 2).Checked := AppSettings.Data.ShowLibAlbum;
  Sub.Add(NODE_GENRES, @MnLibShowGroup, icGenre, '', 3).Checked := AppSettings.Data.ShowLibGenre;
  AddSizeLine(FCtxMenu, False);
  FCtxMenu.Add('Refresh', @MnRefresh, icRefresh, 'F5');
  FCtxMenu.AddSeparator;
  It := FCtxMenu.Add('Properties...', @MnLibProperties, icTag, 'Alt+Enter');
  It.Enabled := Node <> nil;
  FCtxMenu.Popup(ScreenPt.X, ScreenPt.Y);
end;

{ ---- the tiles of the library pane ---- }

{ double click / Enter on a tile: "Play Immediately", or the album in the
  tree (what "Expand / Collapse" is for a tile) }
procedure TMainForm.TilesActivate(Sender: TObject; Index: Integer);
begin
  if AppSettings.Data.DoubleClickAction = 0 then LibPlay(FLib.ActionNodes)
  else FLib.ShowTileInTree(Index);
end;

{ the play button of a tile: plays, whatever a double click is set to do }
procedure TMainForm.TilesPlay(Sender: TObject; Index: Integer);
begin
  LibPlay(FLib.ActionNodes);
end;

procedure TMainForm.TilesContext(Sender: TObject; Index: Integer; ScreenPt: TPoint);
var
  It: TAuMenuItem;
  Sub: TAuMenu;
  OneTile: Boolean;
begin
  FCtxTile := Index;
  OneTile := FLib.Tiles.Grid.SelCount <= 1;
  { the menu runs its item after the popup is gone: kept in FCtxMenu }
  FCtxMenu.Free;
  FCtxMenu := TAuMenu.Create;
  FCtxMenu.Add('Play', @MnLibPlay, icPlay, 'Enter');
  It := FCtxMenu.Add('Add to current playlist', @MnLibAdd, icPlus);
  It.Enabled := not FPl.ReadOnly;
  It := FCtxMenu.Add('Replace current playlist', @MnLibSend, icPlaylist);
  It.Enabled := not FPl.ReadOnly;
  if FPlaylists <> nil then
    AddToPlaylistMenu(FCtxMenu.AddSub('Add to playlist', icPlaylist), @MnLibAddTo);
  FCtxMenu.AddSeparator;
  { no disk access here: only whether the drive / share is there }
  It := FCtxMenu.Add('Open folder...', @MnTileOpenFolder, icFolder);
  It.Enabled := OneTile and (FLibrary <> nil) and FLibrary.IsRootAvailable(FLib.TileFolder(Index));
  It := FCtxMenu.Add('Show in tree', @MnTileShowInTree, icList);
  It.Enabled := OneTile;
  Sub := FCtxMenu.AddSub('Tools', icSliders);
  Sub.Add('Calculate ReplayGain...', @MnLibReplayGain, icWave);
  Sub.Add('Check tag consistency...', @MnCheckTags, icDocument);
  if ConverterAvailable then Sub.Add('Convert to another format...', @MnLibConvert, icExport);
  FCtxMenu.AddSeparator;
  AddSizeLine(FCtxMenu, False);
  FCtxMenu.AddSeparator;
  FCtxMenu.Add('Properties...', @MnLibProperties, icTag, 'Alt+Enter');
  FCtxMenu.Popup(ScreenPt.X, ScreenPt.Y);
end;

procedure TMainForm.MnTileShowInTree(Sender: TObject);
begin
  FLib.ShowTileInTree(FCtxTile);
end;

procedure TMainForm.MnTileOpenFolder(Sender: TObject);
var
  Dir: string;
begin
  Dir := FLib.TileFolder(FCtxTile);
  if Dir <> '' then RevealPath(IncludeTrailingPathDelimiter(Dir));
end;

procedure TMainForm.MnLibPlay(Sender: TObject);
begin
  LibPlay(FLib.ActionNodes);
end;

procedure TMainForm.MnLibAdd(Sender: TObject);
begin
  LibAdd(FLib.ActionNodes, False);
end;

procedure TMainForm.MnLibSend(Sender: TObject);
begin
  LibAdd(FLib.ActionNodes, True);
end;

procedure TMainForm.MnLibToggle(Sender: TObject);
var
  N: TAuTreeNode;
begin
  N := CtxNode;
  if N <> nil then FLib.Tree.Toggle(N);
end;

procedure TMainForm.MnLibAccordion(Sender: TObject);
begin
  AppSettings.Data.AccordionEnabled := not AppSettings.Data.AccordionEnabled;
  FLib.Tree.Accordion := AppSettings.Data.AccordionEnabled;
end;

{ Show > Artists / Composers / Albums / Genres: the group comes or goes at
  once (the tree is built again, so the menu's node is not used after it) }
procedure TMainForm.MnLibShowGroup(Sender: TObject);
begin
  if not (Sender is TAuMenuItem) then Exit;
  case TAuMenuItem(Sender).Tag of
    0: AppSettings.Data.ShowLibArtist := not AppSettings.Data.ShowLibArtist;
    1: AppSettings.Data.ShowLibComposer := not AppSettings.Data.ShowLibComposer;
    2: AppSettings.Data.ShowLibAlbum := not AppSettings.Data.ShowLibAlbum;
    3: AppSettings.Data.ShowLibGenre := not AppSettings.Data.ShowLibGenre;
  end;
  FCtxPath := '';
  FLib.RefreshLibrary;
end;

procedure TMainForm.MnLibExpandAll(Sender: TObject);
var
  N: TAuTreeNode;
begin
  N := CtxNode;
  if N = nil then Exit;
  { a whole branch of a large library: every node asks the library for its
    children, which takes a while. Busy meanwhile (the hourglass; what is
    clicked in that time is dropped), and the window stays alive
    (TLibraryPane.ExpandAll calls KeepWindowAlive). }
  BeginBusy;
  try
    FLib.Tree.BeginUpdate;
    { (with "Auto-collapse other nodes" every node opened would close the
      one before it) }
    FLib.Tree.Accordion := False;
    try
      FLib.ExpandAll(N);
    finally
      FLib.Tree.Accordion := AppSettings.Data.AccordionEnabled;
      FLib.Tree.EndUpdate;
    end;
  finally
    EndBusy;
  end;
end;

procedure TMainForm.MnLibCollapseAll(Sender: TObject);
begin
  FLib.Tree.CollapseAll;
end;

procedure TMainForm.MnLibOpenFolder(Sender: TObject);
var
  N: TAuTreeNode;
begin
  N := CtxNode;
  if N = nil then Exit;
  if FLib.NodeType(N) = lntTrack then RevealPath(N.Path)
  else RevealPath(IncludeTrailingPathDelimiter(N.Path));
end;

{ Create / Edit Virtual Folder: a
  .aullink file in the folder (create) or the link itself (edit) }
procedure TMainForm.MnVirtualFolder(Sender: TObject);
var
  Node: TAuTreeNode;
  BaseDir, LinkName, LinkPath, OldLink, Replaces, Err: string;
  IsEdit: Boolean;
  Saved: TFileSaveResult;
  SL: TStringList;
begin
  Node := CtxNode;
  if (Node = nil) or (FLibrary = nil) or (FLib.NodeType(Node) <> lntFolder) then Exit;
  SL := TStringList.Create;
  try
    OldLink := '';
    IsEdit := FLib.IsVirtualLink(Node);
    if IsEdit then
    begin
      BaseDir := ExtractFilePath(Node.Path);
      LinkName := ChangeFileExt(ExtractFileName(Node.Path), '');
      OldLink := Node.Path;
      { the link file is read here: its drive is woken first. A link that is
        there but cannot be read is not edited: OK would save an empty list
        over it }
      if not DriveAwakeFor(OldLink) then Exit;
      if AuFileExists(OldLink) and not ReadAulLinkLines(OldLink, SL) then
      begin
        AuMessage(SafeFormat(FMT_ERR_LINK_UNREADABLE, [OldLink]), amError, abOK, TITLE_ERROR);
        Exit;
      end;
    end
    else
    begin
      BaseDir := Node.Path;
      LinkName := '';
    end;
    if not EditVirtualFolder(Self, BaseDir, LinkName, SL, IsEdit, FLibrary) then Exit;
    if Trim(LinkName) = '' then Exit;
    LinkPath := IncludeTrailingPathDelimiter(BaseDir) + Trim(LinkName) + EXT_AULLINK;
    Replaces := '';
    if IsEdit and (OldLink <> '') and not SameText(OldLink, LinkPath) then Replaces := OldLink;
    { the tree may have been built again during the dialog: the node is
      looked up again, and not used after the wait below }
    Node := CtxNode;
    if (Node <> nil) and (not IsEdit) and not Node.Expanded then Node.Expanded := True;
    { written on a worker thread: a disk that has to spin up holds the write
      for many seconds }
    Inc(FOwnWrites);        // (the watcher is checked while the write waits for the disk)
    try
      Saved := SaveTextFileWithWindow(Self, LinkPath, Replaces, SL.Text, APP_TITLE, Err);
    finally
      Dec(FOwnWrites);
    end;
    case Saved of
      fsrStopped:
        begin
          AddLog(SafeFormat('[Library] Saving the virtual folder "%s" was stopped.', [LinkPath]));
          FToast.ShowToast('Saving was stopped', 'The virtual folder may not have been written.', icInfo, 4000);
          Exit;
        end;
      fsrFailed:
        begin
          AuMessage(SafeFormat(FMT_ERR_SHORTCUT_FILESAVE, [Err]), amError, abOK, TITLE_ERROR);
          Exit;
        end;
    end;
    if FShuttingDown then Exit;
    MuteWatcherForOwnWrites;
    try
      if Replaces <> '' then FLibrary.RefreshVirtualLink(Replaces);
      FLibrary.RefreshVirtualLink(LinkPath);
      AddLog(SafeFormat('[Library] Virtual folder saved: "%s" (%d folders).', [LinkPath, SL.Count]));
      FLib.RefreshLibrary;
    except
      on E: Exception do
        AuMessage(SafeFormat(FMT_ERR_SHORTCUT_FILESAVE, [E.Message]), amError, abOK, TITLE_ERROR);
    end;
  finally
    SL.Free;
  end;
end;

{ Remove Virtual Folder: the .aullink file goes (the folders
  it shows are not touched) }
procedure TMainForm.MnRemoveVirtualFolder(Sender: TObject);
var
  Node: TAuTreeNode;
  Link: string;
  Gone: TFileSaveResult;
begin
  Node := CtxNode;
  if (Node = nil) or (FLibrary = nil) or not FLib.IsVirtualLink(Node) then Exit;
  Link := Node.Path;
  if ALMessageDlg(TITLE_CONFIRM_DELETE, SafeFormat(FMT_CONFIRM_DELETE_VIRTUAL_FOLDER,
    [ChangeFileExt(ExtractFileName(Link), '')]), [mbYes, mbNo], mbNo, mkWarning) <> mrYes then Exit;
  { the tree may have been built again during the question: the node is
    looked up again, and not used after the wait below }
  Node := CtxNode;
  if (Node <> nil) and (Node.Parent <> nil) and (Node.Parent.Level > 0) then FLib.Tree.SelectNode(Node.Parent);
  FCtxPath := '';
  { deleted on a worker thread, as the link is saved }
  Inc(FOwnWrites);
  try
    Gone := DeleteFileWithWindow(Self, Link, APP_TITLE);
  finally
    Dec(FOwnWrites);
  end;
  case Gone of
    fsrStopped:
      begin
        AddLog(SafeFormat('[Library] Removing the virtual folder "%s" was stopped.', [Link]));
        Exit;
      end;
    fsrFailed:
      begin
        ALMessageDlg(TITLE_ERROR, ERR_SHORTCUT_DELETE, mkError);
        Exit;
      end;
  end;
  if FShuttingDown then Exit;
  MuteWatcherForOwnWrites;
  FLibrary.RefreshVirtualLink(Link);
  AddLog(SafeFormat('[Library] Virtual folder removed: "%s".', [Link]));
  FLib.RefreshLibrary;
end;

{ ---- the library menu ---- }

{ the library folders are a page of Preferences (Preferences > Library) }
procedure TMainForm.MnLibraryFolders(Sender: TObject);
begin
  ShowPrefsPage(PREFS_LIBRARY);
end;

{ the library folders of Preferences (OK, Scan, Repair); True when they
  changed (the tree and the watcher follow; the caller starts the scan) }
function TMainForm.ApplyLibraryFolders(AFolders: TStrings): Boolean;
var
  Old: TStringList;
begin
  Result := False;
  if FLibrary = nil then Exit;
  Old := TStringList.Create;
  try
    FLibrary.GetScanFolders(Old);
    Result := Old.Text <> AFolders.Text;
    if not Result then Exit;
    FLibrary.SetScanFolders(AFolders);
    FLibrary.IsDirty := True;
    FLibrary.SaveDatabase;          // the folders survive a crash before the scan ends
    LogLibraryFolderChanges(Old, AFolders);
    RestartWatcher;
    FLib.RefreshLibrary;
  finally
    Old.Free;
  end;
end;

{ Scan / Repair in Preferences: the folder list at once, then the scan }
procedure TMainForm.PrefsScan(AFolders: TStrings; FullRebuild: Boolean);
begin
  ApplyLibraryFolders(AFolders);
  RequestLibraryScan(FullRebuild, False);
end;

{ F5: the focused folder again from the library, and the playlist
  synced with the library }
procedure TMainForm.MnRefresh(Sender: TObject);
begin
  if FShuttingDown then Exit;
  BeginBusy;
  try
    FLib.RefreshCurrentFolder;
    { the playlist takes the tags from the library; an
      auto-playlist runs its query again }
    if FPl.ReadOnly then ShowPlaylist(FShownPl, True)
    else FPl.SyncWithLibrary;
    FPl.RefreshRatings;
  finally
    EndBusy;
  end;
end;

{ Ctrl+F5 and the button: look for new, changed and removed files }
{ The library was written by a version without the Work field: its tracks
  have no work until every file is read again. Asked at each start until a
  rebuild has done that (TLibraryManager.NeedsRebuildForWorks). }
procedure TMainForm.AskLibraryRebuild(Data: PtrInt);
begin
  if FShuttingDown or (FLibrary = nil) or FLibrary.IsScanning or not FLibrary.NeedsRebuildForWorks then Exit;
  AddLog('[Library] The library is in the format of an earlier version (no works): a rebuild is offered.');
  if ALMessageDlg(TITLE_LIBRARY_OLD_FORMAT, MSG_LIBRARY_OLD_FORMAT, [mbYes, mbNo], mbYes, mkQuestion) <> mrYes then
  begin
    AddLog('[Library] The rebuild was put off; the question comes again at the next start.');
    Exit;
  end;
  if FShuttingDown then Exit;
  RequestLibraryScan(True, False);
end;

{ the version the check at start compares with (see VersionForUpdateCheck) }
function TMainForm.UpdateOwnVersion: string;
begin
  Result := VersionForUpdateCheck;
end;

{ The check for a newer version that began at start: its answer, looked at
  from the UI timer. An answer that comes later than UPDATE_START_WAIT_MS is
  not used, so the box never comes up in the middle of something. }
procedure TMainForm.CheckUpdateAtStart;
const
  UPDATE_START_WAIT_MS = 10000;
var
  Late: Boolean;
  State: TUpdateState;
  Latest: string;
begin
  Late := GetTickCount64 - FUpdateCheckTick > UPDATE_START_WAIT_MS;
  if not (FUpdateCheck.Finished or Late) then Exit;
  State := usFailed;
  Latest := '';
  if FUpdateCheck.Finished then
  begin
    State := FUpdateCheck.State;
    Latest := FUpdateCheck.Latest;
  end;
  ReleaseUpdateCheck(FUpdateCheck);
  if Late then
  begin
    AddLog('[Update] The check at start got no answer in time.');
    Exit;
  end;
  case State of
    usFailed: AddLog('[Update] The check at start got no answer.');
    usUpToDate: AddLog('[Update] Checked at start: up to date.');
    usNewer:
      if UpdateWanted(Latest, UpdateOwnVersion, AppSettings.Data.SkippedVersion) then
      begin
        AddLog('[Update] Checked at start: version ' + Latest + ' is available.');
        FUpdateFound := Latest;
        Application.QueueAsyncCall(@ShowUpdateAtStart, 0);
      end
      else
        AddLog('[Update] Checked at start: version ' + Latest + ' is available (skipped).');
  end;
end;

procedure TMainForm.ShowUpdateAtStart(Data: PtrInt);
begin
  if FShuttingDown or (FUpdateFound = '') then Exit;
  { not on top of another window that is open; the next start asks again }
  if Application.ModalLevel > 0 then Exit;
  PromptNewVersion(Self, FUpdateFound);
end;

procedure TMainForm.MnRescan(Sender: TObject);
begin
  RequestLibraryScan(False, False);
end;

{ ---- play counts (after 30 s or half the track) ---- }

procedure TMainForm.CountPlay(DeltaSec: Double);
var
  Dur: Double;
begin
  if (FPlayback = nil) or (FPlayback.State <> psPlaying) or (FPlayingPath = '') then Exit;
  if (DeltaSec < 0) or (DeltaSec > 2.5) then DeltaSec := 1.0;
  FActivePlaySeconds := FActivePlaySeconds + DeltaSec;
  if not FIsScrobbled then
  begin
    Dur := FPlayback.GetDuration;
    if (FActivePlaySeconds >= 30.0) or ((Dur > 0) and (FActivePlaySeconds >= Dur * 0.5)) then
      FIsScrobbled := True;
  end;
end;

{ the track that played counts once (journaled at once, uUserStatsManager) }
procedure TMainForm.CommitPlay;
var
  Primary, Fallback: string;
begin
  if FIsScrobbled and (FScrobblePath <> '') and (UserStatsManager <> nil) then
  begin
    { the library's keys of the track, else the key of the file's tags }
    if (FLibrary <> nil) and FLibrary.TrackStatsKeys(FScrobblePath, Primary, Fallback) then
      UserStatsManager.LogPlayOf(Primary, Fallback)
    else
      UserStatsManager.LogPlay(UserStatsManager.GenerateFingerprint(FScrobbleMeta.AlbumArtist,
        FScrobbleMeta.Album, FScrobbleMeta.Title));
  end;
  FIsScrobbled := False;
  FActivePlaySeconds := 0;
  FScrobblePath := '';
  FScrobbleMeta := Default(TAudioMetadata);
  { a track is over: what the automatic headroom learned }
  SaveHeadroom;
end;

{ a track's statistics: primary, fallback, then the tag values }
function TMainForm.TrackStats(const APath: string; const AMeta: TAudioMetadata): PUserTrackStats;
var
  T: TTrackInfo;
begin
  Result := nil;
  if UserStatsManager = nil then Exit;
  if LibLookup(APath, T) then
  begin
    if T.PrimaryFingerprint <> '' then Result := UserStatsManager.PeekStats(T.PrimaryFingerprint);
    if (Result = nil) and (T.FallbackFingerprint <> '') then
      Result := UserStatsManager.PeekStats(T.FallbackFingerprint);
  end;
  if Result = nil then
    Result := UserStatsManager.PeekStats(
      UserStatsManager.GenerateFingerprint(AMeta.AlbumArtist, AMeta.Album, AMeta.Title));
end;

{ the heart: the playing album as a favourite (5 stars for the playing track
  and for its tracks without a rating) }
procedure TMainForm.BannerHeart(Sender: TObject);
begin
  if (FPlayingPath = '') or (FLibrary = nil) then Exit;
  FBanner.Favorite := FLibrary.ToggleAlbumFavorite(FCurrentMeta.AlbumArtist, FCurrentMeta.Album,
    FCurrentMeta.Title);
  FBanner.Changed;
  FPl.RefreshRatings;
end;
