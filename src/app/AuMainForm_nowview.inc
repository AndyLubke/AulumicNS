{%MainUnit AuMainForm.pas}
{ ==============================================================================
  AulumicNS - AuMainForm_nowview.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  AuMainForm_nowview.inc - TMainForm: the full screen view and the mini
  player (AuNowView). The main window makes them, fills them and frees them:
    NowInfo, UpdateNowViews, PushNowPosition, EnterFullScreen,
    LeaveFullScreen, EnterMini, LeaveMini, SetupNowView, NowViewAction,
    NowViewSeek, NowViewKey, NowViewAsync, MnFullScreen, MnMiniPlayer
  A view asks from inside one of its own clicks or keys, so what makes or
  frees a view runs afterwards (NowViewAsync).
  =============================================================================}

{ what the views show: the track as the banner has it, and the track that
  follows }
function TMainForm.NowInfo: TNowInfo;
var
  Nx: Integer;
  Q: PQueueItem;
begin
  Result := Default(TNowInfo);
  if (FPlayingPath = '') or (FPlayback = nil) or (FPlayback.State = psStopped) then Exit;
  Result.HasTrack := True;
  Result.Title := FCurrentMeta.Title;
  Result.Artist := FCurrentMeta.Artist;
  Result.Album := FCurrentMeta.Album;
  Result.Source := FBanner.Codec;
  if FBanner.Resolution <> '' then
  begin
    if Result.Source <> '' then Result.Source := Result.Source + '  •  ';
    Result.Source := Result.Source + FBanner.Resolution;
  end;
  if FCurrentMeta.HasCover and (Length(FCurrentMeta.CoverData) > 0) then Result.Cover := FCurrentMeta.CoverData
  else if FCurrentMeta.FolderInfoValid then Result.Cover := FCurrentMeta.FolderCoverData;
  Nx := FPlayback.NextIndex;
  Q := FPlayback.QueueItemAt(Nx);
  if Q <> nil then Result.NextText := QueueTrackText(Q^.FilePath, @LibLookup);
end;

procedure TMainForm.UpdateNowViews;
var
  Info: TNowInfo;
  Playing: Boolean;
begin
  if (FFull = nil) and (FMini = nil) then Exit;
  if FShuttingDown or (FPlayback = nil) then Exit;
  Info := NowInfo;
  Playing := FPlayback.State = psPlaying;
  if FFull <> nil then
  begin
    FFull.SetInfo(Info);
    FFull.SetPlaying(Playing);
  end;
  if FMini <> nil then
  begin
    FMini.SetInfo(Info);
    FMini.SetPlaying(Playing);
  end;
end;

procedure TMainForm.PushNowPosition;
var
  Prog, Dur: Double;
  PosText, TotalText: string;
  CanSeek: Boolean;
begin
  if (FFull = nil) and (FMini = nil) then Exit;
  Prog := 0;
  PosText := ZERO_TIME;
  TotalText := ZERO_TIME;
  CanSeek := False;
  if (FPlayback <> nil) and (FPlayback.State in [psPlaying, psPaused]) then
  begin
    Prog := FPlayback.GetProgress;
    Dur := FPlayback.GetDuration;
    CanSeek := Dur > 0;
    if CanSeek then
    begin
      PosText := FormatDuration(Trunc(Prog * Dur));
      TotalText := TotalTimeText(Prog, Dur);
    end;
  end;
  if FFull <> nil then FFull.SetPosition(Prog, PosText, TotalText, CanSeek);
  if FMini <> nil then FMini.SetPosition(Prog, PosText, TotalText, CanSeek);
end;

procedure TMainForm.SetupNowView(AView: TNowForm);
begin
  AView.OnAction := @NowViewAction;
  AView.OnSeek := @NowViewSeek;
  AView.OnKey := @NowViewKey;
  AView.Seek.OnContextPopup := @SeekContextPopup;
end;

{ over the whole monitor the main window is on; the main window is hidden
  until the view is left, as with the mini player }
procedure TMainForm.EnterFullScreen;
var
  R: TRect;
  I: Integer;
begin
  if FFull <> nil then Exit;
  if FMini <> nil then LeaveMini;
  FFull := TFullScreenForm.CreateView(Self);
  SetupNowView(FFull);
  FFull.ShowMeter := AppSettings.Data.ShowPeakmeter;
  FFull.ShowSpectrum := AppSettings.Data.MeterSpectrum;
  FFull.CoverBackdrop := AppSettings.Data.FullScreenCoverColours;
  { one right-click menu anywhere on the view: its surface and every control
    on it (seek bar, meter, spectrum, buttons) }
  FFull.Face.OnContextPopup := @FullContextPopup;
  for I := 0 to FFull.Face.ControlCount - 1 do
    if FFull.Face.Controls[I] is TAuControl then
      TAuControl(FFull.Face.Controls[I]).OnContextPopup := @FullContextPopup;
  R := Monitor.BoundsRect;
  FFull.SetBounds(R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top);
  UpdateNowViews;
  PushNowPosition;
  FFull.Show;
  Hide;
  AppSettings.Data.FullScreenView := True;
end;

procedure TMainForm.LeaveFullScreen;
begin
  if FFull = nil then Exit;
  AppSettings.Data.FullScreenView := False;
  if not FShuttingDown then
  begin
    Show;
    if WindowState = wsMinimized then WindowState := wsNormal;
  end;
  FreeAndNil(FFull);
  if (not FShuttingDown) and Visible then BringToFront;
end;

{ the mini player takes the place of the main window, which is hidden until
  the mini player is left }
procedure TMainForm.EnterMini;
var
  L, T, W, H: Integer;
  WA: TRect;
begin
  if FMini <> nil then Exit;
  if FFull <> nil then LeaveFullScreen;
  FMini := TMiniPlayerForm.CreateView(Self);
  SetupNowView(FMini);
  W := FMini.Width;
  H := FMini.Height;
  L := AppSettings.Data.MiniLeft;
  T := AppSettings.Data.MiniTop;
  if (L = VAL_UNINITIALIZED_POS) or (T = VAL_UNINITIALIZED_POS) then
  begin
    { the first time: the lower right corner of the main window's monitor }
    WA := Monitor.WorkareaRect;
    L := WA.Right - W - S(24);
    T := WA.Bottom - H - S(24);
  end
  else
    FitWindowToWorkAreas(MonitorWorkAreas, L, T, W, H);
  FMini.SetBounds(L, T, FMini.Width, FMini.Height);
  UpdateNowViews;
  PushNowPosition;
  UpdateVolumeUI;
  FMini.Show;
  Hide;
end;

procedure TMainForm.LeaveMini;
begin
  if FMini = nil then Exit;
  AppSettings.Data.MiniLeft := PlaceToStore(FMini.Left);
  AppSettings.Data.MiniTop := PlaceToStore(FMini.Top);
  { the volume popup hangs on the mini player's button }
  if FVolPopup <> nil then FVolPopup.CloseTree;
  if not FShuttingDown then
  begin
    Show;
    if WindowState = wsMinimized then WindowState := wsNormal;
  end;
  FreeAndNil(FMini);
  if (not FShuttingDown) and Visible then BringToFront;
end;

procedure TMainForm.NowViewAction(Sender: TObject; AAction: TNowAction);
begin
  case AAction of
    naPlayPause: PlayPause;
    naPrev: PrevTrack;
    naNext: NextTrack;
    naVolume: VolumeClick(Sender);
    naLeave:
      if Sender = FFull then Application.QueueAsyncCall(@NowViewAsync, NOW_LEAVE_FULL)
      else Application.QueueAsyncCall(@NowViewAsync, NOW_LEAVE_MINI);
    naQuit: Application.QueueAsyncCall(@NowViewAsync, NOW_QUIT);
  end;
end;

procedure TMainForm.NowViewSeek(Sender: TObject; APos: Double; AFinal: Boolean);
begin
  if (not AFinal) or (FPlayback = nil) or not (FPlayback.State in [psPlaying, psPaused]) then Exit;
  FPlayback.Seek(EnsureRange(APos, 0, 0.999));
  FLastPlaySec := -2;
end;

{ the keys of the main window that are about playback work in a view as well }
function TMainForm.NowViewKey(var Key: Word; Shift: TShiftState): Boolean;
begin
  Result := True;
  if (Shift = [ssCtrl, ssShift]) and (Key = Ord('T')) then
  begin
    MnCompare(nil);
    Exit;
  end;
  if Shift = [ssCtrl] then
    case Key of
      Ord('M'): ToggleMute;
      Ord('S'): ShuffleClick(nil);
      Ord('R'): RepeatClick(nil);
      Ord('E'): MnStopAfter(nil);
      Ord('Q'): Application.QueueAsyncCall(@NowViewAsync, NOW_QUIT);
      VK_UP: ChangeVolume(20);
      VK_DOWN: ChangeVolume(-20);
      VK_LEFT: SeekBy(-10);
      VK_RIGHT: SeekBy(10);
    else
      Result := False;
    end
  else if Shift = [] then
    case Key of
      VK_SPACE, VK_MEDIA_PLAY_PAUSE: PlayPause;
      VK_MEDIA_STOP: StopPlayback;
      VK_MEDIA_NEXT_TRACK: NextTrack;
      VK_MEDIA_PREV_TRACK: PrevTrack;
      VK_F11: MnFullScreen(nil);
      VK_F12: MnMiniPlayer(nil);
    else
      Result := False;
    end
  else
    Result := False;
end;

procedure TMainForm.NowViewAsync(Data: PtrInt);
begin
  UseDpiOf(Self);
  if FShuttingDown or (csDestroying in ComponentState) then Exit;
  case Data of
    NOW_ENTER_FULL: EnterFullScreen;
    NOW_LEAVE_FULL: LeaveFullScreen;
    NOW_ENTER_MINI: EnterMini;
    NOW_LEAVE_MINI: LeaveMini;
    NOW_QUIT: Close;
  end;
end;

{ Main menu > View, F11 / F12, the title bar's button: on and off }
procedure TMainForm.MnFullScreen(Sender: TObject);
begin
  if FFull <> nil then Application.QueueAsyncCall(@NowViewAsync, NOW_LEAVE_FULL)
  else Application.QueueAsyncCall(@NowViewAsync, NOW_ENTER_FULL);
end;

procedure TMainForm.MnMiniPlayer(Sender: TObject);
begin
  if FMini <> nil then Application.QueueAsyncCall(@NowViewAsync, NOW_LEAVE_MINI)
  else Application.QueueAsyncCall(@NowViewAsync, NOW_ENTER_MINI);
end;

{$IFDEF DEBUG}
{ --test-views=<report>: into and out of the mini player and the full screen
  view, one step per tick, with what must be true after each; writes the
  report and closes. The exit code is the number of failures. }
procedure TMainForm.ViewTestTick(Sender: TObject);

  procedure Check(AOk: Boolean; const AWhat: string);
  begin
    if AOk then FViewTestLog.Add('ok    ' + AWhat)
    else
    begin
      FViewTestLog.Add('FAIL  ' + AWhat);
      Inc(FViewTestFails);
    end;
  end;

var
  R: TRect;
begin
  Inc(FViewTestStep);
  case FViewTestStep of
    1: EnterMini;
    2: begin
         Check((FMini <> nil) and FMini.Visible, 'the mini player is shown');
         Check(not Visible, 'the main window is hidden behind the mini player');
         if FMini <> nil then
         begin
           Check((FMini.ClientWidth = S(MINI_W)) and (FMini.ClientHeight = S(MINI_H)),
             Format('the mini player is %d x %d (%d x %d wanted)', [FMini.ClientWidth, FMini.ClientHeight,
               S(MINI_W), S(MINI_H)]));
           R := FMini.Monitor.WorkareaRect;
           Check((FMini.Left >= R.Left) and (FMini.Top >= R.Top) and (FMini.Left + FMini.Width <= R.Right) and
             (FMini.Top + FMini.Height <= R.Bottom), 'the mini player is inside the work area');
         end;
         LeaveMini;
       end;
    3: begin
         Check(FMini = nil, 'the mini player is gone');
         Check(Visible, 'the main window is back');
         EnterFullScreen;
       end;
    4: begin
         Check((FFull <> nil) and FFull.Visible, 'the full screen view is shown');
         Check(not Visible, 'the main window is hidden behind it');
         if FFull <> nil then
           Check(GetWindow(FFull.Handle, GW_OWNER) = 0, 'the full screen view has no owner (the taskbar gives way)');
         if FFull <> nil then
         begin
           R := Monitor.BoundsRect;
           Check((FFull.Left = R.Left) and (FFull.Top = R.Top) and (FFull.Width = R.Right - R.Left) and
             (FFull.Height = R.Bottom - R.Top), Format('it covers the monitor (%d x %d at %d, %d)',
               [FFull.Width, FFull.Height, FFull.Left, FFull.Top]));
           Check(FFull.Seek.Width > FFull.ClientWidth div 2, 'its seek bar is laid out');
           Check(FFull.BtnPlay.Top + FFull.BtnPlay.Height < FFull.ClientHeight, 'its buttons are on the screen');
         end;
         Check(AppSettings.Data.FullScreenView, 'the full screen view is remembered');
         { straight from one view into the other }
         EnterMini;
       end;
    5: begin
         Check(FFull = nil, 'the full screen view is gone');
         Check(not AppSettings.Data.FullScreenView, 'it is no longer remembered');
         Check((FMini <> nil) and not Visible, 'the mini player took its place');
         EnterFullScreen;
       end;
    6: begin
         Check((FMini = nil) and (FFull <> nil), 'the full screen view took the mini player''s place');
         Check(not Visible, 'the main window is hidden behind the full screen view');
         LeaveFullScreen;
       end;
  else
    FViewTestTimer.Enabled := False;
    Check((FFull = nil) and (FMini = nil) and Visible, 'only the main window is left');
    FViewTestLog.Add(Format('%d failures', [FViewTestFails]));
    try
      FViewTestLog.SaveToFile(FViewTestFile);
    except
    end;
    FreeAndNil(FViewTestLog);
    ExitCode := FViewTestFails;
    Close;
  end;
end;
{$ENDIF}
