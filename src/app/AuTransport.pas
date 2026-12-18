unit AuTransport;

{ ==============================================================================
  AulumicNS - AuTransport
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The bottom of the main window:
  TTransportBar - position / seek bar with the times, the transport buttons
                  in the middle (shuffle, stop, previous, play / pause, next,
                  jump to now playing, repeat) and on the right the output
                  device, the tone control and the volume (with percent)
                  (TWaveSeek: the slider that shows the track's loudness shape)
  TStatusStrip  - status line: background progress (a thin line on top),
                  the status text, the clickable ReplayGain scan notice and
                  the engine details
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, LCLType,
  AuGfx, AuTheme, AuIcons, AuControls, AuExtra, uAppStrings, uEqStore, AuWaveform;

type
  { TWaveSeek - the seek bar. With a shape (Wave) it draws the track as bars,
    each the highest sample (light) and the RMS level (solid) of its part on a
    dB scale (WAVE_FLOOR_DB at the centre line); the part played in the
    accent colour, a thin line at the position. Columns that are not read yet
    are the plain line, so the shape fills in from the left. Without a shape
    it is the plain slider. }

  TWaveSeek = class(TAuSlider)
  private
    FWave: TWaveform;
    FDrawnFilled: Integer;
    FDrawnState: TWaveState;
    FBarPitch: Single;
    procedure SetWave(AWave: TWaveform);
  protected
    procedure DrawTrack(G: TGfx; FX: Single; AFill: TARGB); override;
  public
    // Repaints when more of the shape is ready than was drawn (UI timer)
    procedure CheckWave;
    // nil: the plain slider. The shape is not owned: whoever owns it hands in
    // another one (or nil) before a paint can come after it was freed
    property Wave: TWaveform read FWave write SetWave;
    // The distance of the bars in pixels; 0 = 3 at the window's scaling (the
    // full screen view sets it from the size of its screen)
    property BarPitch: Single read FBarPitch write FBarPitch;
  end;

  { TTransportBar }

  TTransportBar = class(TAuPanel)
  private
    FTimeW: Integer;
    procedure LayoutButtons;
  protected
    procedure Resize; override;
  public
    LblPos, LblTotal, LblVolPct: TAuLabel;
    Seek: TWaveSeek;
    BtnShuffle, BtnStop, BtnPrev, BtnPlay, BtnNext, BtnJump, BtnRepeat: TAuIconButton;
    BtnDevice: TAuDropButton;
    BtnTone, BtnVolume: TAuIconButton;
    { the small arrow right of the Tone Control button: its menu of what
      plays (off, tone control, the equalizer's profiles) }
    BtnToneMenu: TAuIconButton;
    constructor Create(AOwner: TComponent); override;
    procedure DpiChanged; override;
    procedure SetPlaying(V: Boolean);
    procedure SetRepeatMode(M: Integer);
    procedure SetVolumeDisplay(Vol: Double; Muted, Locked: Boolean);
    procedure SetDeviceName(const AName: string);
  end;

  { TStatusStrip }

  TStatusStrip = class(TAuControl)
  private
    FStatus, FEngine, FRgText, FIdle, FWarn: string;
    FProgress: Single;            // < 0: no background task
    FRgRect: TRect;
    FRgHot: Boolean;
    FOnRgClick: TNotifyEvent;
    procedure SetStatus(const V: string);
    procedure SetEngine(const V: string);
    procedure SetRgText(const V: string);
    procedure SetIdle(const V: string);
    procedure SetWarn(const V: string);
    procedure SetProgress(V: Single);
  protected
    procedure DoPaint(G: TGfx); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
  public
    constructor Create(AOwner: TComponent); override;
    property StatusText: string read FStatus write SetStatus;
    { at the right end }
    property EngineText: string read FEngine write SetEngine;
    { at the left while there is no status text: what the playlist holds }
    property IdleText: string read FIdle write SetIdle;
    { a warning, left of the engine text, with a dot in front }
    property WarnText: string read FWarn write SetWarn;
    { "[ ReplayGain scanning... Click here to view ]" while a hidden scan runs }
    property RgText: string read FRgText write SetRgText;
    property Progress: Single read FProgress write SetProgress;
    property OnRgClick: TNotifyEvent read FOnRgClick write FOnRgClick;
  end;

const
  TransportHeight = 84;     // unscaled
  WAVE_FLOOR_DB = -24;      // the level at the centre line of the waveform
  StatusHeight = 28;

{ The seconds left of a track at AProg (0 .. 1) of ADur seconds, as the time
  right of the seek bar shows them: rounded up, so it ends on 0 when the track
  does (the position is cut to whole seconds, so the two add up to the length
  within a second); never below 0 }
function RemainingSeconds(AProg, ADur: Double): Integer;

implementation

function RemainingSeconds(AProg, ADur: Double): Integer;
begin
  Result := Math.Max(0, Ceil(ADur - AProg * ADur - 1e-9));
end;

{ ---- TWaveSeek ---- }

procedure TWaveSeek.SetWave(AWave: TWaveform);
begin
  if AWave = FWave then Exit;
  FWave := AWave;
  FDrawnFilled := -1;
  Invalidate;
end;

procedure TWaveSeek.CheckWave;
begin
  if (FWave <> nil) and ((FWave.Filled <> FDrawnFilled) or (FWave.State <> FDrawnState)) then
    Invalidate;
end;

// the height of a level, 0 .. 1 (linear in dB above the floor)
function WaveLevel(V: Single): Single;
begin
  if V <= 0 then Exit(0);
  Result := (20 * Log10(V) - WAVE_FLOOR_DB) / -WAVE_FLOOR_DB;
  if Result < 0 then Result := 0;
  if Result > 1 then Result := 1;
end;

procedure TWaveSeek.DrawTrack(G: TGfx; FX: Single; AFill: TARGB);
var
  Pitch, BarW, Mid, HalfMax, X, XStop, HP, HR, PX, LH: Single;
  N, I, C, C0, C1, Cols, Filled: Integer;
  Pk, Rm: Single;
  CPeak, CRms: TARGB;
begin
  if FWave = nil then
  begin
    inherited DrawTrack(G, FX, AFill);
    Exit;
  end;
  { what is drawn now; CheckWave compares with it }
  Filled := FWave.Filled;
  FDrawnFilled := Filled;
  FDrawnState := FWave.State;
  Pitch := FBarPitch;
  if Pitch <= 0 then Pitch := SF(3);
  BarW := Pitch * 2 / 3;
  N := Trunc(TrackWidth / Pitch);
  if (Filled = 0) or (N < 2) then
  begin
    inherited DrawTrack(G, FX, AFill);
    Exit;
  end;
  Cols := FWave.Cols;
  Mid := Height / 2;
  HalfMax := Height / 2 - S(2);
  XStop := TrackLeft + TrackWidth;
  for I := 0 to N - 1 do
  begin
    C0 := Int64(I) * Cols div N;
    C1 := Int64(I + 1) * Cols div N - 1;
    if C1 < C0 then C1 := C0;
    X := TrackLeft + I * Pitch;
    if C1 >= Filled then
    begin
      XStop := X;
      Break;
    end;
    Pk := 0;
    Rm := 0;
    for C := C0 to C1 do
    begin
      if FWave.Peak(C) > Pk then Pk := FWave.Peak(C);
      if FWave.Rms(C) > Rm then Rm := FWave.Rms(C);
    end;
    HP := Math.Max(SF(1), WaveLevel(Pk) * HalfMax);
    HR := Math.Max(SF(1), WaveLevel(Rm) * HalfMax);
    if X + BarW / 2 <= TrackLeft + FX then
    begin
      CPeak := WithAlpha(AFill, $70);
      CRms := AFill;
    end
    else
    begin
      CPeak := WithAlpha(clThumbHi, $A0);
      CRms := clThumbHi;
    end;
    G.FillRect(X, Mid - HP, BarW, 2 * HP, CPeak);
    G.FillRect(X, Mid - HR, BarW, 2 * HR, CRms);
  end;
  { the part not read yet: the plain line }
  if XStop < TrackLeft + TrackWidth then
  begin
    LH := S(4);
    G.FillRound(XStop, Mid - LH / 2, TrackLeft + TrackWidth - XStop, LH, LH / 2, clThumb);
    if TrackLeft + FX > XStop then
      G.FillRound(XStop, Mid - LH / 2, TrackLeft + FX - XStop, LH, LH / 2, AFill);
  end;
  { the position: a line, so it does not rest on the colours alone }
  if Enabled then
  begin
    { on whole pixels: sharp at every scaling }
    LH := Math.Max(1, Round(Pitch / 3));
    PX := Round(TrackLeft + FX - LH / 2);
    G.FillRect(PX, Round(Mid - HalfMax), LH, Round(2 * HalfMax), clText);
  end;
end;

{ ---- TTransportBar ---- }

constructor TTransportBar.Create(AOwner: TComponent);

  function Btn(AIcon: TAuIcon; const AHint: string; ASize: Integer = 18): TAuIconButton;
  begin
    Result := TAuIconButton.Create(Self);
    Result.Parent := Self;
    Result.Icon := AIcon;
    Result.IconSize := ASize;
    Result.Hint := AHint;
    Result.ShowHint := True;
    Result.SetBounds(0, 0, S(38), S(38));
  end;

  function Lbl(const ACaption: string; ASize: Single; AAlign: Integer): TAuLabel;
  begin
    Result := TAuLabel.Create(Self);
    Result.Parent := Self;
    Result.Caption := ACaption;
    Result.FontSize := ASize;
    Result.TextRole := crTextDim;
    Result.HAlign := AAlign;
    Result.FocusOnClick := False;
  end;

begin
  inherited Create(AOwner);
  BackRole := crSurface;
  Height := S(TransportHeight);
  FTimeW := 52;
  LblPos := Lbl('00:00', 12, 0);
  LblTotal := Lbl('00:00', 12, 2);
  Seek := TWaveSeek.Create(Self);
  Seek.Parent := Self;
  Seek.GpuPaint := True;               // moves all the time while music plays
  Seek.SetRange(0, 1);
  Seek.Step := 5;
  Seek.BigStep := 30;
  Seek.AlwaysAccent := True;
  Seek.Hint := 'Position (Ctrl+Left / Ctrl+Right)';
  BtnShuffle := Btn(icShuffle, HINT_SHUFFLE_OFF);
  BtnStop := Btn(icStopSolid, 'Stop', 17);
  BtnPrev := Btn(icPrev, 'Previous track', 18);
  BtnPlay := Btn(icPlay, 'Play / pause (Space)', 20);
  BtnPlay.Style := ibFilled;
  BtnPlay.SetBounds(0, 0, S(46), S(46));
  BtnNext := Btn(icNext, 'Next track', 18);
  BtnJump := Btn(icLocate, 'Jump to Now Playing (Ctrl+J)');
  BtnRepeat := Btn(icRepeat, HINT_REPEAT_OFF);
  BtnDevice := TAuDropButton.Create(Self);
  BtnDevice.Parent := Self;
  BtnDevice.Flat := True;
  BtnDevice.Icon := icHeadphones;
  BtnDevice.TextSize := 13;
  BtnDevice.Caption := 'Default device';
  BtnDevice.Hint := 'Output device';
  BtnDevice.ShowHint := True;
  BtnTone := Btn(icEqualizer, 'EQ (Ctrl+T)');
  BtnToneMenu := Btn(icChevronDown, SoundHintText(False, False, False, ''), 12);
  BtnVolume := Btn(icVolume2, 'Volume (Ctrl+Up / Ctrl+Down, Ctrl+M mute)');
  LblVolPct := Lbl('100%', 10.5, 1);
  { tab order as the bar reads: the seek bar above, then the transport
    buttons, then the right group }
  Seek.TabOrder := 0;
  BtnShuffle.TabOrder := 1;
  BtnStop.TabOrder := 2;
  BtnPrev.TabOrder := 3;
  BtnPlay.TabOrder := 4;
  BtnNext.TabOrder := 5;
  BtnJump.TabOrder := 6;
  BtnRepeat.TabOrder := 7;
  BtnDevice.TabOrder := 8;
  BtnTone.TabOrder := 9;
  BtnToneMenu.TabOrder := 10;
  BtnVolume.TabOrder := 11;
end;

procedure TTransportBar.DpiChanged;
begin
  inherited DpiChanged;
  LayoutButtons;
end;

procedure TTransportBar.Resize;
begin
  inherited Resize;
  LayoutButtons;
end;

procedure TTransportBar.LayoutButtons;
var
  SeekH, RowTop, RowH, CX, X, W, BW, Gap, RightX: Integer;
begin
  if BtnPlay = nil then Exit;
  SeekH := S(26);
  LblPos.SetBounds(S(20), S(4), S(FTimeW), SeekH);
  LblTotal.SetBounds(Width - S(20) - S(FTimeW), S(4), S(FTimeW), SeekH);
  Seek.SetBounds(LblPos.Left + LblPos.Width + S(6), S(4), LblTotal.Left - S(6) - (LblPos.Left + LblPos.Width + S(6)), SeekH);
  RowTop := SeekH + S(6);
  RowH := Height - RowTop - S(4);
  { the transport buttons, centred }
  BW := S(38);
  Gap := S(6);
  W := 6 * BW + BtnPlay.Width + 6 * Gap;
  CX := Width div 2;
  X := CX - W div 2;
  BtnShuffle.SetBounds(X, RowTop + (RowH - BW) div 2, BW, BW); Inc(X, BW + Gap);
  BtnStop.SetBounds(X, RowTop + (RowH - BW) div 2, BW, BW); Inc(X, BW + Gap);
  BtnPrev.SetBounds(X, RowTop + (RowH - BW) div 2, BW, BW); Inc(X, BW + Gap);
  BtnPlay.SetBounds(X, RowTop + (RowH - BtnPlay.Height) div 2, BtnPlay.Width, BtnPlay.Height); Inc(X, BtnPlay.Width + Gap);
  BtnNext.SetBounds(X, RowTop + (RowH - BW) div 2, BW, BW); Inc(X, BW + Gap);
  BtnJump.SetBounds(X, RowTop + (RowH - BW) div 2, BW, BW); Inc(X, BW + Gap);
  BtnRepeat.SetBounds(X, RowTop + (RowH - BW) div 2, BW, BW);
  { right group: device, tone, volume (with the percent below) }
  RightX := Width - S(20);
  BtnVolume.SetBounds(RightX - BW, RowTop + (RowH - BW) div 2 - S(7), BW, BW);
  LblVolPct.SetBounds(BtnVolume.Left - S(8), BtnVolume.Top + BW - S(4), BW + S(16), S(16));
  BtnToneMenu.SetBounds(BtnVolume.Left - S(8) - S(18), RowTop + (RowH - BW) div 2, S(18), BW);
  BtnTone.SetBounds(BtnToneMenu.Left - BW, RowTop + (RowH - BW) div 2, BW, BW);
  W := Math.Min(BtnDevice.PreferredWidth, S(260));
  { never into the transport buttons }
  W := Math.Min(W, BtnTone.Left - S(10) - (BtnRepeat.Left + BW + S(24)));
  BtnDevice.Visible := W > S(60);
  if BtnDevice.Visible then
    BtnDevice.SetBounds(BtnTone.Left - S(10) - W, RowTop + (RowH - S(34)) div 2, W, S(34));
end;

procedure TTransportBar.SetPlaying(V: Boolean);
begin
  if V then
  begin
    BtnPlay.Icon := icPause;
    BtnPlay.Hint := 'Pause (Space)';
  end
  else
  begin
    BtnPlay.Icon := icPlay;
    BtnPlay.Hint := 'Play (Space)';
  end;
end;

procedure TTransportBar.SetRepeatMode(M: Integer);
begin
  case M of
    1: begin BtnRepeat.Icon := icRepeat; BtnRepeat.Active := True; BtnRepeat.Hint := HINT_REPEAT_ALL; end;
    2: begin BtnRepeat.Icon := icRepeatOne; BtnRepeat.Active := True; BtnRepeat.Hint := HINT_REPEAT_TRACK; end;
  else
    begin BtnRepeat.Icon := icRepeat; BtnRepeat.Active := False; BtnRepeat.Hint := HINT_REPEAT_OFF; end;
  end;
end;

procedure TTransportBar.SetVolumeDisplay(Vol: Double; Muted, Locked: Boolean);
begin
  if Muted then BtnVolume.Icon := icMute
  else if Vol <= 0.001 then BtnVolume.Icon := icVolume0
  else if Vol < 0.5 then BtnVolume.Icon := icVolume1
  else BtnVolume.Icon := icVolume2;
  if Locked then LblVolPct.Caption := 'Fixed'
  else if Muted then LblVolPct.Caption := 'Mute'
  else LblVolPct.Caption := IntToStr(Round(Vol * 100)) + '%';
end;

procedure TTransportBar.SetDeviceName(const AName: string);
begin
  BtnDevice.Caption := AName;
  LayoutButtons;
end;

{ ---- TStatusStrip ---- }

constructor TStatusStrip.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BackRole := crSurface;
  FocusOnClick := False;
  FProgress := -1;
  Height := S(StatusHeight);
end;

procedure TStatusStrip.SetStatus(const V: string);
begin
  if V = FStatus then Exit;
  FStatus := V;
  Invalidate;
end;

procedure TStatusStrip.SetEngine(const V: string);
begin
  if V = FEngine then Exit;
  FEngine := V;
  Invalidate;
end;

procedure TStatusStrip.SetRgText(const V: string);
begin
  if V = FRgText then Exit;
  FRgText := V;
  Invalidate;
end;

procedure TStatusStrip.SetIdle(const V: string);
begin
  if V = FIdle then Exit;
  FIdle := V;
  Invalidate;
end;

procedure TStatusStrip.SetWarn(const V: string);
begin
  if V = FWarn then Exit;
  FWarn := V;
  Invalidate;
end;

procedure TStatusStrip.SetProgress(V: Single);
begin
  if V = FProgress then Exit;
  FProgress := V;
  Invalidate;
end;

procedure TStatusStrip.DoPaint(G: TGfx);
var
  F: TGfxFont;
  X, W, R: Integer;
  Fg: TARGB;
  LeftText: string;
begin
  G.FillRect(0, 0, Width, Height, EffBack);
  G.FillRect(0, 0, Width, 1, clBorder);
  if FProgress >= 0 then
    G.FillRect(S(10), 0, Math.Max(0, (Width - S(20)) * Math.Min(1, FProgress)), SF(2), clAccent);
  F := UIFont(12);
  X := S(12);
  if FStatus <> '' then LeftText := FStatus else LeftText := FIdle;
  if LeftText <> '' then
  begin
    W := Ceil(TextWidth(LeftText, F));
    G.Text(LeftText, X, 0, Math.Min(W + S(4), Width - X), Height, F, clTextDim, 0, 1);
    Inc(X, W + S(16));
  end;
  FRgRect := Rect(0, 0, 0, 0);
  if FRgText <> '' then
  begin
    W := Ceil(TextWidth(FRgText, F));
    FRgRect := Rect(X, 0, X + W, Height);
    if FRgHot then Fg := clText else Fg := clAccentText;
    G.Text(FRgText, X, 0, W + S(4), Height, F, Fg, 0, 1);
    Inc(X, W + S(16));
  end;
  { from the right end: the engine text, then the warning }
  R := Width - S(12);
  if FEngine <> '' then
  begin
    W := Ceil(TextWidth(FEngine, F)) + S(4);
    if R - W > X then G.Text(FEngine, R - W, 0, W, Height, F, clTextFaint, 2, 1);
    R := R - W - S(16);
  end;
  if FWarn <> '' then
  begin
    W := Ceil(TextWidth(FWarn, F)) + S(4);
    if R - W - S(12) > X then
    begin
      G.FillCircle(R - W - S(7), Height / 2, SF(3), clWarn);
      G.Text(FWarn, R - W, 0, W, Height, F, clWarn, 2, 1);
    end;
  end;
end;

procedure TStatusStrip.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  H: Boolean;
begin
  inherited MouseMove(Shift, X, Y);
  H := PtInRect(FRgRect, Point(X, Y));
  if H <> FRgHot then
  begin
    FRgHot := H;
    if H then Cursor := crHandPoint else Cursor := crDefault;
    Invalidate;
  end;
end;

procedure TStatusStrip.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if (Button = mbLeft) and PtInRect(FRgRect, Point(X, Y)) and Assigned(FOnRgClick) then FOnRgClick(Self);
end;

procedure TStatusStrip.MouseLeave;
begin
  inherited MouseLeave;
  if FRgHot then
  begin
    FRgHot := False;
    Cursor := crDefault;
    Invalidate;
  end;
end;

end.
