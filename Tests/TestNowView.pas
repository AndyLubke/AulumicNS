{ =============================================================================
  AulumicNS tests - TestNowView
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The full screen view and the mini player: the full screen view keeps its
  controls on the screen and apart at every size, its sizes follow the
  window, and both views report what the user did.
  =============================================================================}
unit TestNowView;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Forms, Controls, LCLType, fpcunit, testregistry,
  AuTheme, AuControls, AuNowView, AuGfx, uOSUtils;

type
  TTestNowView = class(TTestCase)
  private
    FActions: string;
    FSeeks: string;
    procedure ViewAction(Sender: TObject; AAction: TNowAction);
    procedure ViewSeek(Sender: TObject; APos: Double; AFinal: Boolean);
    function ViewKey(var Key: Word; Shift: TShiftState): Boolean;
    procedure CheckFullAt(AWidth, AHeight: Integer);
  published
    procedure TheSizesFollowTheWindow;
    procedure TheFullScreenViewFitsEveryScreen;
    procedure TheMiniPlayerHasItsControlsInside;
    procedure ButtonsAndKeysReportWhatWasDone;
    procedure APositionIsShownAndASeekReported;
    procedure TheCoverBackdropKeepsTheTextReadable;
  end;

implementation

type
  TFullAccess = class(TFullScreenForm);
  TMiniAccess = class(TMiniPlayerForm);

procedure TTestNowView.ViewAction(Sender: TObject; AAction: TNowAction);
begin
  FActions := FActions + IntToStr(Ord(AAction)) + ' ';
end;

procedure TTestNowView.ViewSeek(Sender: TObject; APos: Double; AFinal: Boolean);
begin
  FSeeks := FSeeks + PointNotation(Format('%.2f%s ', [APos, BoolToStr(AFinal, '!', '')]));
end;

function TTestNowView.ViewKey(var Key: Word; Shift: TShiftState): Boolean;
begin
  Result := (Key = VK_SPACE) and (Shift = []);
  if Result then FActions := FActions + 'space ';
end;

procedure TTestNowView.TheSizesFollowTheWindow;
begin
  AssertEquals('1080 lines: one pixel per line', 1.0, FullScreenUnit(1920, 1080), 0.001);
  AssertEquals('4K: twice the size', 2.0, FullScreenUnit(3840, 2160), 0.001);
  AssertEquals('720 lines', 720 / 1080, FullScreenUnit(1280, 720), 0.001);
  AssertTrue('a narrow window goes by its width', FullScreenUnit(1000, 1080) < 0.7);
  AssertEquals('never below its least size', 0.3, FullScreenUnit(300, 200), 0.001);
end;

procedure TTestNowView.CheckFullAt(AWidth, AHeight: Integer);
var
  F: TFullAccess;
  Where: string;
  I: Integer;
  C: TControl;
  A, B, X: TRect;
  L: array[0..6] of TControl;
begin
  Where := Format(' at %d x %d', [AWidth, AHeight]);
  F := TFullAccess.CreateView(nil);
  try
    F.KeepControls;
    F.SetBounds(0, 0, AWidth, AHeight);
    F.Layout;
    L[0] := F.Seek;
    L[1] := F.BtnPrev;
    L[2] := F.BtnPlay;
    L[3] := F.BtnNext;
    L[4] := F.BtnLeave;
    L[5] := F.Meter;
    L[6] := F.BtnQuit;
    AssertTrue('Quit is in the corner, right of Leave, with a gap' + Where,
      F.BtnLeave.Left + F.BtnLeave.Width + F.BtnQuit.Width div 4 <= F.BtnQuit.Left);
    for I := 0 to High(L) do
    begin
      C := L[I];
      if not C.Visible then Continue;
      AssertTrue(C.ClassName + ' ' + IntToStr(I) + ' is inside the window' + Where,
        (C.Left >= 0) and (C.Top >= 0) and (C.Left + C.Width <= AWidth) and (C.Top + C.Height <= AHeight));
      AssertTrue(C.ClassName + ' ' + IntToStr(I) + ' has a size' + Where, (C.Width > 8) and (C.Height > 8));
    end;
    { the seek bar is above the buttons, the cover above the seek bar }
    AssertTrue('the seek bar ends above the buttons' + Where, F.Seek.Top + F.Seek.Height <= F.BtnPlay.Top);
    AssertTrue('the cover ends above the seek bar' + Where, F.CoverRect.Bottom <= F.Seek.Top);
    AssertTrue('the cover has a size' + Where, F.CoverSide > 40);
    AssertTrue('the buttons are side by side' + Where,
      (F.BtnPrev.Left + F.BtnPrev.Width <= F.BtnPlay.Left) and (F.BtnPlay.Left + F.BtnPlay.Width <= F.BtnNext.Left));
    { the text has room, and does not lie on the cover or the meter }
    A := F.TextRect;
    AssertTrue('the text has room' + Where, (A.Right - A.Left > 100) and (A.Bottom > A.Top));
    B := F.CoverRect;
    AssertFalse('the text is not on the cover' + Where, IntersectRect(X, A, B));
    if F.Meter.Visible then
      AssertTrue('the text ends before the meter' + Where, A.Right <= F.Meter.Left);
  finally
    F.Free;
  end;
end;

procedure TTestNowView.TheFullScreenViewFitsEveryScreen;
const
  SIZES: array[0..9, 0..1] of Integer = ((1280, 720), (1366, 768), (1920, 1080), (2560, 1440), (3840, 2160),
    (3440, 1440), (1280, 1024), (1024, 768), (1080, 1920), (800, 600));
  DPIS: array[0..3] of Integer = (96, 144, 192, 288);
var
  I, D, Old: Integer;
begin
  Old := ForcedDpi;
  try
    for D := 0 to High(DPIS) do
    begin
      ForcedDpi := DPIS[D];
      CurDpi := DPIS[D];
      for I := 0 to High(SIZES) do CheckFullAt(SIZES[I, 0], SIZES[I, 1]);
    end;
  finally
    ForcedDpi := Old;
    CurDpi := 96;
  end;
end;

procedure TTestNowView.TheMiniPlayerHasItsControlsInside;
var
  F: TMiniAccess;
  I: Integer;
  L: array[0..6] of TControl;
begin
  F := TMiniAccess.CreateView(nil);
  try
    F.Layout;
    L[0] := F.Seek;
    L[1] := F.BtnPrev;
    L[2] := F.BtnPlay;
    L[3] := F.BtnNext;
    L[4] := F.BtnVolume;
    L[5] := F.BtnMain;
    L[6] := F.BtnQuit;
    for I := 0 to High(L) do
      AssertTrue('control ' + IntToStr(I) + ' is inside the mini player',
        (L[I].Left >= 0) and (L[I].Top >= 0) and (L[I].Left + L[I].Width <= F.ClientWidth) and
        (L[I].Top + L[I].Height <= F.ClientHeight));
    AssertTrue('the buttons do not reach the volume', F.BtnNext.Left + F.BtnNext.Width < F.BtnVolume.Left);
    AssertTrue('the cover is a square inside the window', (F.CoverSide > 0) and (F.CoverSide < F.ClientHeight));
    AssertTrue('the seek bar starts right of the cover', F.Seek.Left > F.CoverRect.Right);
  finally
    F.Free;
  end;
end;

procedure TTestNowView.ButtonsAndKeysReportWhatWasDone;
var
  F: TFullAccess;
  M: TMiniAccess;
  K: Word;
begin
  FActions := '';
  F := TFullAccess.CreateView(nil);
  try
    F.KeepControls;
    F.OnAction := @ViewAction;
    F.OnKey := @ViewKey;
    F.BtnPrev.Click;
    F.BtnPlay.Click;
    F.BtnNext.Click;
    F.BtnLeave.Click;
    F.BtnQuit.Click;
    AssertEquals(Format('%d %d %d %d %d ', [Ord(naPrev), Ord(naPlayPause), Ord(naNext), Ord(naLeave), Ord(naQuit)]),
      FActions);
    FActions := '';
    K := VK_ESCAPE;
    F.KeyDown(K, []);
    AssertEquals('Escape leaves', IntToStr(Ord(naLeave)) + ' ', FActions);
    AssertEquals('and is used up', 0, K);
    FActions := '';
    K := VK_SPACE;
    F.KeyDown(K, []);
    AssertEquals('other keys go to the main window', 'space ', FActions);
    AssertEquals(0, K);
    K := VK_TAB;
    F.KeyDown(K, []);
    AssertEquals('a key nobody wants stays', VK_TAB, K);
  finally
    F.Free;
  end;
  FActions := '';
  M := TMiniAccess.CreateView(nil);
  try
    M.OnAction := @ViewAction;
    M.BtnVolume.Click;
    M.BtnMain.Click;
    M.BtnQuit.Click;
    AssertEquals(Format('%d %d %d ', [Ord(naVolume), Ord(naLeave), Ord(naQuit)]), FActions);
  finally
    M.Free;
  end;
end;

procedure TTestNowView.APositionIsShownAndASeekReported;
var
  M: TMiniAccess;
  Info: TNowInfo;
begin
  FSeeks := '';
  M := TMiniAccess.CreateView(nil);
  try
    M.OnSeek := @ViewSeek;
    AssertFalse('nothing to seek in before a track plays', M.Seek.Enabled);
    Info := Default(TNowInfo);
    Info.HasTrack := True;
    Info.Title := 'A title';
    M.SetInfo(Info);
    AssertEquals('A title', M.Info.Title);
    M.SetPosition(0.25, '1:00', '4:00', True);
    AssertTrue(M.Seek.Enabled);
    AssertEquals(0.25, M.Seek.Position, 0.001);
    AssertEquals('1:00', M.FPosText);
    AssertEquals('4:00', M.FTotalText);
    { the release of the knob is what seeks }
    M.Seek.Position := 0.5;
    M.Seek.OnChangeEnd(M.Seek);
    AssertEquals('0.50! ', FSeeks);
    M.SetPlaying(True);
    AssertTrue('the button shows what a click does', M.BtnPlay.Hint = 'Pause (Space)');
    M.SetPlaying(False);
    AssertTrue(M.BtnPlay.Hint = 'Play (Space)');
  finally
    M.Free;
  end;
end;

{ The full screen view's background from the cover: whatever the cover is -
  white, black, a loud red, halves of two colours - the dim text keeps a
  contrast of 4.5 against every pixel of it, in the dark and in the light
  theme; a coloured cover leaves its colour in it, and its two halves stay
  apart (left is not right) }
procedure TTestNowView.TheCoverBackdropKeepsTheTextReadable;
const
  { background and dim text of the dark and of the light theme }
  BGS: array[0..1] of TARGB = ($FF14151A, $FFF4F6FA);
  TXS: array[0..1] of TARGB = ($FF9AA2AD, $FF5A6270);
  COVERS: array[0..4, 0..1] of TARGB = (($FFFFFFFF, $FFFFFFFF), ($FF000000, $FF000000),
    ($FFE02020, $FFE02020), ($FF2060E0, $FFF0C020), ($FF808080, $FF20C040));
var
  Cover, Back: TGfxBitmap;
  Th, C, X, Y: Integer;
  Worst: Double;
  Coloured: Boolean;
  Px: TARGB;
begin
  for Th := 0 to 1 do
    for C := 0 to High(COVERS) do
    begin
      Cover := TGfxBitmap.Create(200, 200);
      try
        for Y := 0 to 199 do
          for X := 0 to 199 do
            if X < 100 then Cover.Row(Y)[X] := COVERS[C, 0] else Cover.Row(Y)[X] := COVERS[C, 1];
        Back := MakeCoverBackdrop(Cover, BGS[Th], TXS[Th]);
        try
          Worst := 100;
          Coloured := False;
          for Y := 0 to Back.Height - 1 do
            for X := 0 to Back.Width - 1 do
            begin
              Px := Back.Row(Y)[X];
              AssertEquals('Opaque', $FF, Px shr 24);
              if ContrastOf(TXS[Th], Px) < Worst then Worst := ContrastOf(TXS[Th], Px);
              if (Px and $FFFFFF) <> (BGS[Th] and $FFFFFF) then Coloured := True;
            end;
          AssertTrue(Format('Theme %d, cover %d: the text keeps 4.5 (worst %.2f)', [Th, C, Worst]), Worst >= 4.5);
          { the loud red and the two-coloured covers show in it }
          if C >= 2 then
            AssertTrue(Format('Theme %d, cover %d: its colour is in the background', [Th, C]), Coloured);
          if C = 3 then
            AssertTrue('The left half is not the right half',
              Back.Row(Back.Height div 2)[1] <> Back.Row(Back.Height div 2)[Back.Width - 2]);
        finally
          DisposeBitmap(Back);
        end;
      finally
        DisposeBitmap(Cover);
      end;
    end;
end;

initialization
  RegisterTest(TTestNowView);

end.
