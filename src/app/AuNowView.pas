unit AuNowView;

{ ==============================================================================
  AulumicNS - AuNowView
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Two other looks at what plays, each a window of its own that the main
  window fills and drives:
  TFullScreenForm - Now Playing over the whole monitor, to be read from a
                    distance: cover, title, artist, album, what the file
                    is, the next track, the peak meter,
                    the seek bar, three transport buttons, and at the top
                    right a button back to the main window and one that
                    closes the program. Every size
                    follows the height of the window, so it looks the same
                    at every resolution and scaling.
  TMiniPlayerForm - a small window without a title bar that stays on top of
                    other programs: cover, title, artist and album, the seek
                    bar, three transport buttons and the volume. It is
                    dragged by its surface.

  Neither window knows the engine: the main window hands over what to show
  (SetInfo, SetPlaying, SetPosition) and gets what the user did (OnAction,
  OnSeek, OnKey). A window never frees itself - the main window owns it.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, ActiveX, ShlObj, Classes, SysUtils, Math, Controls, Forms, LCLType, ExtCtrls,
  AuGfx, AuTheme, AuIcons, AuControls, AuExtra, AuForms, AuAppIcon, AuTransport;

type
  { what the views show of the track that plays }
  TNowInfo = record
    HasTrack: Boolean;
    Title, Artist, Album: string;
    Source: string;               // "FLAC  ·  24 bit / 96 kHz"
    NextText: string;             // the track that follows ('' = none)
    Cover: TBytes;                // the picture file as it is stored
  end;

  TNowAction = (naPlayPause, naPrev, naNext, naVolume, naLeave, naQuit);
  TNowActionEvent = procedure(Sender: TObject; AAction: TNowAction) of object;
  TNowSeekEvent = procedure(Sender: TObject; APos: Double; AFinal: Boolean) of object;
  { True: the key was used }
  TNowKeyEvent = function(var Key: Word; Shift: TShiftState): Boolean of object;
  TNowDrawEvent = procedure(G: TGfx) of object;

  { TNowFace - the surface of a view: its window draws on it }

  TNowFace = class(TAuControl)
  private
    FOnDraw: TNowDrawEvent;
  protected
    procedure DoPaint(G: TGfx); override;
  public
    property OnDraw: TNowDrawEvent read FOnDraw write FOnDraw;
  end;

  { TNowForm - what both views share }

  TNowForm = class(TAuForm)
  private
    FOnAction: TNowActionEvent;
    FOnSeek: TNowSeekEvent;
    FOnKey: TNowKeyEvent;
    procedure ButtonClick(Sender: TObject);
    procedure SeekChange(Sender: TObject);
    procedure SeekEnd(Sender: TObject);
    procedure FaceDraw(G: TGfx);
  protected
    FInfo: TNowInfo;
    FCover: TGfxBitmap;
    FCoverSerial: Integer;      // counts the covers loaded (a new one may get the old one's address)
    FCoverSide: Integer;          // the side the cover was decoded for
    FPlaying: Boolean;
    FPosText, FTotalText: string;
    FFace: TNowFace;
    function NewButton(AIcon: TAuIcon; const AHint: string; AAction: TNowAction): TAuIconButton;
    procedure DoAction(AAction: TNowAction);
    { the side of the cover on the screen, in pixels }
    function CoverSide: Integer; virtual; abstract;
    procedure Layout; virtual; abstract;
    procedure Draw(G: TGfx); virtual; abstract;
    procedure LoadCover;
    { the cover is another one (or gone) }
    procedure CoverChanged; virtual;
    procedure Resize; override;
    procedure DpiUpdated; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoClose(var CloseAction: TCloseAction); override;
  public
    { the seek bar of the main window's kind: the main window hands it the
      waveform (Seek.Wave) as it does its own }
    Seek: TWaveSeek;
    BtnPrev, BtnPlay, BtnNext: TAuIconButton;
    { the surface the view draws on; its controls lie on it }
    property Face: TNowFace read FFace;
    constructor CreateView(AOwner: TComponent); virtual;
    destructor Destroy; override;
    procedure SetInfo(const AInfo: TNowInfo);
    procedure SetPlaying(V: Boolean);
    { AProg 0 .. 1; AEnabled: the track can be seeked }
    procedure SetPosition(AProg: Double; const APos, ATotal: string; AEnabled: Boolean);
    property Info: TNowInfo read FInfo;
    property OnAction: TNowActionEvent read FOnAction write FOnAction;
    property OnSeek: TNowSeekEvent read FOnSeek write FOnSeek;
    property OnKey: TNowKeyEvent read FOnKey write FOnKey;
  end;

  { TFullScreenForm }

  TFullScreenForm = class(TNowForm)
  private
    FUnit: Single;                // pixels per 1 / 1080 of the height
    FTall: Boolean;               // a screen higher than wide: the text below the cover
    FCoverRect, FTextRect: TRect;
    FShowMeter: Boolean;
    FShowSpectrum: Boolean;     // the meter is the spectrum, wide under the text
    FCoverBackdrop: Boolean;    // the background takes the cover's colours
    FBackdrop: TGfxBitmap;      // a few pixels, drawn over the whole view
    FBackKey: string;           // what it was made of
    FIdleTimer: TTimer;
    FLastMouse: TPoint;
    FLastMove: QWord;
    FControlsShown: Boolean;
    function P(V: Single): Integer;
    function Px(V: Single; ABold: Boolean = False): TGfxFont;
    procedure SetShowMeter(V: Boolean);
    procedure SetShowSpectrum(V: Boolean);
    procedure SetCoverBackdrop(V: Boolean);
    function Backdrop: TGfxBitmap;
    procedure InvalidateAll;
    procedure MeterBack(Sender: TObject; G: TGfx);
    procedure IdleTick(Sender: TObject);
    procedure ShowControls(V: Boolean);
  protected
    function CoverSide: Integer; override;
    procedure Layout; override;
    procedure Draw(G: TGfx); override;
    procedure NowOnScreen; override;
    procedure CoverChanged; override;
  public
    Meter: TAuPeakMeter;
    Spectrum: TAuSpectrumBars;
    BtnLeave, BtnQuit: TAuIconButton;
    constructor CreateView(AOwner: TComponent); override;
    destructor Destroy; override;
    { the controls stay (a screenshot, a test) }
    procedure KeepControls;
    property ShowMeter: Boolean read FShowMeter write SetShowMeter;
    { with ShowMeter: the spectrum under the text in place of the peak meter }
    property ShowSpectrum: Boolean read FShowSpectrum write SetShowSpectrum;
    { the background in the cover's colours, blurred and brought towards the
      theme's background until the text is easy to read (off, or no cover:
      the plain background) }
    property CoverBackdrop: Boolean read FCoverBackdrop write SetCoverBackdrop;
    { where the cover and the text are drawn }
    property CoverRect: TRect read FCoverRect;
    property TextRect: TRect read FTextRect;
  end;

const
  TITLE_PX = 52;              // the full screen title, in lines of 1080
  TITLE_MIN_PX = 42;          // a long title gets smaller down to this, then it is cut
  BACKDROP_W = 32;             // the backdrop's own size: drawn over the view, it is a blur
  BACKDROP_H = 18;
  BACKDROP_STRENGTH = 0.5;     // how much of the cover's colour at the most
  BACKDROP_CONTRAST = 4.5;     // what AText keeps against every pixel of it
  BACKDROP_MARGIN = 0.2;       // asked of the cells on top of it: drawn over the view, two cells
                               // of different hues blend to something a little darker than both

{ A small picture of ACover's colours for a background: the cover stretched
  to BACKDROP_W x BACKDROP_H, blurred, and mixed into ABg - as strongly as
  BACKDROP_STRENGTH, or less, until AText (the dimmest text drawn on it) has
  BACKDROP_CONTRAST against every pixel. The caller frees it. }
function MakeCoverBackdrop(ACover: TGfxBitmap; ABg, AText: TARGB): TGfxBitmap;

type
  { TMiniPlayerForm }

  TMiniPlayerForm = class(TNowForm)
  private
    FCoverRect: TRect;
    procedure FaceDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
  protected
    function CoverSide: Integer; override;
    procedure Layout; override;
    procedure Draw(G: TGfx); override;
  public
    BtnVolume, BtnMain, BtnQuit: TAuIconButton;
    constructor CreateView(AOwner: TComponent); override;
    procedure SetVolumeDisplay(AVolume: Double; AMuted: Boolean);
    property CoverRect: TRect read FCoverRect;
    { the size of the window at its scaling }
    procedure ApplySize;
  end;

const
  MINI_W = 420;                   // unscaled
  MINI_H = 112;

{ pixels per design line of the full screen view (its sizes are written for
  a screen of 1080 lines): it follows the window alone, not the scaling }
function FullScreenUnit(AWidth, AHeight: Integer): Single;

implementation

const
  FULL_DESIGN_H = 1080;
  { the width a screen of 1080 lines needs for the cover beside the text }
  FULL_DESIGN_W = 1500;
  { never smaller than this, whatever the window }
  FULL_MIN_UNIT = 0.3;
  IDLE_HIDE_MS = 3000;
  SC_DRAGMOVE = $F012;

function MakeCoverBackdrop(ACover: TGfxBitmap; ABg, AText: TARGB): TGfxBitmap;
var
  R, G_, B, T: array[0..BACKDROP_W * BACKDROP_H - 1] of Double;
  X, Y, CX, CY, X0, X1, Y0, Y1, N, I, Pass, StepX, StepY, K10: Integer;
  SR, SG, SB, K: Double;
  Px: TARGB;
  Ok: Boolean;
  Cells: array[0..BACKDROP_W * BACKDROP_H - 1] of TARGB;

  procedure Blur(var A: array of Double);
  var
    BX, BY, Cnt, DX, DY: Integer;
    Sum: Double;
  begin
    for BY := 0 to BACKDROP_H - 1 do
      for BX := 0 to BACKDROP_W - 1 do
      begin
        Sum := 0;
        Cnt := 0;
        for DY := -1 to 1 do
          for DX := -1 to 1 do
            if (BX + DX >= 0) and (BX + DX < BACKDROP_W) and (BY + DY >= 0) and (BY + DY < BACKDROP_H) then
            begin
              Sum := Sum + A[(BY + DY) * BACKDROP_W + BX + DX];
              Inc(Cnt);
            end;
        T[BY * BACKDROP_W + BX] := Sum / Cnt;
      end;
    for BX := 0 to BACKDROP_W * BACKDROP_H - 1 do A[BX] := T[BX];
  end;

begin
  Result := TGfxBitmap.Create(BACKDROP_W, BACKDROP_H);
  { the mean colour of each cell of the cover (every few pixels are enough) }
  StepX := Math.Max(1, ACover.Width div (BACKDROP_W * 8));
  StepY := Math.Max(1, ACover.Height div (BACKDROP_H * 8));
  for Y := 0 to BACKDROP_H - 1 do
    for X := 0 to BACKDROP_W - 1 do
    begin
      X0 := X * ACover.Width div BACKDROP_W;
      X1 := Math.Max(X0 + 1, (X + 1) * ACover.Width div BACKDROP_W);
      Y0 := Y * ACover.Height div BACKDROP_H;
      Y1 := Math.Max(Y0 + 1, (Y + 1) * ACover.Height div BACKDROP_H);
      SR := 0; SG := 0; SB := 0; N := 0;
      CY := Y0;
      while (CY < Y1) and (CY < ACover.Height) do
      begin
        CX := X0;
        while (CX < X1) and (CX < ACover.Width) do
        begin
          Px := ACover.Row(CY)[CX];
          SR := SR + ((Px shr 16) and $FF);
          SG := SG + ((Px shr 8) and $FF);
          SB := SB + (Px and $FF);
          Inc(N);
          Inc(CX, StepX);
        end;
        Inc(CY, StepY);
      end;
      if N = 0 then N := 1;
      I := Y * BACKDROP_W + X;
      R[I] := SR / N;
      G_[I] := SG / N;
      B[I] := SB / N;
    end;
  for Pass := 1 to 3 do
  begin
    Blur(R);
    Blur(G_);
    Blur(B);
  end;
  for I := 0 to BACKDROP_W * BACKDROP_H - 1 do
    Cells[I] := TARGB($FF000000 or (Cardinal(Round(R[I])) shl 16) or (Cardinal(Round(G_[I])) shl 8) or
      Cardinal(Round(B[I])));
  { as much of the cover as the text allows }
  K10 := Round(BACKDROP_STRENGTH * 20);
  repeat
    K := K10 / 20;
    Ok := True;
    for I := 0 to BACKDROP_W * BACKDROP_H - 1 do
      if ContrastOf(AText, Blend(ABg, Cells[I], K)) < BACKDROP_CONTRAST + BACKDROP_MARGIN then
      begin
        Ok := False;
        Break;
      end;
    if not Ok then Dec(K10);
  until Ok or (K10 <= 0);
  if K10 < 0 then K10 := 0;
  K := K10 / 20;
  for Y := 0 to BACKDROP_H - 1 do
    for X := 0 to BACKDROP_W - 1 do
      Result.Row(Y)[X] := Blend(ABg, Cells[Y * BACKDROP_W + X], K) or $FF000000;
  Result.Changed;
end;

function FullScreenUnit(AWidth, AHeight: Integer): Single;
begin
  Result := Math.Min(AHeight / FULL_DESIGN_H, AWidth / FULL_DESIGN_W);
  if Result < FULL_MIN_UNIT then Result := FULL_MIN_UNIT;
end;

{ ---- TNowFace ---- }

procedure TNowFace.DoPaint(G: TGfx);
begin
  if Assigned(FOnDraw) then FOnDraw(G)
  else G.FillRect(0, 0, Width, Height, EffBack);
end;

{ ---- TNowForm ---- }

constructor TNowForm.CreateView(AOwner: TComponent);
begin
  CreateNew(AOwner, 0);
  BorderStyle := bsNone;
  Caption := AppTitle;
  FPosText := '0:00';
  FTotalText := '0:00';
  FFace := TNowFace.Create(Self);
  FFace.Parent := Self;
  FFace.Align := alClient;
  FFace.FocusOnClick := False;
  FFace.OnDraw := @FaceDraw;
  Seek := TWaveSeek.Create(Self);
  Seek.Parent := FFace;
  Seek.GpuPaint := True;
  Seek.SetRange(0, 1);
  Seek.Step := 5;
  Seek.BigStep := 30;
  Seek.AlwaysAccent := True;
  Seek.Enabled := False;
  Seek.OnChange := @SeekChange;
  Seek.OnChangeEnd := @SeekEnd;
  BtnPrev := NewButton(icPrev, 'Previous track', naPrev);
  BtnPlay := NewButton(icPlay, 'Play (Space)', naPlayPause);
  BtnPlay.Style := ibFilled;
  BtnNext := NewButton(icNext, 'Next track', naNext);
end;

destructor TNowForm.Destroy;
begin
  if FCover <> nil then DisposeBitmap(FCover);
  FCover := nil;
  inherited Destroy;
end;

function TNowForm.NewButton(AIcon: TAuIcon; const AHint: string; AAction: TNowAction): TAuIconButton;
begin
  Result := TAuIconButton.Create(Self);
  Result.Parent := FFace;
  Result.Icon := AIcon;
  Result.Hint := AHint;
  Result.ShowHint := True;
  Result.Tag := Ord(AAction);
  Result.OnClick := @ButtonClick;
end;

procedure TNowForm.ButtonClick(Sender: TObject);
begin
  DoAction(TNowAction(TComponent(Sender).Tag));
end;

procedure TNowForm.DoAction(AAction: TNowAction);
begin
  if Assigned(FOnAction) then FOnAction(Self, AAction);
end;

procedure TNowForm.SeekChange(Sender: TObject);
begin
  if Seek.Dragging and Assigned(FOnSeek) then FOnSeek(Self, Seek.Position, False);
end;

procedure TNowForm.SeekEnd(Sender: TObject);
begin
  if Assigned(FOnSeek) then FOnSeek(Self, Seek.Position, True);
end;

procedure TNowForm.FaceDraw(G: TGfx);
begin
  Draw(G);
end;

procedure TNowForm.LoadCover;
begin
  if FCover <> nil then DisposeBitmap(FCover);
  FCover := nil;
  FCoverSide := CoverSide;
  if (Length(FInfo.Cover) > 0) and (FCoverSide > 0) then
    FCover := ImageFromBytes(FInfo.Cover, FCoverSide);
end;

procedure TNowForm.CoverChanged;
begin
end;

procedure TNowForm.SetInfo(const AInfo: TNowInfo);
var
  NewCover: Boolean;
begin
  NewCover := Pointer(AInfo.Cover) <> Pointer(FInfo.Cover);
  FInfo := AInfo;
  if NewCover then
  begin
    LoadCover;
    Inc(FCoverSerial);
    CoverChanged;
  end;
  FFace.Invalidate;
end;

procedure TNowForm.SetPlaying(V: Boolean);
begin
  FPlaying := V;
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

procedure TNowForm.SetPosition(AProg: Double; const APos, ATotal: string; AEnabled: Boolean);
begin
  Seek.Enabled := AEnabled;
  if not Seek.Dragging then Seek.Position := AProg;
  if (APos <> FPosText) or (ATotal <> FTotalText) then
  begin
    FPosText := APos;
    FTotalText := ATotal;
    FFace.Invalidate;
  end;
end;

procedure TNowForm.Resize;
begin
  inherited Resize;
  if FFace = nil then Exit;
  Layout;
  { a larger cover than the one decoded: once more, at the new size }
  if (Length(FInfo.Cover) > 0) and (CoverSide > FCoverSide) then LoadCover;
  FFace.Invalidate;
end;

procedure TNowForm.DpiUpdated;
begin
  inherited DpiUpdated;
  if FFace <> nil then Layout;
end;

procedure TNowForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  if Key = 0 then Exit;
  if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    Key := 0;
    DoAction(naLeave);
  end
  else if Assigned(FOnKey) and FOnKey(Key, Shift) then
    Key := 0;
end;

{ Alt+F4 and the taskbar's Close mean the program, as on the main window:
  the main window is asked to close, this window stays until it does }
procedure TNowForm.DoClose(var CloseAction: TCloseAction);
begin
  inherited DoClose(CloseAction);
  CloseAction := caNone;
  DoAction(naQuit);
end;

{ Windows moves the taskbar behind a window that covers the monitor only when
  it takes that window for the active one, and it may look while the window
  is still cloaked. So once the window is on the screen the shell is told
  that it is a full screen window, and it is made the foreground window }
procedure TFullScreenForm.NowOnScreen;
var
  Bar: ITaskbarList2;
begin
  inherited NowOnScreen;
  if not HandleAllocated then Exit;
  Bar := nil;
  if Succeeded(CoCreateInstance(CLSID_TaskbarList, nil, CLSCTX_INPROC_SERVER, ITaskbarList2, Bar)) and
    (Bar <> nil) then
  begin
    if Succeeded(Bar.HrInit) then Bar.MarkFullscreenWindow(Handle, True);
    Bar := nil;
  end;
  SetForegroundWindow(Handle);
end;

{ ---- TFullScreenForm ---- }

constructor TFullScreenForm.CreateView(AOwner: TComponent);
begin
  inherited CreateView(AOwner);
  { a window of its own, with no owner: only for such a window does Windows
    move the taskbar out of the way when it covers the monitor }
  ShowInTaskBar := stAlways;
  FFace.BackRole := crBg;
  FShowMeter := True;
  FControlsShown := True;
  Seek.Hint := 'Position (Ctrl+Left / Ctrl+Right)';
  Meter := TAuPeakMeter.Create(Self);
  Meter.Parent := FFace;
  Meter.OnPaintBack := @MeterBack;
  Spectrum := TAuSpectrumBars.Create(Self);
  Spectrum.Parent := FFace;
  Spectrum.Visible := False;
  Spectrum.OnPaintBack := @MeterBack;
  { the fine spectrum: sixths of an octave, thin bars as the waveform's }
  Spectrum.RestBands := 61;
  Spectrum.BarFill := 0.55;
  { the seek bar and the buttons stand on the view's background too }
  Seek.OnBackPaint := @MeterBack;
  BtnPrev.OnBackPaint := @MeterBack;
  BtnPlay.OnBackPaint := @MeterBack;
  BtnNext.OnBackPaint := @MeterBack;
  { as in a title bar: closing the program in the corner, back to the
    window left of it - and no cross, which could mean either }
  BtnLeave := NewButton(icFitIn, 'Leave full screen (Esc)', naLeave);
  BtnQuit := NewButton(icPower, 'Close Aulumic (Ctrl+Q)', naQuit);
  BtnLeave.OnBackPaint := @MeterBack;
  BtnQuit.OnBackPaint := @MeterBack;
  { the Tab key as the window reads: the two buttons at the top first }
  BtnLeave.TabOrder := 0;
  BtnQuit.TabOrder := 1;
  Seek.TabOrder := 2;
  BtnPrev.TabOrder := 3;
  BtnPlay.TabOrder := 4;
  BtnNext.TabOrder := 5;
  FLastMove := GetTickCount64;
  GetCursorPos(FLastMouse);
  FIdleTimer := TAuTimer.Create(Self);
  FIdleTimer.Interval := 250;
  FIdleTimer.OnTimer := @IdleTick;
  FIdleTimer.Enabled := True;
  Layout;
end;

procedure TFullScreenForm.KeepControls;
begin
  FIdleTimer.Enabled := False;
  ShowControls(True);
end;

function TFullScreenForm.P(V: Single): Integer;
begin
  Result := Round(V * FUnit);
end;

{ a font of V design lines: it follows the window, not the scaling }
function TFullScreenForm.Px(V: Single; ABold: Boolean): TGfxFont;
begin
  Result := UIFont(V * FUnit / UIScale / FontScale, ABold);
end;

procedure TFullScreenForm.SetShowSpectrum(V: Boolean);
begin
  if V = FShowSpectrum then Exit;
  FShowSpectrum := V;
  Layout;
  FFace.Invalidate;
end;

procedure TFullScreenForm.SetShowMeter(V: Boolean);
begin
  if V = FShowMeter then Exit;
  FShowMeter := V;
  Layout;
  FFace.Invalidate;
end;

destructor TFullScreenForm.Destroy;
begin
  if FBackdrop <> nil then DisposeBitmap(FBackdrop);
  FBackdrop := nil;
  inherited Destroy;
end;

procedure TFullScreenForm.SetCoverBackdrop(V: Boolean);
begin
  if V = FCoverBackdrop then Exit;
  FCoverBackdrop := V;
  InvalidateAll;
end;

procedure TFullScreenForm.CoverChanged;
begin
  InvalidateAll;
end;

{ the surface and every control on it: they all show the background }
procedure TFullScreenForm.InvalidateAll;
var
  I: Integer;
begin
  FFace.Invalidate;
  for I := 0 to FFace.ControlCount - 1 do FFace.Controls[I].Invalidate;
end;

{ The backdrop of the cover shown, made when it is first asked for and again
  when the cover or the theme changed; nil: the plain background }
function TFullScreenForm.Backdrop: TGfxBitmap;
var
  Key: string;
begin
  Result := nil;
  if (not FCoverBackdrop) or (FCover = nil) then Exit;
  { (a colour is larger than an Integer: as Int64) }
  Key := Format('%d/%x/%x', [FCoverSerial, Int64(clBg), Int64(clTextDim)]);
  if (FBackdrop = nil) or (Key <> FBackKey) then
  begin
    if FBackdrop <> nil then DisposeBitmap(FBackdrop);
    FBackdrop := MakeCoverBackdrop(FCover, clBg, clTextDim);
    FBackKey := Key;
  end;
  Result := FBackdrop;
end;

{ the view's background as a control at its place sees it (the surface
  itself: at 0, 0) }
procedure TFullScreenForm.MeterBack(Sender: TObject; G: TGfx);
var
  C: TControl;
  B: TGfxBitmap;
  X, Y: Integer;
begin
  C := TControl(Sender);
  X := 0;
  Y := 0;
  if C <> FFace then
  begin
    X := C.Left;
    Y := C.Top;
  end;
  B := Backdrop;
  if B = nil then G.FillRect(0, 0, C.Width, C.Height, clBg)
  else G.DrawBitmap(B, -X, -Y, FFace.Width, FFace.Height);
end;

function TFullScreenForm.CoverSide: Integer;
begin
  Result := FCoverRect.Right - FCoverRect.Left;
end;

procedure TFullScreenForm.Layout;
var
  W, H, M, SeekH, SeekTop, BtnTop, BW, PW, Gap, TimeW, Top_, Bottom_, Side, MeterW, X, IconPx: Integer;
begin
  if (BtnQuit = nil) or (ClientWidth <= 0) or (ClientHeight <= 0) then Exit;
  W := ClientWidth;
  H := ClientHeight;
  FUnit := FullScreenUnit(W, H);
  FTall := W < H;
  M := P(90);
  if FTall then M := P(60);
  { the bottom: the transport buttons, the seek bar above them }
  PW := P(72);
  BW := P(56);
  Gap := P(28);
  BtnTop := H - P(56) - PW;
  SeekH := Math.Max(P(40), S(26));
  SeekTop := BtnTop - P(30) - SeekH;
  TimeW := P(130);
  Seek.SetBounds(M + TimeW, SeekTop, W - 2 * (M + TimeW), SeekH);
  Seek.BarPitch := Math.Max(SF(3), P(4));
  X := (W - (2 * BW + PW + 2 * Gap)) div 2;
  BtnPrev.SetBounds(X, BtnTop + (PW - BW) div 2, BW, BW);
  BtnPlay.SetBounds(X + BW + Gap, BtnTop, PW, PW);
  BtnNext.SetBounds(X + BW + Gap + PW + Gap, BtnTop + (PW - BW) div 2, BW, BW);
  IconPx := Math.Max(12, Round(P(26) / UIScale));
  BtnPrev.IconSize := IconPx;
  BtnNext.IconSize := IconPx;
  BtnPlay.IconSize := Math.Max(14, Round(P(30) / UIScale));
  BW := Math.Max(P(64), S(32));
  BtnQuit.SetBounds(W - P(36) - BW, P(36), BW, BW);
  BtnQuit.IconSize := Math.Max(12, Round(BW * 0.42 / UIScale));
  { half a button between the two: a slip must not close the program }
  BtnLeave.SetBounds(BtnQuit.Left - BW div 2 - BW, P(36), BW, BW);
  BtnLeave.IconSize := BtnQuit.IconSize;
  { the middle: the cover, the text beside it (below it on a high screen),
    the peak meter at the right }
  Top_ := P(90);
  Bottom_ := SeekTop - P(50);
  MeterW := 0;
  if FShowMeter and not FShowSpectrum then MeterW := Math.Max(P(46), S(22));
  if FTall then
  begin
    Side := Math.Min(W - 2 * M, Round((Bottom_ - Top_) * 0.58));
    FCoverRect := Bounds((W - Side) div 2, Top_, Side, Side);
    FTextRect := Rect(M, Top_ + Side + P(40), W - M, Bottom_);
    Meter.Visible := False;
    Spectrum.Visible := False;
  end
  else
  begin
    Side := Math.Min(Bottom_ - Top_, Round((W - 2 * M) * 0.42));
    FCoverRect := Bounds(M, Top_ + (Bottom_ - Top_ - Side) div 2, Side, Side);
    FTextRect := Rect(M + Side + P(72), Top_, W - M, Bottom_);
    Meter.Visible := FShowMeter and not FShowSpectrum;
    Spectrum.Visible := FShowMeter and FShowSpectrum;
    if Meter.Visible then
    begin
      Meter.SetBounds(W - M - MeterW, FCoverRect.Top, MeterW, Side);
      FTextRect.Right := Meter.Left - P(56);
    end;
    { under the text, its foot on the cover's: a fixed size, as fine as the
      waveform below it }
    if Spectrum.Visible then
    begin
      Spectrum.SetBounds(FTextRect.Left, FCoverRect.Bottom - P(120),
        Spectrum.FitWidth(Math.Min(FTextRect.Right - FTextRect.Left, P(560))), P(120));
      FTextRect.Bottom := Spectrum.Top - P(40);
    end;
  end;
end;

procedure TFullScreenForm.Draw(G: TGfx);
var
  FT, FA, FB, FS: TGfxFont;
  X, Y, W, HT, HA, HB, HS, Block, Al, RowH, Rad, TS: Integer;
  Title: string;
begin
  MeterBack(FFace, G);
  if FUnit <= 0 then Exit;
  { the cover }
  Rad := P(14);
  if FCover <> nil then
    G.DrawBitmapCover(FCover, FCoverRect.Left, FCoverRect.Top, CoverSide, CoverSide, Rad)
  else
    DrawAppLogo(G, FCoverRect.Left, FCoverRect.Top, CoverSide, True);
  { the times at both ends of the seek bar }
  FS := Px(26);
  G.Text(FPosText, Seek.Left - P(150), Seek.Top, P(130), Seek.Height, FS, clTextDim, 2, 1);
  G.Text(FTotalText, Seek.Left + Seek.Width + P(20), Seek.Top, P(130), Seek.Height, FS, clTextDim, 0, 1);
  { the text: title, artist, album, what the file is, the next track }
  X := FTextRect.Left;
  W := FTextRect.Right - FTextRect.Left;
  if W <= 0 then Exit;
  if FTall then Al := 1 else Al := 0;
  if FInfo.HasTrack then Title := FInfo.Title else Title := AppTitle;
  { the title at TITLE_PX design lines, smaller for a long one (a classical
    work's full name) down to TITLE_MIN_PX; only longer than that it is cut }
  TS := TITLE_PX;
  FT := Px(TS, True);
  while (TS > TITLE_MIN_PX) and (TextWidth(Title, FT) > W) do
  begin
    Dec(TS, 2);
    FT := Px(TS, True);
  end;
  FA := Px(42);
  FB := Px(32);
  { the room of the title stays that of TITLE_PX: the lines below it do not move }
  HT := Ceil(Px(TITLE_PX, True).LineHeight);
  HA := Ceil(FA.LineHeight);
  HB := Ceil(FB.LineHeight);
  HS := Ceil(FS.LineHeight);
  RowH := HS + P(6);
  if FInfo.HasTrack then
    Block := HT + P(14) + HA + P(8) + HB + P(40) + RowH + P(28) + HS
  else
    Block := HT + P(14) + HA;
  if FTall then Y := FTextRect.Top
  else Y := FTextRect.Top + Math.Max(0, (FTextRect.Bottom - FTextRect.Top - Block) div 2);
  G.Text(Title, X, Y, W, HT + P(6), FT, clText, Al, 0);
  Inc(Y, HT + P(14));
  if not FInfo.HasTrack then
  begin
    G.Text('Nothing is playing', X, Y, W, HA + P(4), FA, clTextDim, Al, 0);
    Exit;
  end;
  G.Text(FInfo.Artist, X, Y, W, HA + P(4), FA, clText, Al, 0);
  Inc(Y, HA + P(8));
  G.Text(FInfo.Album, X, Y, W, HB + P(4), FB, clTextDim, Al, 0);
  Inc(Y, HB + P(40));
  { what the file is }
  G.Text(FInfo.Source, X, Y, W, RowH, FS, clTextDim, Al, 1);
  Inc(Y, RowH + P(28));
  if FInfo.NextText <> '' then
    G.Text('Next: ' + FInfo.NextText, X, Y, W, HS + P(4), FS, clTextDim, Al, 0);
end;

{ the buttons and the pointer go after a few seconds without the mouse, and
  come back when it moves }
procedure TFullScreenForm.IdleTick(Sender: TObject);
var
  Pt: TPoint;
begin
  if not GetCursorPos(Pt) then Exit;
  if (Pt.X <> FLastMouse.X) or (Pt.Y <> FLastMouse.Y) then
  begin
    FLastMouse := Pt;
    FLastMove := GetTickCount64;
    ShowControls(True);
  end
  else if FControlsShown and (GetTickCount64 - FLastMove >= IDLE_HIDE_MS) and (not Seek.Dragging) and
          (Screen.ActiveCustomForm = Self) then
    ShowControls(False);
end;

procedure TFullScreenForm.ShowControls(V: Boolean);
begin
  if V = FControlsShown then Exit;
  FControlsShown := V;
  { the focus must not stay on a button that is hidden }
  if (not V) and (ActiveControl <> nil) and (ActiveControl <> Seek) then ActiveControl := nil;
  BtnPrev.Visible := V;
  BtnPlay.Visible := V;
  BtnNext.Visible := V;
  BtnLeave.Visible := V;
  BtnQuit.Visible := V;
  if V then FFace.Cursor := crDefault else FFace.Cursor := crNone;
  Seek.Cursor := FFace.Cursor;
end;

{ ---- TMiniPlayerForm ---- }

constructor TMiniPlayerForm.CreateView(AOwner: TComponent);
begin
  inherited CreateView(AOwner);
  FormStyle := fsSystemStayOnTop;
  ShowInTaskBar := stAlways;
  FFace.BackRole := crSurface;
  FFace.OnMouseDown := @FaceDown;
  Seek.Hint := 'Position';
  BtnVolume := NewButton(icVolume2, 'Volume', naVolume);
  BtnMain := NewButton(icFit, 'Back to the main window (Esc)', naLeave);
  BtnQuit := NewButton(icClose, 'Close Aulumic', naQuit);
  BtnPrev.IconSize := 15;
  BtnNext.IconSize := 15;
  BtnPlay.IconSize := 15;
  BtnVolume.IconSize := 16;
  BtnMain.IconSize := 13;
  BtnQuit.IconSize := 13;
  { the Tab key as the window reads }
  BtnMain.TabOrder := 0;
  BtnQuit.TabOrder := 1;
  Seek.TabOrder := 2;
  BtnPrev.TabOrder := 3;
  BtnPlay.TabOrder := 4;
  BtnNext.TabOrder := 5;
  BtnVolume.TabOrder := 6;
  ApplySize;
end;

procedure TMiniPlayerForm.ApplySize;
begin
  ClientWidth := S(MINI_W);
  ClientHeight := S(MINI_H);
  Layout;
end;

function TMiniPlayerForm.CoverSide: Integer;
begin
  Result := FCoverRect.Right - FCoverRect.Left;
end;

procedure TMiniPlayerForm.Layout;
var
  W, H, Side, TextL, B, Y: Integer;
begin
  if BtnQuit = nil then Exit;
  W := ClientWidth;
  H := ClientHeight;
  Side := H - 2 * S(10);
  FCoverRect := Bounds(S(10), S(10), Side, Side);
  TextL := FCoverRect.Right + S(12);
  B := S(26);
  BtnQuit.SetBounds(W - S(6) - B, S(6), B, B);
  BtnMain.SetBounds(BtnQuit.Left - B, S(6), B, B);
  Seek.SetBounds(TextL - S(6), S(52), W - S(8) - (TextL - S(6)), S(24));
  B := S(30);
  Y := H - S(6) - B;
  { the three buttons in the middle of the part right of the cover }
  BtnPrev.SetBounds((TextL + W - S(8)) div 2 - (3 * B + 2 * S(4)) div 2, Y, B, B);
  BtnPlay.SetBounds(BtnPrev.Left + B + S(4), Y, B, B);
  BtnNext.SetBounds(BtnPlay.Left + B + S(4), Y, B, B);
  BtnVolume.SetBounds(W - S(8) - B, Y, B, B);
end;

procedure TMiniPlayerForm.Draw(G: TGfx);
var
  F: TGfxFont;
  TextL, W: Integer;
  T: string;
begin
  G.FillRect(0, 0, FFace.Width, FFace.Height, clSurface);
  G.StrokeRect(0.5, 0.5, FFace.Width - 1, FFace.Height - 1, 1, clBorderHi);
  if FCover <> nil then
    G.DrawBitmapCover(FCover, FCoverRect.Left, FCoverRect.Top, CoverSide, CoverSide, S(6))
  else
    DrawAppLogo(G, FCoverRect.Left, FCoverRect.Top, CoverSide, True);
  TextL := FCoverRect.Right + S(12);
  W := BtnMain.Left - S(6) - TextL;
  F := UIFont(14, True);
  if FInfo.HasTrack then T := FInfo.Title else T := AppTitle;
  G.Text(T, TextL, S(7), W, S(22), F, clText, 0, 1);
  F := UIFont(12);
  if not FInfo.HasTrack then T := 'Nothing is playing'
  else if (FInfo.Artist <> '') and (FInfo.Album <> '') then T := FInfo.Artist + ' - ' + FInfo.Album
  else T := FInfo.Artist + FInfo.Album;
  G.Text(T, TextL, S(29), FFace.Width - S(10) - TextL, S(20), F, clTextDim, 0, 1);
  { the time, left of the buttons }
  G.Text(FPosText + ' / ' + FTotalText, TextL, BtnPrev.Top, BtnPrev.Left - S(4) - TextL, BtnPrev.Height,
    UIFont(11.5), clTextDim, 0, 1);
end;

{ the window is dragged by its surface; a double click on the cover goes
  back to the main window }
procedure TMiniPlayerForm.FaceDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  if (ssDouble in Shift) and PtInRect(FCoverRect, Point(X, Y)) then
  begin
    DoAction(naLeave);
    Exit;
  end;
  ReleaseCapture;
  SendMessage(Handle, WM_SYSCOMMAND, SC_DRAGMOVE, 0);
end;

procedure TMiniPlayerForm.SetVolumeDisplay(AVolume: Double; AMuted: Boolean);
begin
  if AMuted then BtnVolume.Icon := icMute
  else if AVolume <= 0.001 then BtnVolume.Icon := icVolume0
  else if AVolume < 0.5 then BtnVolume.Icon := icVolume1
  else BtnVolume.Icon := icVolume2;
end;

end.
