unit AuBanner;

{ ==============================================================================
  AulumicNS - AuBanner
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The "Now Playing" banner at the top of the main window:
    cover  Title                               FLAC        |peak |
           Album (link)                        24 bit/96   |meter|
           Genre                               Stereo      |     |
           Name role • Name role • +2 more     Rate (link) |     |
           Track 1 of 8 • 4:33 / 47:17  [badge] [book] [heart]
  The main menu and Preferences buttons are in the title bar
  (TAuTitleBar.AddButton), not here.
  Everything is painted by this one control (clickable parts are hot
  spots), so the banner never flickers; only the peak meter is an own
  child control (it repaints up to 20 times a second).
  When the banner is made lower (the splitter below it) the fonts shrink
  and the rows disappear one by one. The background is a
  vertical gradient tinted with the main colour of the cover.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, LCLType,
  AuGfx, AuTheme, AuIcons, AuControls, AuExtra, AuAppIcon, uMetaUtils;

type
  TBannerHot = (bhNone, bhCover, bhAlbum, bhArtist, bhMoreArtists,
    bhRate, bhBadge, bhBooklet, bhHeart);
  { the badge has one title; its colour and its mark (a tick or a dot) say whether the samples reach the
    device unchanged }
  TBannerBadge = (bbNone, bbBitPerfect, bbProcessed);
  TBannerPointEvent = procedure(Sender: TObject; ScreenPt: TPoint) of object;
  TBannerArtistEvent = procedure(Sender: TObject; const AName: string) of object;

  { TNowPlayingBanner }

  TNowPlayingBanner = class(TAuControl)
  private
    FMeter: TAuPeakMeter;
    FSpectrum: TAuSpectrumBars;
    FWantSpectrum: Boolean;     // the spectrum in the meter's place (when there is room)
    FSqueezed: Boolean;         // it is wanted, but the window is too narrow: the peak meter is there
    FCover: TGfxBitmap;
    FAmbient: TARGB;
    FPlaying: Boolean;
    FTitle, FAlbum, FGenre, FMeta: string;
    FPeople: TPersonArray;
    FShowRoles: Boolean;
    FCodec, FResolution, FChannels, FRate, FNotice: string;
    FBadge: TBannerBadge;
   FFavorite, FHasBooklet, FShowMeter: Boolean;
    FHot: TBannerHot;
    FHotArtist: Integer;
    FDown: TBannerHot;
    { layout, computed by Layout }
    FRects: array[TBannerHot] of TRect;
    FArtistRects: array of TRect;
    FShownArtists: Integer;
    FOnRate, FOnBadge, FOnMoreArtists, FOnContext: TBannerPointEvent;
    FOnCover, FOnAlbum, FOnHeart, FOnBooklet: TNotifyEvent;
    FOnArtist: TBannerArtistEvent;
    procedure MeterBack(Sender: TObject; G: TGfx);
    procedure SpectrumBack(Sender: TObject; G: TGfx);
    procedure SetWantSpectrum(V: Boolean);
    procedure PaintBackground(G: TGfx; OffX, OffY, W, H: Single);
    function Ratio: Single;
    function InfoColumnW(R: Single; InfoR, TextL: Integer): Integer;
    function MinH: Integer;
    function MaxH: Integer;
    procedure Layout;
    function HotAt(X, Y: Integer; out ArtistIdx: Integer): TBannerHot;
    procedure SetShowMeter(V: Boolean);
    function GradTop: TARGB;
    function GradBottom: TARGB;
    function FontPx(Pt: Single): Single;
    function MoreText: string;
    function RoleFont: TGfxFont;
  protected
    procedure DoPaint(G: TGfx); override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure DpiChanged; override;
    { the cover (the banner keeps its own copy; nil = the logo) }
    procedure SetCover(B: TGfxBitmap);
    { the people of the track, in the order shown: a name is a link, its
      roles follow it smaller and dimmer. When not all fit with their
      roles the line shows the names alone, and "+n more" for the rest. }
    procedure SetPeople(const APeople: TPersonArray);
    procedure SetArtists(const Names: array of string);
    { the people behind "+n more": those the line has no room for }
    function OverflowPeople: TPersonArray;
    { the first of the people shown ('': none) }
    function FirstPerson: string;
    { where the popup of the badge opens (screen), as a click on it gives it }
    function BadgePopupPoint: TPoint;
    procedure Clear;
    procedure Changed;
    { the colour at the top of the banner gradient (the title bar above it) }
    function TopColor: TARGB;
    property Meter: TAuPeakMeter read FMeter;
    { in the meter's place when ShowMeter and ShowSpectrum are on and the
      banner is wide enough; else the peak meter is there }
    property Spectrum: TAuSpectrumBars read FSpectrum;
    property Playing: Boolean read FPlaying write FPlaying;
    property Title: string read FTitle write FTitle;
    property Album: string read FAlbum write FAlbum;
    property Genre: string read FGenre write FGenre;
    property Meta: string read FMeta write FMeta;
    property Codec: string read FCodec write FCodec;
    property Resolution: string read FResolution write FResolution;
    property Channels: string read FChannels write FChannels;
    property RateText: string read FRate write FRate;
    { "Opening..." / "Waiting for drive...": shown in place of the codec }
    property Notice: string read FNotice write FNotice;
    property Badge: TBannerBadge read FBadge write FBadge;
    property Favorite: Boolean read FFavorite write FFavorite;
    property HasBooklet: Boolean read FHasBooklet write FHasBooklet;
    property AmbientColor: TARGB read FAmbient write FAmbient;
    property ShowMeter: Boolean read FShowMeter write SetShowMeter;
    property ShowSpectrum: Boolean read FWantSpectrum write SetWantSpectrum;
    { the spectrum is wanted, but the banner is too narrow for it: the peak
      meter is in its place (the menus say so) }
    property SpectrumSqueezed: Boolean read FSqueezed;
    property OnCover: TNotifyEvent read FOnCover write FOnCover;
    property OnAlbum: TNotifyEvent read FOnAlbum write FOnAlbum;
    property OnArtist: TBannerArtistEvent read FOnArtist write FOnArtist;
    property OnMoreArtists: TBannerPointEvent read FOnMoreArtists write FOnMoreArtists;
    property OnRate: TBannerPointEvent read FOnRate write FOnRate;
    property OnBadge: TBannerPointEvent read FOnBadge write FOnBadge;
    property OnHeart: TNotifyEvent read FOnHeart write FOnHeart;
    property OnBooklet: TNotifyEvent read FOnBooklet write FOnBooklet;
    { a right-click anywhere on the banner }
    property OnContext: TBannerPointEvent read FOnContext write FOnContext;
  end;

const
  BADGE_TITLE = 'Signal path';  // names the popup a click on the badge opens
  BannerDefaultHeight = 200;    // unscaled
  BannerMinHeight = 60;
  BannerMaxHeight = 400;

{ the main colour of a cover for the tint of the banner (the ambient
  colour): the average of about 48 x 48 sampled pixels, colourful pixels
  weighted more than grey, near black or near white ones; 0 = none }
function CoverAmbientColor(B: TGfxBitmap): TARGB;

implementation

function CoverAmbientColor(B: TGfxBitmap): TARGB;
var
  W, H: Integer;
  X, Y, StepX, StepY, Cr, Cg, Cb, Mx, Mn: Integer;
  P: PCardinal;
  C: Cardinal;
  Wt, SW, SR, SG, SB: Double;
begin
  Result := 0;
  if not BitmapSize(B, W, H) then Exit;
  SW := 0;
  SR := 0;
  SG := 0;
  SB := 0;
  begin
    StepX := Max(1, Integer(W) div 48);
    StepY := Max(1, Integer(H) div 48);
    Y := 0;
    while Y < Integer(H) do
    begin
      P := PCardinal(B.Row(Y));      // (a cover has no transparency)
      X := 0;
      while X < Integer(W) do
      begin
        C := P[X];
        Cr := (C shr 16) and $FF;
        Cg := (C shr 8) and $FF;
        Cb := C and $FF;
        Mx := Max(Cr, Max(Cg, Cb));
        Mn := Min(Cr, Min(Cg, Cb));
        Wt := 0.05 + (Mx - Mn) / 255;
        if (Mx < 30) or (Mn > 235) then Wt := Wt * 0.2;
        SW := SW + Wt;
        SR := SR + Wt * Cr;
        SG := SG + Wt * Cg;
        SB := SB + Wt * Cb;
        Inc(X, StepX);
      end;
      Inc(Y, StepY);
    end;
  end;
  if SW <= 0 then Exit;
  Result := TARGB($FF000000 or (Cardinal(Round(SR / SW)) shl 16) or
    (Cardinal(Round(SG / SW)) shl 8) or Cardinal(Round(SB / SW)));
end;

const
  EdgeW = 20;         // margin left / right
  InfoW = 180;        // the source information column (at least; wider when its text needs it)
  TextMinW = 160;     // what the title column keeps at the least
  MeterW = 22;        // the width of the peak meter
  SpectrumW = 124;    // the width of the spectrum in its place: 31 bars of 4 px
  SpectrumMinW = 93;  // 31 bars of 3 px; narrower than this it gives way to the peak meter
  SpectrumTextW = 260; // what the title column keeps beside the spectrum
  RolePt = 10.5;      // the roles behind a name (the names are 12 pt)
  RoleGap = 6;        // between a name and its roles

constructor TNowPlayingBanner.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FocusOnClick := False;
  FShowMeter := True;
  FHot := bhNone;
  FDown := bhNone;
  FHotArtist := -1;
  Height := S(BannerDefaultHeight);
  FMeter := TAuPeakMeter.Create(Self);
  FMeter.Parent := Self;
  FMeter.OnPaintBack := @MeterBack;
  FSpectrum := TAuSpectrumBars.Create(Self);
  FSpectrum.Parent := Self;
  FSpectrum.Visible := False;
  FSpectrum.OnPaintBack := @SpectrumBack;
  Clear;
end;

destructor TNowPlayingBanner.Destroy;
begin
  if FCover <> nil then DisposeBitmap(FCover);
  inherited Destroy;
end;

procedure TNowPlayingBanner.Clear;
begin
  FPlaying := False;
  FTitle := 'Aulumic';
  FAlbum := '';
  FGenre := '';
  FMeta := '';
  FPeople := nil;
  FCodec := '';
  FResolution := '';
  FChannels := '';
  FRate := '';
  FNotice := '';
  FBadge := bbNone;
  FFavorite := False;
  FHasBooklet := False;
  FAmbient := 0;
  SetCover(nil);
  FMeter.Active := False;
  FSpectrum.Active := False;
  Changed;
end;

procedure TNowPlayingBanner.SetCover(B: TGfxBitmap);
begin
  if FCover <> nil then DisposeBitmap(FCover);
  FCover := nil;
  if B <> nil then FCover := CloneBitmap(B);
  Invalidate;
end;

procedure TNowPlayingBanner.SetPeople(const APeople: TPersonArray);
begin
  FPeople := Copy(APeople);
end;

procedure TNowPlayingBanner.SetArtists(const Names: array of string);
var
  I: Integer;
begin
  FPeople := nil;
  for I := 0 to High(Names) do AddPeople(FPeople, Names[I], False);
end;

function TNowPlayingBanner.FirstPerson: string;
begin
  if Length(FPeople) > 0 then Result := FPeople[0].Name else Result := '';
end;

function TNowPlayingBanner.BadgePopupPoint: TPoint;
begin
  Result := ClientToScreen(Point(FRects[bhBadge].Left, FRects[bhBadge].Bottom + S(4)));
end;

function TNowPlayingBanner.OverflowPeople: TPersonArray;
begin
  Result := Copy(FPeople, FShownArtists, Length(FPeople) - FShownArtists);
end;

function TNowPlayingBanner.MoreText: string;
begin
  Result := Format('+%d more', [Length(FPeople) - FShownArtists]);
end;

function TNowPlayingBanner.RoleFont: TGfxFont;
begin
  Result := UIFont(FontPx(RolePt));
end;

procedure TNowPlayingBanner.Changed;
begin
  Layout;
  Invalidate;
  { the meter and the spectrum paint the banner's background themselves: a
    new cover's tint reaches them only when they repaint }
  FMeter.Invalidate;
  FSpectrum.Invalidate;
end;

procedure TNowPlayingBanner.SetWantSpectrum(V: Boolean);
begin
  if V = FWantSpectrum then Exit;
  FWantSpectrum := V;
  Changed;
end;

procedure TNowPlayingBanner.SetShowMeter(V: Boolean);
begin
  if V = FShowMeter then Exit;
  FShowMeter := V;
  Changed;
end;

procedure TNowPlayingBanner.DpiChanged;
begin
  Layout;
  inherited DpiChanged;
end;

procedure TNowPlayingBanner.Resize;
begin
  inherited Resize;
  Layout;
end;

function TNowPlayingBanner.MinH: Integer;
begin
  Result := S(BannerMinHeight);
end;

function TNowPlayingBanner.MaxH: Integer;
begin
  Result := S(BannerDefaultHeight);
end;

{ 0 at the smallest height, 1 at the default height and above }
function TNowPlayingBanner.Ratio: Single;
begin
  if Height <= MinH then Result := 0
  else if Height >= MaxH then Result := 1
  else Result := (Height - MinH) / (MaxH - MinH);
end;

function TNowPlayingBanner.FontPx(Pt: Single): Single;
begin
  { the banner's sizes are in points; the GUI fonts are in pixels at 96 dpi }
  Result := Pt * 4 / 3;
end;

function TNowPlayingBanner.GradTop: TARGB;
begin
  if FAmbient <> 0 then Result := Blend(clSurface, FAmbient, 0.30)
  else Result := Blend(clSurface, clAccent, 0.06);
end;

function TNowPlayingBanner.TopColor: TARGB;
begin
  Result := GradTop;
end;

function TNowPlayingBanner.GradBottom: TARGB;
begin
  Result := clPanel;
end;

procedure TNowPlayingBanner.PaintBackground(G: TGfx; OffX, OffY, W, H: Single);
begin
  { the gradient of the whole banner, seen through a window at OffX, OffY }
  G.FillRectGrad(0, 0, W, H, 0, -OffY - 1, 0, Height - OffY + 1, GradTop, GradBottom);
end;

procedure TNowPlayingBanner.MeterBack(Sender: TObject; G: TGfx);
begin
  PaintBackground(G, FMeter.Left, FMeter.Top, FMeter.Width, FMeter.Height);
end;

{ the banner's gradient behind the bars: they look see-through, and the
  spectrum repaints on its own without the banner }
procedure TNowPlayingBanner.SpectrumBack(Sender: TObject; G: TGfx);
begin
  PaintBackground(G, FSpectrum.Left, FSpectrum.Top, FSpectrum.Width, FSpectrum.Height);
end;

{ The width of the source column - InfoW, or what its widest row needs at
  the text size in use ("DSD to PCM: 705.6 kHz" at Larger), but the title
  column keeps TextMinW. Layout and DoPaint use it alike. }
function TNowPlayingBanner.InfoColumnW(R: Single; InfoR, TextL: Integer): Integer;
var
  F, FB: TGfxFont;
  Room: Integer;

  procedure Fit(const T: string; AFont: TGfxFont);
  begin
    if T <> '' then Result := Math.Max(Result, Ceil(TextWidth(T, AFont)) + S(4));
  end;

begin
  Result := S(InfoW);
  F := UIFont(FontPx(12 - (1 - R) * 3));
  FB := UIFont(FontPx(12 - (1 - R) * 3), True);
  if FNotice <> '' then Fit(FNotice, F) else Fit(FCodec, FB);
  Fit(FResolution, F);
  Fit(FChannels, F);
  Fit(FRate, F);
  Room := InfoR - TextL - S(12) - S(TextMinW);
  if Result > Room then Result := Math.Max(S(InfoW), Room);
end;

procedure TNowPlayingBanner.Layout;
var
  R: Single;
  Step, H, TopY, BotY, CoverSz, InfoL, InfoR, TextL, TextR, X, Y, RowH, W, MoreW, DotW: Integer;
  N, LineH: Integer;
  F, FR: TGfxFont;
  MeterOn, SpecOn: Boolean;
  SpecW: Integer;
  H0: TBannerHot;

  { Lays the people out from TextL and returns how many fit; all but the
    last must leave room for "+n more". X ends behind the last one's dot. }
  function FitPeople(WithRoles: Boolean): Integer;
  var
    K, EW: Integer;
  begin
    Result := 0;
    X := TextL;
    SetLength(FArtistRects, N);
    for K := 0 to N - 1 do
    begin
      EW := Ceil(TextWidth(FPeople[K].Name, F));
      if WithRoles and (FPeople[K].Roles <> '') then
        EW := EW + S(RoleGap) + Ceil(TextWidth(FPeople[K].Roles, FR));
      if (K = N - 1) and (X + EW > TextR) then Break;
      if (K < N - 1) and (X + EW + MoreW > TextR) then Break;
      FArtistRects[K] := Rect(X, Y, X + EW, Y + LineH);
      Inc(Result);
      X := X + EW + DotW;
    end;
  end;

begin
  for H0 := Low(TBannerHot) to High(TBannerHot) do FRects[H0] := Rect(0, 0, 0, 0);
  SetLength(FArtistRects, 0);
  FShownArtists := 0;
  H := Height;
  if (Width <= 0) or (H <= 0) then Exit;
  R := Ratio;
  Step := (MaxH - MinH) div 4;
  TopY := S(20);
  BotY := H - S(10);
  { cover }
  CoverSz := Math.Max(S(24), BotY - TopY);
  X := S(EdgeW);
  FRects[bhCover] := Rect(X, TopY, X + CoverSz, TopY + CoverSz);
  { right part: peak meter and the source column }
  InfoR := Width - S(EdgeW);
  MeterOn := FShowMeter and (H >= MinH + Step div 2);
  TextL := FRects[bhCover].Right + S(20);
  { the spectrum when the title column keeps SpectrumTextW beside it, else
    the thin peak meter }
  { SpectrumW wide, or as much less as the title column needs to keep
    SpectrumTextW, down to SpectrumMinW }
  SpecW := 0;
  if MeterOn and FWantSpectrum then
  begin
    SpecW := InfoR - S(20) - InfoColumnW(R, InfoR - S(SpectrumMinW) - S(20), TextL) - S(12) - TextL - S(SpectrumTextW);
    if SpecW > S(SpectrumW) then SpecW := S(SpectrumW);
    { whole bars, nothing left over }
    if SpecW > 0 then SpecW := FSpectrum.FitWidth(SpecW);
  end;
  SpecOn := MeterOn and FWantSpectrum and (SpecW > 0) and (SpecW >= FSpectrum.FitWidth(S(SpectrumMinW)));
  FSqueezed := MeterOn and FWantSpectrum and not SpecOn;
  FSpectrum.Visible := SpecOn;
  FMeter.Visible := MeterOn and not SpecOn;
  if SpecOn then
  begin
    FSpectrum.SetBounds(InfoR - SpecW, TopY, SpecW, BotY - TopY);
    InfoR := InfoR - SpecW - S(20);
  end
  else if MeterOn then
  begin
    FMeter.SetBounds(InfoR - S(MeterW), TopY, S(MeterW), BotY - TopY);
    InfoR := InfoR - S(MeterW) - S(20);
  end;
  InfoL := InfoR - InfoColumnW(R, InfoR, TextL);
  TextR := InfoL - S(12);
  { source column: codec / res / channels / rate rows, then badge, booklet, heart }
  { the same row height as DoPaint uses for the source column }
  RowH := Math.Max(S(20), Round(UIFont(FontPx(12 - (1 - R) * 3)).LineHeight * 1.45));
  Y := TopY;
  if FRate <> '' then
  begin
    { the rate row (4th) }
    if H >= MinH + Step * 3 then
    begin
      F := UIFont(FontPx(12 - (1 - R) * 3));
      W := Ceil(TextWidth(FRate, F));
      FRects[bhRate] := Rect(InfoR - W, Y + 3 * RowH, InfoR, Y + 4 * RowH);
    end;
  end;
  if FPlaying and (H >= MinH + Step div 2) then
  begin
    X := InfoR;
    FRects[bhHeart] := Rect(X - S(28), BotY - S(28), X, BotY);
    X := X - S(32);
    if FHasBooklet then
    begin
      FRects[bhBooklet] := Rect(X - S(28), BotY - S(28), X, BotY);
      X := X - S(32);
    end;
    if FBadge <> bbNone then
    begin
      F := UIFont(11.5, True);
      W := Ceil(TextWidth(BADGE_TITLE, F)) + S(26);
      FRects[bhBadge] := Rect(X - W, BotY - S(24), X, BotY - S(4));
    end;
  end;
  { text column: title, album, genre, artists, meta }
  Y := TopY;
  F := UIFont(FontPx(16 - (1 - R) * 6), True);
  Inc(Y, Ceil(F.LineHeight) + S(10));
  if FAlbum <> '' then
  begin
    F := UIFont(FontPx(14 - (1 - R) * 4), True);
    if H >= MinH + Step then
    begin
      W := Math.Min(Ceil(TextWidth(FAlbum, F)), TextR - TextL);
      FRects[bhAlbum] := Rect(TextL, Y, TextL + W, Y + Ceil(F.LineHeight));
      Inc(Y, Ceil(F.LineHeight) + S(10));
    end;
  end
  else if H >= MinH + Step then Inc(Y, Ceil(UIFont(FontPx(14 - (1 - R) * 4), True).LineHeight) + S(10));
  if H >= MinH + Step * 2 then
    Inc(Y, Ceil(UIFont(FontPx(12 - (1 - R) * 3)).LineHeight) + S(10));
  { the people line: everyone with their roles when that fits; otherwise the
    names alone, as many as fit, then "+n more" }
  N := Length(FPeople);
  FShowRoles := False;
  if (N > 0) and (H >= MinH + Step * 3) then
  begin
    F := UIFont(FontPx(12));
    FR := RoleFont;
    LineH := Ceil(F.LineHeight);
    DotW := Ceil(TextWidth(' • ', F)) + S(8);
    MoreW := DotW + Ceil(TextWidth(Format('+%d more', [N]), F)) + S(4);
    FShowRoles := FitPeople(True) = N;
    if FShowRoles then FShownArtists := N else FShownArtists := FitPeople(False);
    if FShownArtists = 0 then
    begin
      { at least the first, cut off }
      FArtistRects[0] := Rect(TextL, Y, Math.Max(TextL + S(20), TextR - MoreW), Y + LineH);
      FShownArtists := 1;
      X := FArtistRects[0].Right + DotW;
    end;
    SetLength(FArtistRects, FShownArtists);
    if FShownArtists < N then
      FRects[bhMoreArtists] := Rect(X, Y, X + Ceil(TextWidth(MoreText, F)), Y + LineH);
  end;
end;

function TNowPlayingBanner.HotAt(X, Y: Integer; out ArtistIdx: Integer): TBannerHot;
var
  H: TBannerHot;
  I: Integer;
  P: TPoint;
begin
  ArtistIdx := -1;
  P := Point(X, Y);
  for I := 0 to High(FArtistRects) do
    if PtInRect(FArtistRects[I], P) then
    begin
      ArtistIdx := I;
      Exit(bhArtist);
    end;
  for H := Succ(bhNone) to High(TBannerHot) do
    if (H <> bhArtist) and PtInRect(FRects[H], P) then
    begin
      if (H = bhCover) and not FPlaying then Continue;
      Exit(H);
    end;
  Result := bhNone;
end;

procedure TNowPlayingBanner.DoPaint(G: TGfx);
var
  R: Single;
  Step, H, TopY, BotY, TextL, TextR, InfoL, InfoR, Y, I, RowH: Integer;
  NameW, RoleDY: Integer;
  IsHot: Boolean;
  F, FR: TGfxFont;
  Fg, C: TARGB;
  Rc: TRect;
  T: string;
  Rows: array[0..3] of string;

  procedure HotBack(HB: TBannerHot);
  var
    RR: TRect;
  begin
    RR := FRects[HB];
    if FHot = HB then
      G.FillRound(RR.Left, RR.Top, RR.Right - RR.Left, RR.Bottom - RR.Top, S(6), WithAlpha(clText, 22));
  end;

begin
  PaintBackground(G, 0, 0, Width, Height);
  H := Height;
  R := Ratio;
  Step := (MaxH - MinH) div 4;
  TopY := S(20);
  BotY := H - S(10);
  { cover }
  Rc := FRects[bhCover];
  if FCover <> nil then
  begin
    G.FillRound(Rc.Left + S(2), Rc.Top + S(3), Rc.Right - Rc.Left, Rc.Bottom - Rc.Top, S(8), WithAlpha($FF000000, 60));
    G.DrawBitmapCover(FCover, Rc.Left, Rc.Top, Rc.Right - Rc.Left, Rc.Bottom - Rc.Top, S(8));
  end
  else
    DrawAppLogo(G, Rc.Left, Rc.Top, Rc.Right - Rc.Left, True);
  if FPlaying and (FHot = bhCover) then
    G.StrokeRound(Rc.Left, Rc.Top, Rc.Right - Rc.Left, Rc.Bottom - Rc.Top, S(8), SF(1.5), WithAlpha(clText, 120));
  { columns }
  InfoR := Width - S(EdgeW);
  if FSpectrum.Visible then InfoR := FSpectrum.Left - S(20)
  else if FMeter.Visible then InfoR := FMeter.Left - S(20);
  TextL := FRects[bhCover].Right + S(20);
  InfoL := InfoR - InfoColumnW(R, InfoR, TextL);
  TextR := InfoL - S(12);
  { title }
  Y := TopY;
  F := UIFont(FontPx(16 - (1 - R) * 6), True);
  G.Text(FTitle, TextL, Y, TextR - TextL, Ceil(F.LineHeight) + S(2), F, clText, 0, 0);
  Inc(Y, Ceil(F.LineHeight) + S(10));
  { album }
  if H >= MinH + Step then
  begin
    F := UIFont(FontPx(14 - (1 - R) * 4), True);
    if FAlbum <> '' then
    begin
      if FHot = bhAlbum then Fg := clAccentText else Fg := clText;
      G.Text(FAlbum, TextL, Y, TextR - TextL, Ceil(F.LineHeight) + S(2), F, Fg, 0, 0);
      if FHot = bhAlbum then
        G.FillRect(FRects[bhAlbum].Left, FRects[bhAlbum].Bottom - S(1), FRects[bhAlbum].Right - FRects[bhAlbum].Left, SF(1.2), Fg);
    end;
    Inc(Y, Ceil(F.LineHeight) + S(10));
  end;
  { genre }
  if H >= MinH + Step * 2 then
  begin
    F := UIFont(FontPx(12 - (1 - R) * 3));
    G.Text(FGenre, TextL, Y, TextR - TextL, Ceil(F.LineHeight) + S(2), F, clTextDim, 0, 0);
    Inc(Y, Ceil(F.LineHeight) + S(10));
  end;
  { artists }
  if Length(FArtistRects) > 0 then
  begin
    F := UIFont(FontPx(12));
    FR := RoleFont;
    { the smaller role text stands on the line of the names }
    RoleDY := Round((F.LineHeight - FR.LineHeight) * 0.8);
    for I := 0 to High(FArtistRects) do
    begin
      Rc := FArtistRects[I];
      IsHot := (FHot = bhArtist) and (FHotArtist = I);
      Fg := IfC(IsHot, clAccentText, clText);
      NameW := Math.Min(Rc.Right - Rc.Left, Ceil(TextWidth(FPeople[I].Name, F)));
      G.Text(FPeople[I].Name, Rc.Left, Rc.Top, NameW + S(2), Rc.Bottom - Rc.Top + S(2), F, Fg, 0, 0);
      if IsHot then G.FillRect(Rc.Left, Rc.Bottom - S(1), NameW, SF(1.2), Fg);
      if FShowRoles and (FPeople[I].Roles <> '') then
        G.Text(FPeople[I].Roles, Rc.Left + NameW + S(RoleGap), Rc.Top + RoleDY,
          Rc.Right - Rc.Left - NameW - S(RoleGap) + S(2), Rc.Bottom - Rc.Top + S(2), FR, clTextDim, 0, 0);
      if (I < High(FArtistRects)) or (FShownArtists < Length(FPeople)) then
        G.Text(' • ', Rc.Right + S(2), Rc.Top, S(30), Rc.Bottom - Rc.Top + S(2), F, clTextDim, 0, 0);
    end;
    Rc := FRects[bhMoreArtists];
    if Rc.Right > Rc.Left then
    begin
      Fg := IfC(FHot = bhMoreArtists, clAccentText, clTextDim);
      G.Text(MoreText, Rc.Left, Rc.Top, Rc.Right - Rc.Left + S(4), Rc.Bottom - Rc.Top + S(2), F, Fg, 0, 0);
      if FHot = bhMoreArtists then G.FillRect(Rc.Left, Rc.Bottom - S(1), Rc.Right - Rc.Left, SF(1.2), Fg);
    end;
  end;
  { meta line, at the bottom of the text column }
  if (FMeta <> '') and (H >= MinH + Step div 2) then
  begin
    F := UIFont(FontPx(10 - (1 - R) * 3));
    G.Text(FMeta, TextL, BotY - Ceil(F.LineHeight) - S(2), TextR - TextL, Ceil(F.LineHeight) + S(2), F, clTextDim, 0, 0);
  end;
  { source column }
  F := UIFont(FontPx(12 - (1 - R) * 3));
  RowH := Math.Max(S(20), Round(F.LineHeight * 1.45));
  if FNotice <> '' then Rows[0] := FNotice else Rows[0] := FCodec;
  Rows[1] := '';
  Rows[2] := '';
  Rows[3] := '';
  if H >= MinH + Step then Rows[1] := FResolution;
  if H >= MinH + Step * 2 then Rows[2] := FChannels;
  for I := 0 to 2 do
  begin
    T := Rows[I];
    if T = '' then Continue;
    if (I = 0) and (FNotice = '') then
      G.Text(T, InfoL, TopY + I * RowH, InfoR - InfoL, RowH, UIFont(FontPx(12 - (1 - R) * 3), True), clText, 2, 0)
    else
      G.Text(T, InfoL, TopY + I * RowH, InfoR - InfoL, RowH, F, clTextDim, 2, 0);
  end;
  Rc := FRects[bhRate];
  if Rc.Right > Rc.Left then
  begin
    if FHot = bhRate then Fg := clAccentText else Fg := clTextDim;
    G.Text(FRate, InfoL, Rc.Top, InfoR - InfoL, RowH, F, Fg, 2, 0);
    if FHot = bhRate then G.FillRect(Rc.Left, Rc.Top + Ceil(F.LineHeight) - S(1), Rc.Right - Rc.Left, SF(1.2), Fg);
  end;
  { badge, booklet, heart }
  Rc := FRects[bhBadge];
  if Rc.Right > Rc.Left then
  begin
    if FBadge = bbBitPerfect then C := clGood else C := clWarn;
    G.FillRound(Rc.Left, Rc.Top, Rc.Right - Rc.Left, Rc.Bottom - Rc.Top, (Rc.Bottom - Rc.Top) / 2,
      Blend(GradBottom, C, IfThen(FHot = bhBadge, 0.30, 0.18)));
    { a tick or a dot: the state does not rest on the colour alone }
    if FBadge = bbBitPerfect then DrawIcon(G, icCheck, Rc.Left + S(11), (Rc.Top + Rc.Bottom) / 2, S(11), C)
    else G.FillCircle(Rc.Left + S(11), (Rc.Top + Rc.Bottom) / 2, SF(3.2), C);
    G.Text(BADGE_TITLE, Rc.Left + S(19), Rc.Top, Rc.Right - Rc.Left - S(22), Rc.Bottom - Rc.Top, UIFont(11.5, True), C, 0, 1);
  end;
  Rc := FRects[bhBooklet];
  if Rc.Right > Rc.Left then
  begin
    HotBack(bhBooklet);
    DrawIcon(G, icBook, (Rc.Left + Rc.Right) / 2, (Rc.Top + Rc.Bottom) / 2, S(18), IfC(FHot = bhBooklet, clText, clTextDim));
  end;
  Rc := FRects[bhHeart];
  if Rc.Right > Rc.Left then
  begin
    HotBack(bhHeart);
    if FFavorite then DrawIcon(G, icHeartFill, (Rc.Left + Rc.Right) / 2, (Rc.Top + Rc.Bottom) / 2, S(18), clAccentText)
    else DrawIcon(G, icHeart, (Rc.Left + Rc.Right) / 2, (Rc.Top + Rc.Bottom) / 2, S(18), IfC(FHot = bhHeart, clText, clTextDim));
  end;
end;

procedure TNowPlayingBanner.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  H: TBannerHot;
  A: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  H := HotAt(X, Y, A);
  if (H <> FHot) or (A <> FHotArtist) then
  begin
    FHot := H;
    FHotArtist := A;
    if H = bhNone then Cursor := crDefault else Cursor := crHandPoint;
    Invalidate;
  end;
end;

procedure TNowPlayingBanner.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  A: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button = mbLeft then FDown := HotAt(X, Y, A) else FDown := bhNone;
  if (Button = mbRight) and Assigned(FOnContext) then FOnContext(Self, ClientToScreen(Point(X, Y)));
end;

procedure TNowPlayingBanner.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  H: TBannerHot;
  A: Integer;
  Rc: TRect;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button <> mbLeft then Exit;
  H := HotAt(X, Y, A);
  if (H = bhNone) or (H <> FDown) then
  begin
    FDown := bhNone;
    Exit;
  end;
  FDown := bhNone;
  Rc := FRects[H];
  case H of
    bhCover: if Assigned(FOnCover) then FOnCover(Self);
    bhAlbum: if Assigned(FOnAlbum) then FOnAlbum(Self);
    bhArtist: if Assigned(FOnArtist) and (A >= 0) and (A < Length(FPeople)) then FOnArtist(Self, FPeople[A].Name);
    bhMoreArtists: if Assigned(FOnMoreArtists) then FOnMoreArtists(Self, ClientToScreen(Point(Rc.Left, Rc.Bottom + S(4))));
    bhRate: if Assigned(FOnRate) then FOnRate(Self, ClientToScreen(Point(Rc.Left, Rc.Bottom + S(4))));
    bhBadge: if Assigned(FOnBadge) then FOnBadge(Self, ClientToScreen(Point(Rc.Left, Rc.Bottom + S(4))));
    bhHeart: if Assigned(FOnHeart) then FOnHeart(Self);
    bhBooklet: if Assigned(FOnBooklet) then FOnBooklet(Self);
  end;
end;

procedure TNowPlayingBanner.MouseLeave;
begin
  inherited MouseLeave;
  FHot := bhNone;
  FHotArtist := -1;
  Cursor := crDefault;
  Invalidate;
end;

end.
