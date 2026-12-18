unit AuLists;

{ ==============================================================================
  AulumicNS - AuLists
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  TAuListView - a virtual, owner-drawn multi-column list: resizable /
  sortable columns, multi-selection, horizontal + vertical themed scroll
  bars. It holds no data: it asks the owner through events, so it scales to
  libraries with hundreds of thousands of tracks.
  DrawTileArt - a cover, or a coloured placeholder made from a key, for the
  album tiles and the playlist's group headers.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, ExtCtrls, LCLType, LazUTF8,
  AuGfx, AuAnim, AuTheme, AuIcons, AuControls;

type
  TAuGetCellEvent = procedure(Sender: TObject; Row, Col: Integer; var AText: string) of object;
  { the text of a row that typing its first letters is matched against }
  TAuRowTextEvent = function(Sender: TObject; Row: Integer): string of object;
  TAuDrawCellEvent = procedure(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single;
    var Handled: Boolean) of object;
  TAuRowStyleEvent = procedure(Sender: TObject; Row: Integer; var Bold: Boolean; var Color: TARGB) of object;
  TAuColEvent = procedure(Sender: TObject; Col: Integer) of object;
  TIntegerArray = array of Integer;
  TAuRowPointEvent = procedure(Sender: TObject; Row: Integer; ScreenPt: TPoint) of object;
  { left click on a cell; XInCell = pixels from the left edge of the cell }
  TAuCellClickEvent = procedure(Sender: TObject; Row, Col, XInCell: Integer) of object;

  TAuColumn = record
    Caption: string;
    Width: Integer;      // unscaled px
    MinWidth: Integer;
    Align: Integer;      // 0 left, 1 centre, 2 right
    Flex: Boolean;       // takes the remaining width
    Visible: Boolean;
    Tag: Integer;
  end;

  { TAuListView }

  TAuListView = class(TAuControl)
  private
    FCols: array of TAuColumn;
    FRowCount, FFocusRow, FAnchorRow, FHoverRow, FTop, FScrollX: Integer;
    FHot: TAuHotFade;                  // the hover highlight fading from row to row
    FSel: array of Boolean;
    FSelCount: Integer;
    FRowH: Integer;
    FShowHeader, FMultiSelect: Boolean;
    FVScroll, FHScroll: TAuScrollBar;
    FSortCol: Integer;
    FSortDesc: Boolean;
    { typing the first letters of a row's text goes to that row (letters
      typed within 0.9 s belong together; the text is that of TypeColumn) }
    FTypeText: string;
    FTypeTick: QWord;
    FTypeColumn: Integer;
    FOnTypeText: TAuRowTextEvent;
    FEmptyText: string;
    FResizeCol, FResizeStartX, FResizeStartW, FHoverHeader, FDownRow: Integer;
    { the column right of the dragged edge and its width at the press, where
      that column gives and takes the width (-1: the list's free room does) }
    FResizeNext, FResizeNextW: Integer;
    { the edge was only taken because a finger reaches further than the
      mouse (TOUCH_EDGE_REACH), and whether it was moved: a tap there is a
      click on the column heading }
    FResizeWide, FResizeMoved: Boolean;
    FAutoFit, FFitPending: Boolean;
    FOnHeaderContext: TAuRowPointEvent;
    FDownOnSelected: Boolean;
    FOnGetCell: TAuGetCellEvent;
    FOnDrawCell: TAuDrawCellEvent;
    FOnRowStyle: TAuRowStyleEvent;
    FOnHeaderClick: TAuColEvent;
    FOnActivate: TAuRowEvent;
    FOnSelChange: TNotifyEvent;
    FOnRowContext: TAuRowPointEvent;
    FOnCellClick: TAuCellClickEvent;
    FRowMenu: Boolean;
    FHoverMenu: Integer;            // row (or -2 = header) whose menu button is under the mouse
    FOnColumnsChanged: TNotifyEvent;
    function MenuGutter: Integer;
    function InMenuButton(X: Integer): Boolean;
    procedure SetRowCount(V: Integer);
    procedure ScrollChanged(Sender: TObject);
    function HeaderH: Integer;
    function VisibleRows: Integer;
    function RowAt(Y: Integer): Integer;
    function ColWidthPx(C: Integer; FlexW: Integer): Integer;
    function FlexWidth: Integer;
    function TotalWidth: Integer;
    function ViewW: Integer;
    function ViewH: Integer;
    function ColAt(X: Integer; out Edge: Boolean; AReach: Integer = 0): Integer;
    function NextVisible(C: Integer): Integer;
    function FlexRightOf(C: Integer): Boolean;
    procedure UpdateScrollBars;
    procedure SelectRange(A, B: Integer; Add: Boolean);
    procedure DoSelChange;
    function GetSelected(I: Integer): Boolean;
    procedure SetSelected(I: Integer; V: Boolean);
    procedure MoveFocus(N: Integer; Shift: TShiftState);
    procedure TypeAhead(const Ch: string);
  protected
    procedure DoPaint(G: TGfx); override;
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure DblClick; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure UTF8KeyPress(var UTF8Key: TUTF8Char); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    function PanBy(DX, DY: Integer): Boolean; override;   // touch
  public
    function ScrollOffset: Integer; override;
  protected
    procedure ScaleCached(K: Double); override;
  public
    constructor Create(AOwner: TComponent); override;
    function AddColumn(const ACaption: string; AWidth: Integer; AAlign: Integer = 0; AFlex: Boolean = False): Integer;
    procedure ClearColumns;
    function ColumnCount: Integer;
    function Column(I: Integer): TAuColumn;
    procedure SetColumnWidth(I, W: Integer);
    procedure SetColumnVisible(I: Integer; V: Boolean);
    procedure SetColumnMinWidth(I, W: Integer);
    procedure FitColumns;
    procedure Changed;
    procedure EnsureVisible(Row: Integer);
    procedure ClearSelection;
    procedure SelectAll;
    procedure SelectOnly(Row: Integer);
    { these rows selected and no others, the focus on AFocus; ATopRow is the
      first row shown, or below 0: the focused row is brought into view (a
      list filled again takes back the selection it had) }
    procedure RestoreSelection(const ARows: TIntegerArray; AFocus, ATopRow: Integer);
    function ColumnLeft(C: Integer): Integer;
    function SelectedRows: TIntegerArray;
    property RowCount: Integer read FRowCount write SetRowCount;
    property FocusedRow: Integer read FFocusRow;
    { the first row in view and how many rows fit }
    property TopRow: Integer read FTop;
    function PageRows: Integer;
    property Selected[I: Integer]: Boolean read GetSelected write SetSelected;
    property SelCount: Integer read FSelCount;
    property RowHeight: Integer read FRowH write FRowH;
    property ShowHeader: Boolean read FShowHeader write FShowHeader;
    property MultiSelect: Boolean read FMultiSelect write FMultiSelect;
    property SortColumn: Integer read FSortCol write FSortCol;
    property SortDescending: Boolean read FSortDesc write FSortDesc;
    { the column whose text typing the first letters is matched against
      (OnGetCell gives it; a list that only draws its cells has none) }
    property TypeColumn: Integer read FTypeColumn write FTypeColumn;
    { a list that draws its rows itself (OnDrawCell) says here what a row is
      called; without it OnGetCell's text of TypeColumn is taken }
    property OnTypeText: TAuRowTextEvent read FOnTypeText write FOnTypeText;
    property EmptyText: string read FEmptyText write FEmptyText;
    property OnGetCell: TAuGetCellEvent read FOnGetCell write FOnGetCell;
    property OnDrawCell: TAuDrawCellEvent read FOnDrawCell write FOnDrawCell;
    property OnRowStyle: TAuRowStyleEvent read FOnRowStyle write FOnRowStyle;
    property OnHeaderClick: TAuColEvent read FOnHeaderClick write FOnHeaderClick;
    property OnActivate: TAuRowEvent read FOnActivate write FOnActivate;
    property OnSelChange: TNotifyEvent read FOnSelChange write FOnSelChange;
    property OnRowContext: TAuRowPointEvent read FOnRowContext write FOnRowContext;
    property OnCellClick: TAuCellClickEvent read FOnCellClick write FOnCellClick;
    { a menu button (three dots) on the hovered / selected rows and in the header:
      opens OnRowContext / OnHeaderContext for touch screens and one-button mice }
    property RowMenu: Boolean read FRowMenu write FRowMenu;
    property OnColumnsChanged: TNotifyEvent read FOnColumnsChanged write FOnColumnsChanged;
    property OnHeaderContext: TAuRowPointEvent read FOnHeaderContext write FOnHeaderContext;
    { flex columns refit on every resize (single column lists) }
    property AutoFit: Boolean read FAutoFit write FAutoFit;
    { flex columns are fitted once when the list first gets a size; set to
      False after restoring saved column widths }
    property FitPending: Boolean read FFitPending write FFitPending;
  end;

procedure DrawTileArt(G: TGfx; Bmp: TGfxBitmap; X, Y, W, H, R: Single; const Key: string; Round: Boolean);

implementation

procedure DrawTileArt(G: TGfx; Bmp: TGfxBitmap; X, Y, W, H, R: Single; const Key: string; Round: Boolean);
var
  C1, C2: TARGB;
  St: UINT;
begin
  if Round then R := W / 2;
  if Bmp <> nil then
  begin
    G.DrawBitmapCover(Bmp, X, Y, W, H, R);
    Exit;
  end;
  C1 := HashColor(Key);
  C2 := Blend(C1, HashColor(Key + '#'), 0.5);
  if ThemeIsDark then C2 := Blend(C2, $FF000000, 0.35) else C2 := Blend(C2, $FFFFFFFF, 0.2);
  St := G.Save;
  G.IntersectClipRound(X, Y, W, H, R);
  G.FillRoundGrad(X, Y, W, H, 0, C1, C2, True);
  G.Restore(St);
  if Round then DrawIcon(G, icArtist, X + W / 2, Y + H / 2, W * 0.36, WithAlpha($FFFFFF, $A0))
  else DrawIcon(G, icNote, X + W / 2, Y + H / 2, W * 0.32, WithAlpha($FFFFFF, $90));
end;

{ ==== TAuListView ==== }

constructor TAuListView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FWantKeys := True;
  TabStop := True;
  FFocusRow := -1;
  FAnchorRow := -1;
  FHoverRow := -1;
  FDownRow := -1;
  FResizeCol := -1;
  FHoverHeader := -1;
  FHoverMenu := -1;
  FSortCol := -1;
  FFitPending := True;
  FRowH := S(32);
  FShowHeader := True;
  FMultiSelect := True;
  FVScroll := TAuScrollBar.Create(Self);
  FVScroll.Parent := Self;
  FVScroll.Visible := False;
  FVScroll.OnScroll := @ScrollChanged;
  FHScroll := TAuScrollBar.Create(Self);
  FHScroll.Kind := aoHorizontal;
  FHScroll.Parent := Self;
  FHScroll.Visible := False;
  FHScroll.SmallStep := S(20);
  FHScroll.OnScroll := @ScrollChanged;
end;

function TAuListView.AddColumn(const ACaption: string; AWidth: Integer; AAlign: Integer; AFlex: Boolean): Integer;
begin
  Result := Length(FCols);
  SetLength(FCols, Result + 1);
  FCols[Result].Caption := ACaption;
  FCols[Result].Width := AWidth;
  FCols[Result].MinWidth := 40;
  FCols[Result].Align := AAlign;
  FCols[Result].Flex := AFlex;
  FCols[Result].Visible := True;
  FCols[Result].Tag := Result;
  Changed;
end;

procedure TAuListView.ClearColumns;
begin
  SetLength(FCols, 0);
  Changed;
end;

function TAuListView.ColumnCount: Integer;
begin
  Result := Length(FCols);
end;

function TAuListView.Column(I: Integer): TAuColumn;
begin
  Result := FCols[I];
end;

procedure TAuListView.SetColumnWidth(I, W: Integer);
begin
  if (I < 0) or (I > High(FCols)) then Exit;
  FCols[I].Width := Math.Max(FCols[I].MinWidth, W);
  Changed;
end;

procedure TAuListView.SetColumnVisible(I: Integer; V: Boolean);
begin
  if (I < 0) or (I > High(FCols)) then Exit;
  FCols[I].Visible := V;
  Changed;
end;

function TAuListView.HeaderH: Integer;
begin
  if FShowHeader then Result := S(34) else Result := 0;
end;

function TAuListView.MenuGutter: Integer;
begin
  if FRowMenu and Assigned(FOnRowContext) then Result := S(36) else Result := 0;
end;

function TAuListView.InMenuButton(X: Integer): Boolean;
begin
  Result := (MenuGutter > 0) and (X >= ViewW - S(38)) and (X < ViewW - S(2));
end;

function TAuListView.ViewW: Integer;
begin
  Result := ClientWidth;
  if FVScroll.Visible then Dec(Result, FVScroll.Width);
end;

function TAuListView.ViewH: Integer;
begin
  Result := ClientHeight - HeaderH;
  if FHScroll.Visible then Dec(Result, FHScroll.Height);
end;

function TAuListView.VisibleRows: Integer;
begin
  Result := ViewH div FRowH;
  if Result < 1 then Result := 1;
end;

{ Column model: every column has its own width (like the Explorer details
  view). Dragging an edge resizes only the column left of it; the columns to
  the right move along. "Flex" columns take the free width when the columns
  are fitted: once when the list first gets a size (unless saved widths were
  restored), on "Fit columns to window", and on every resize in AutoFit mode
  (single column lists such as the queue). }
function TAuListView.FlexWidth: Integer;
begin
  Result := 0;
end;

function TAuListView.PageRows: Integer;
begin
  Result := VisibleRows;
end;

function TAuListView.ColWidthPx(C: Integer; FlexW: Integer): Integer;
begin
  if not FCols[C].Visible then Exit(0);
  Result := S(FCols[C].Width);
end;

{ Makes the visible columns exactly fill the list: flex columns take the
  free width; when even their minimum does not fit, the other columns are
  first narrowed proportionally (never below their own minimum). Works in
  96-dpi units. }
procedure TAuListView.FitColumns;
var
  C, Fixed, FixedMin, FlexMin, NFlex, Avail, Room, VW: Integer;
  K: Double;
begin
  Fixed := 0; FixedMin := 0; FlexMin := 0; NFlex := 0;
  for C := 0 to High(FCols) do
    if FCols[C].Visible then
    begin
      if FCols[C].Flex then
      begin
        Inc(NFlex);
        Inc(FlexMin, FCols[C].MinWidth);
      end
      else
      begin
        Inc(Fixed, FCols[C].Width);
        Inc(FixedMin, FCols[C].MinWidth);
      end;
    end;
  if NFlex = 0 then Exit;
  VW := ClientWidth - MenuGutter;
  if FRowCount * FRowH > ClientHeight - HeaderH then Dec(VW, S(12));
  Avail := Trunc((VW - S(16)) / UIScale);    // never a pixel too wide (no needless scroll bar)
  { not enough room: narrow the other columns towards their minimum }
  if (Fixed + FlexMin > Avail) and (Fixed > FixedMin) then
  begin
    Room := Avail - FlexMin - FixedMin;
    if Room < 0 then Room := 0;
    K := Room / (Fixed - FixedMin);
    if K > 1 then K := 1;
    Fixed := 0;
    for C := 0 to High(FCols) do
      if FCols[C].Visible and not FCols[C].Flex then
      begin
        FCols[C].Width := FCols[C].MinWidth + Trunc((FCols[C].Width - FCols[C].MinWidth) * K);
        Inc(Fixed, FCols[C].Width);
      end;
  end;
  for C := 0 to High(FCols) do
    if FCols[C].Visible and FCols[C].Flex then
      FCols[C].Width := Math.Max(FCols[C].MinWidth, (Avail - Fixed) div NFlex);
  { each column is rounded to pixels by itself, so several of them can come
    out a pixel wider than the room: the first flex column gives it back }
  for C := 0 to High(FCols) do
    if FCols[C].Visible and FCols[C].Flex then
    begin
      while (TotalWidth > VW) and (FCols[C].Width > FCols[C].MinWidth) do Dec(FCols[C].Width);
      Break;
    end;
  UpdateScrollBars;
  Invalidate;
end;

procedure TAuListView.SetColumnMinWidth(I, W: Integer);
begin
  if (I >= 0) and (I <= High(FCols)) then FCols[I].MinWidth := W;
end;

function TAuListView.TotalWidth: Integer;
var
  C, FW: Integer;
begin
  FW := FlexWidth;
  Result := S(16) + MenuGutter;
  for C := 0 to High(FCols) do Inc(Result, ColWidthPx(C, FW));
end;

{ Both bars are worked out first; a bar is switched or moved only when that
  changes something, and never to a negative size. A bar switched off and on
  again on the way would make the LCL lay the list out anew at every call:
  in a list whose rows fit only without the bar along the bottom, its
  auto-sizing would never come to rest. }
procedure TAuListView.UpdateScrollBars;
var
  NeedH, NeedV, NeedV0: Boolean;
  SB, AreaH: Integer;
  R: TRect;
begin
  SB := S(12);
  AreaH := ClientHeight - HeaderH;
  NeedV0 := FRowCount * FRowH > AreaH;
  NeedH := TotalWidth > ClientWidth - IfThen(NeedV0, SB, 0);
  NeedV := FRowCount * FRowH > AreaH - IfThen(NeedH, SB, 0);
  if NeedV and not NeedV0 then NeedH := TotalWidth > ClientWidth - SB;
  if FVScroll.Visible <> NeedV then FVScroll.Visible := NeedV;
  if FHScroll.Visible <> NeedH then FHScroll.Visible := NeedH;
  R := Bounds(Math.Max(0, ClientWidth - SB), HeaderH, SB, Math.Max(0, AreaH - IfThen(NeedH, SB, 0)));
  if not EqualRect(FVScroll.BoundsRect, R) then FVScroll.BoundsRect := R;
  R := Bounds(0, Math.Max(0, ClientHeight - SB), Math.Max(0, ClientWidth - IfThen(NeedV, SB, 0)), SB);
  if not EqualRect(FHScroll.BoundsRect, R) then FHScroll.BoundsRect := R;
  FVScroll.SetParams(FRowCount, VisibleRows);
  FHScroll.SetParams(TotalWidth, ViewW);
  FTop := FVScroll.Position;
  FScrollX := FHScroll.Position;
end;

procedure TAuListView.Changed;
begin
  if Length(FSel) <> FRowCount then SetLength(FSel, FRowCount);
  UpdateScrollBars;
  Invalidate;
end;

procedure TAuListView.SetRowCount(V: Integer);
var
  I: Integer;
begin
  if V < 0 then V := 0;
  FRowCount := V;
  SetLength(FSel, V);
  FSelCount := 0;
  for I := 0 to V - 1 do if FSel[I] then Inc(FSelCount);
  if FFocusRow >= V then FFocusRow := V - 1;
  if FAnchorRow >= V then FAnchorRow := V - 1;
  Changed;
end;

function TAuListView.GetSelected(I: Integer): Boolean;
begin
  Result := (I >= 0) and (I < FRowCount) and FSel[I];
end;

procedure TAuListView.SetSelected(I: Integer; V: Boolean);
begin
  if (I < 0) or (I >= FRowCount) or (FSel[I] = V) then Exit;
  FSel[I] := V;
  if V then Inc(FSelCount) else Dec(FSelCount);
  Invalidate;
end;

procedure TAuListView.ClearSelection;
var
  I: Integer;
begin
  for I := 0 to FRowCount - 1 do FSel[I] := False;
  FSelCount := 0;
  Invalidate;
end;

procedure TAuListView.SelectAll;
var
  I: Integer;
begin
  if not FMultiSelect then Exit;
  for I := 0 to FRowCount - 1 do FSel[I] := True;
  FSelCount := FRowCount;
  Invalidate;
  DoSelChange;
end;

procedure TAuListView.SelectOnly(Row: Integer);
begin
  FTypeText := '';              // a row chosen another way ends the text being typed
  ClearSelection;
  if (Row >= 0) and (Row < FRowCount) then
  begin
    FSel[Row] := True;
    FSelCount := 1;
    FFocusRow := Row;
    FAnchorRow := Row;
    EnsureVisible(Row);
  end;
  DoSelChange;
end;

procedure TAuListView.RestoreSelection(const ARows: TIntegerArray; AFocus, ATopRow: Integer);
var
  I: Integer;
begin
  ClearSelection;
  for I := 0 to High(ARows) do
    if (ARows[I] >= 0) and (ARows[I] < FRowCount) and not FSel[ARows[I]] then
    begin
      FSel[ARows[I]] := True;
      Inc(FSelCount);
    end;
  if (AFocus >= 0) and (AFocus < FRowCount) then
  begin
    FFocusRow := AFocus;
    FAnchorRow := AFocus;
  end
  else
  begin
    FFocusRow := -1;
    FAnchorRow := -1;
  end;
  if ATopRow >= 0 then
  begin
    FVScroll.Position := ATopRow;
    FTop := FVScroll.Position;
  end
  else if FFocusRow >= 0 then
    EnsureVisible(FFocusRow);
  Invalidate;
  DoSelChange;
end;

function TAuListView.SelectedRows: TIntegerArray;
var
  I, N: Integer;
begin
  Result := nil;
  SetLength(Result, FSelCount);
  N := 0;
  for I := 0 to FRowCount - 1 do
    if FSel[I] and (N < Length(Result)) then
    begin
      Result[N] := I;
      Inc(N);
    end;
  SetLength(Result, N);
end;

procedure TAuListView.SelectRange(A, B: Integer; Add: Boolean);
var
  I, T: Integer;
begin
  if not Add then
  begin
    for I := 0 to FRowCount - 1 do FSel[I] := False;
    FSelCount := 0;
  end;
  if A > B then begin T := A; A := B; B := T; end;
  if A < 0 then A := 0;
  for I := A to Math.Min(B, FRowCount - 1) do
    if not FSel[I] then
    begin
      FSel[I] := True;
      Inc(FSelCount);
    end;
end;

procedure TAuListView.DoSelChange;
begin
  if Assigned(FOnSelChange) then FOnSelChange(Self);
end;

procedure TAuListView.EnsureVisible(Row: Integer);
begin
  if Row < 0 then Exit;
  if Row < FTop then FVScroll.Position := Row
  else if Row >= FTop + VisibleRows then FVScroll.Position := Row - VisibleRows + 1;
  FTop := FVScroll.Position;
  Invalidate;
end;

procedure TAuListView.ScrollChanged(Sender: TObject);
begin
  FTop := FVScroll.Position;
  FScrollX := FHScroll.Position;
  Invalidate;
end;

procedure TAuListView.Resize;
begin
  inherited Resize;
  if FAutoFit and (ClientWidth > S(60)) then FitColumns
  { a wider window: the flex columns take the free room again (narrowing
    keeps the user's widths and scrolls) }
  else if not FFitPending and (ClientWidth > S(60)) and (TotalWidth < ViewW - S(4)) then FitColumns;
  UpdateScrollBars;
end;

procedure TAuListView.ScaleCached(K: Double);
begin
  FRowH := Math.Max(8, Round(FRowH * K));
end;

function TAuListView.RowAt(Y: Integer): Integer;
begin
  if (Y < HeaderH) or (Y >= HeaderH + ViewH) then Exit(-1);
  Result := FTop + (Y - HeaderH) div FRowH;
  if Result >= FRowCount then Result := -1;
end;

function TAuListView.NextVisible(C: Integer): Integer;
begin
  Result := C + 1;
  while (Result <= High(FCols)) and not FCols[Result].Visible do Inc(Result);
  if Result > High(FCols) then Result := -1;
end;

{ whether a column right of C takes the remaining width }
function TAuListView.FlexRightOf(C: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := C + 1 to High(FCols) do
    if FCols[I].Visible and FCols[I].Flex then Exit(True);
end;

{ The column at X (-1 = none). Edge: X is near enough to the right edge of
  that column to drag it - within AReach pixels, the nearest edge (0 = the
  reach of the mouse). }
function TAuListView.ColAt(X: Integer; out Edge: Boolean; AReach: Integer): Integer;
var
  C, FW, CX, W, D, Best, BestCol, Hit: Integer;
begin
  Edge := False;
  if AReach <= 0 then AReach := S(4);
  FW := FlexWidth;
  CX := S(8) - FScrollX;
  Best := AReach + 1;
  BestCol := -1;
  Hit := -1;
  for C := 0 to High(FCols) do
  begin
    W := ColWidthPx(C, FW);
    if W = 0 then Continue;
    { every right edge can be dragged; in AutoFit lists not the last one,
      which is the edge of the list itself }
    D := Abs(X - (CX + W));
    if (D <= AReach) and (D < Best) and not (FAutoFit and (NextVisible(C) < 0)) then
    begin
      Best := D;
      BestCol := C;
    end;
    if (Hit < 0) and (X >= CX) and (X < CX + W) then Hit := C;
    Inc(CX, W);
  end;
  if BestCol >= 0 then
  begin
    Edge := True;
    Exit(BestCol);
  end;
  Result := Hit;
end;

procedure TAuListView.DoPaint(G: TGfx);
var
  FW, C, X, Y, R, CW, Pad, VW: Integer;
  F, BF, HF: TGfxFont;
  T: string;
  Col, Bg, RowColor: TARGB;
  Handled, Bold, Sel, Foc: Boolean;
  St: UINT;
  Ic: TAuIcon;
begin
  { first fit when the list is shown for the first time - by then the window
    has its final (maybe maximized) size }
  if FFitPending and (ClientWidth > S(60)) then
  begin
    FFitPending := False;
    FitColumns;
  end;
  G.FillRect(0, 0, Width, Height, EffBack);
  FW := FlexWidth;
  VW := ViewW;
  F := UIFont(13);
  BF := UIFont(13, True);
  HF := UIFont(12, True);
  Pad := S(10);
  Foc := Focused;
  { header }
  if FShowHeader then
  begin
    St := G.Save;
    G.IntersectClipRect(0, 0, VW, HeaderH);
    X := S(8) - FScrollX;
    for C := 0 to High(FCols) do
    begin
      CW := ColWidthPx(C, FW);
      if CW = 0 then Continue;
      if C = FHoverHeader then G.FillRound(X + S(2), S(4), CW - S(4), HeaderH - S(8), S(5), clHover);
      if C = FSortCol then Col := clText else Col := clTextDim;
      G.Text(FCols[C].Caption, X + Pad, 0, CW - 2 * Pad - IfThen(C = FSortCol, S(14), 0), HeaderH, HF, Col, FCols[C].Align, 1);
      if C = FSortCol then
      begin
        if FSortDesc then Ic := icChevronDown else Ic := icChevronUp;
        if FCols[C].Align = 2 then DrawIcon(G, Ic, X + S(10), HeaderH / 2, S(11), clAccentText)
        else DrawIcon(G, Ic, X + CW - S(12), HeaderH / 2, S(11), clAccentText);
      end;
      if (C = FHoverHeader) or (C = FResizeCol) then
        G.FillRect(X + CW - 1, S(9), 1, HeaderH - S(18), clBorderHi);
      Inc(X, CW);
    end;
    G.Restore(St);
    if (MenuGutter > 0) and Assigned(FOnHeaderContext) then
    begin
      G.FillRect(VW - S(40), 0, S(40), HeaderH - 1, EffBack);
      if FHoverMenu = -2 then G.FillRound(VW - S(36), S(5), S(30), HeaderH - S(10), S(6), clHover);
      DrawIcon(G, icMore, VW - S(21), HeaderH / 2, S(15), clTextDim);
    end;
    G.FillRect(S(8), HeaderH - 1, VW - S(16), 1, clBorder);
  end;
  { rows }
  St := G.Save;
  G.IntersectClipRect(0, HeaderH, VW, ViewH);
  if (FRowCount = 0) and (FEmptyText <> '') then
    G.Text(FEmptyText, S(20), HeaderH, VW - S(40), ViewH, UIFont(13), clTextFaint, 1, 1, tfWrap);
  HotSet(FHot, FHoverRow, Self);
  Y := HeaderH;
  R := FTop;
  { the wheel's glide: the rows are shifted by what is left of it }
  if (FVScroll.GlideOffset <> 0) and (FRowH > 0) then
  begin
    R := Math.Max(0, FTop + Floor(-FVScroll.GlideOffset / FRowH));
    Y := HeaderH + FVScroll.GlideOffset + (R - FTop) * FRowH;
  end;
  while (R < FRowCount) and (Y < HeaderH + ViewH) do
  begin
    Sel := FSel[R];
    Bg := 0;
    if Sel then
    begin
      if Foc then Bg := clSelection else Bg := clSelectionDim;
    end
    else if HotLevel(FHot, R) > 0 then Bg := Blend(EffBack, clHover, HotLevel(FHot, R));
    if Bg <> 0 then G.FillRound(S(6) - FScrollX, Y + 1, Math.Max(VW, TotalWidth) - S(12), FRowH - 2, S(6), Bg);
    if Foc and KeyboardCues and (R = FFocusRow) then
      G.StrokeRound(S(6) - FScrollX, Y + 1, Math.Max(VW, TotalWidth) - S(12), FRowH - 2, S(6), SF(1.5), clAccent);
    Bold := False;
    RowColor := 0;
    if Assigned(FOnRowStyle) then FOnRowStyle(Self, R, Bold, RowColor);
    X := S(8) - FScrollX;
    for C := 0 to High(FCols) do
    begin
      CW := ColWidthPx(C, FW);
      if CW = 0 then Continue;
      if (X + CW >= 0) and (X < VW) then
      begin
        Handled := False;
        if Assigned(FOnDrawCell) then FOnDrawCell(Self, G, R, C, X, Y, CW, FRowH, Handled);
        if not Handled then
        begin
          T := '';
          if Assigned(FOnGetCell) then FOnGetCell(Self, R, C, T);
          Col := RowColor;
          if Col = 0 then
          begin
            if C = 0 then Col := clText else Col := clTextDim;
            if Sel then Col := clText;
          end;
          if Bold then G.Text(T, X + Pad, Y, CW - 2 * Pad, FRowH, BF, Col, FCols[C].Align, 1)
          else G.Text(T, X + Pad, Y, CW - 2 * Pad, FRowH, F, Col, FCols[C].Align, 1);
        end;
      end;
      Inc(X, CW);
    end;
    if (MenuGutter > 0) and (Sel or (R = FHoverRow)) then
    begin
      if Bg = 0 then Bg := EffBack;
      G.FillRect(VW - S(40), Y + S(3), S(34), FRowH - S(6), Bg);
      if R = FHoverMenu then G.FillRound(VW - S(37), Y + S(4), S(32), FRowH - S(8), S(6), Blend(Bg, clText, 0.12));
      DrawIcon(G, icMore, VW - S(21), Y + FRowH / 2, S(16), clText);
    end;
    Inc(Y, FRowH);
    Inc(R);
  end;
  G.Restore(St);
  if FVScroll.Visible and FHScroll.Visible then
    G.FillRect(ClientWidth - FVScroll.Width, ClientHeight - FHScroll.Height, FVScroll.Width, FHScroll.Height, EffBack);
end;

procedure TAuListView.MoveFocus(N: Integer; Shift: TShiftState);
begin
  if FRowCount = 0 then Exit;
  if N < 0 then N := 0;
  if N >= FRowCount then N := FRowCount - 1;
  FFocusRow := N;
  if (ssShift in Shift) and FMultiSelect and (FAnchorRow >= 0) then
    SelectRange(FAnchorRow, N, ssCtrl in Shift)
  else if not (ssCtrl in Shift) then
  begin
    SelectRange(N, N, False);
    FAnchorRow := N;
  end;
  EnsureVisible(N);
  Invalidate;
  DoSelChange;
end;

procedure TAuListView.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  R, C: Integer;
  Edge: Boolean;
  P: TPoint;
begin
  inherited MouseDown(Button, Shift, X, Y);
  FTypeText := '';
  { the menu buttons }
  if (Button = mbLeft) and InMenuButton(X) then
  begin
    if (Y < HeaderH) and (Y >= 0) then
    begin
      if Assigned(FOnHeaderContext) then FOnHeaderContext(Self, -1, ClientToScreen(Point(ViewW - S(38), HeaderH)));
      Exit;
    end;
    R := RowAt(Y);
    if R >= 0 then
    begin
      if not FSel[R] then
      begin
        SelectRange(R, R, False);
        FAnchorRow := R;
      end;
      FFocusRow := R;
      Invalidate;
      DoSelChange;
      if Assigned(FOnRowContext) then
        FOnRowContext(Self, R, ClientToScreen(Point(ViewW - S(38), HeaderH + (R - FTop + 1) * FRowH)));
      Exit;
    end;
  end;
  if (Y < HeaderH) and (Button = mbRight) then
  begin
    if Assigned(FOnHeaderContext) then FOnHeaderContext(Self, ColAt(X, Edge), ClientToScreen(Point(X, Y)));
    Exit;
  end;
  if (Y < HeaderH) and (Button = mbLeft) then
  begin
    C := ColAt(X, Edge);
    FResizeWide := False;
    FResizeMoved := False;
    if (not Edge) and MouseFromTouch then
    begin
      { a finger takes the edge from further away }
      C := ColAt(X, Edge, S(TOUCH_EDGE_REACH));
      FResizeWide := Edge;
    end;
    if Edge then
    begin
      FResizeCol := C;
      FResizeStartX := X;
      FResizeStartW := ColWidthPx(C, 0);
      { a list that always fills its width, with its elastic column at or
        left of this edge: a wider column would push that elastic column
        narrower and move the columns the wrong way. The column right of
        the edge gives and takes the width instead, so the edge follows
        the pointer. }
      FResizeNext := -1;
      if FAutoFit and not FlexRightOf(C) then
      begin
        FResizeNext := NextVisible(C);
        if FResizeNext >= 0 then FResizeNextW := ColWidthPx(FResizeNext, 0);
      end;
    end;
    Exit;
  end;
  R := RowAt(Y);
  FDownRow := R;
  FDownOnSelected := False;
  if R < 0 then
  begin
    if (Button = mbLeft) and not (ssCtrl in Shift) then
    begin
      ClearSelection;
      DoSelChange;
    end;
    Exit;
  end;
  if Button = mbRight then
  begin
    if not FSel[R] then
    begin
      SelectRange(R, R, False);
      FAnchorRow := R;
    end;
    FFocusRow := R;
    Invalidate;
    DoSelChange;
    P := ClientToScreen(Point(X, Y));
    if Assigned(FOnRowContext) then FOnRowContext(Self, R, P);
    Exit;
  end;
  if Button <> mbLeft then Exit;
  FFocusRow := R;
  if (ssShift in Shift) and FMultiSelect and (FAnchorRow >= 0) then
    SelectRange(FAnchorRow, R, ssCtrl in Shift)
  else if (ssCtrl in Shift) and FMultiSelect then
  begin
    SetSelected(R, not FSel[R]);
    FAnchorRow := R;
  end
  else if FSel[R] and (FSelCount > 1) then
    FDownOnSelected := True        // keep the multi-selection until mouse up (drag later)
  else
  begin
    SelectRange(R, R, False);
    FAnchorRow := R;
  end;
  Invalidate;
  DoSelChange;
  if Assigned(FOnCellClick) and not (ssShift in Shift) and not (ssCtrl in Shift) then
  begin
    C := ColAt(X, Edge);
    if (C >= 0) and not Edge then FOnCellClick(Self, R, C, X - ColumnLeft(C));
  end;
end;

function TAuListView.ColumnLeft(C: Integer): Integer;
var
  I, FW: Integer;
begin
  FW := FlexWidth;
  Result := S(8) - FScrollX;
  for I := 0 to Math.Min(C, Length(FCols)) - 1 do Inc(Result, ColWidthPx(I, FW));
end;

procedure TAuListView.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  C, R: Integer;
  Edge: Boolean;
begin
  inherited MouseUp(Button, Shift, X, Y);
  if FResizeCol >= 0 then
  begin
    FResizeCol := -1;
    Invalidate;
    if FResizeWide and not FResizeMoved then
    begin
      { a tap beside an edge: a click on the column under the finger }
      C := ColAt(X, Edge);
      if (C >= 0) and Assigned(FOnHeaderClick) then FOnHeaderClick(Self, C);
      Exit;
    end;
    if Assigned(FOnColumnsChanged) then FOnColumnsChanged(Self);
    Exit;
  end;
  if (Button = mbLeft) and (Y < HeaderH) and (Y >= 0) then
  begin
    C := ColAt(X, Edge);
    if (C >= 0) and not Edge and Assigned(FOnHeaderClick) then FOnHeaderClick(Self, C);
    Exit;
  end;
  R := RowAt(Y);
  if FDownOnSelected and (R = FDownRow) and (R >= 0) then
  begin
    SelectRange(R, R, False);
    FAnchorRow := R;
    Invalidate;
    DoSelChange;
  end;
  FDownOnSelected := False;
  FDownRow := -1;
end;

procedure TAuListView.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  R, C, W, NW, D: Integer;
  Edge: Boolean;
begin
  inherited MouseMove(Shift, X, Y);
  if FResizeCol < 0 then
  begin
    if not InMenuButton(X) then R := -1
    else if (Y < HeaderH) and (Y >= 0) then R := -2
    else R := RowAt(Y);
    if (R = -2) and not Assigned(FOnHeaderContext) then R := -1;
    if R <> FHoverMenu then
    begin
      FHoverMenu := R;
      Invalidate;
    end;
  end;
  if FResizeCol >= 0 then
  begin
    if Abs(X - FResizeStartX) > S(4) then FResizeMoved := True;
    { a finger that has not moved yet may still be a tap }
    if FResizeWide and not FResizeMoved then Exit;
    { the dragged edge follows the mouse: only the column left of it changes,
      the columns to the right move along with the edge }
    if FResizeNext >= 0 then
    begin
      { as far as both columns keep their least width }
      D := Round((X - FResizeStartX) / UIScale);
      W := Round(FResizeStartW / UIScale);
      NW := Round(FResizeNextW / UIScale);
      D := EnsureRange(D, Math.Min(0, FCols[FResizeCol].MinWidth - W), Math.Max(0, NW - FCols[FResizeNext].MinWidth));
      if not FCols[FResizeCol].Flex then FCols[FResizeCol].Width := W + D;
      FCols[FResizeNext].Width := NW - D;
    end
    else
    begin
      W := Round((FResizeStartW + X - FResizeStartX) / UIScale);
      FCols[FResizeCol].Width := Math.Max(FCols[FResizeCol].MinWidth, W);
    end;
    if FAutoFit then FitColumns;
    UpdateScrollBars;
    Invalidate;
    Exit;
  end;
  if (Y < HeaderH) and (Y >= 0) then
  begin
    C := ColAt(X, Edge);
    if Edge then Cursor := crHSplit else Cursor := crDefault;
    if C <> FHoverHeader then
    begin
      FHoverHeader := C;
      Invalidate;
    end;
    if FHoverRow <> -1 then
    begin
      FHoverRow := -1;
      Invalidate;
    end;
    Exit;
  end;
  Cursor := crDefault;
  if FHoverHeader <> -1 then
  begin
    FHoverHeader := -1;
    Invalidate;
  end;
  R := RowAt(Y);
  if R <> FHoverRow then
  begin
    FHoverRow := R;
    Invalidate;
  end;
end;

procedure TAuListView.MouseLeave;
begin
  inherited MouseLeave;
  FHoverRow := -1;
  FHoverHeader := -1;
  FHoverMenu := -1;
  Invalidate;
end;

procedure TAuListView.DblClick;
var
  P: TPoint;
  R: Integer;
begin
  inherited DblClick;
  P := ScreenToClient(Mouse.CursorPos);
  R := RowAt(P.Y);
  if (R >= 0) and Assigned(FOnActivate) then FOnActivate(Self, R);
end;

procedure TAuListView.KeyDown(var Key: Word; Shift: TShiftState);
var
  P: TPoint;
begin
  inherited KeyDown(Key, Shift);
  if Key = 0 then Exit;
  if Key in [VK_UP, VK_DOWN, VK_PRIOR, VK_NEXT, VK_HOME, VK_END, VK_RETURN, VK_ESCAPE] then FTypeText := '';
  case Key of
    VK_UP: MoveFocus(FFocusRow - 1, Shift);
    VK_DOWN: MoveFocus(FFocusRow + 1, Shift);
    VK_PRIOR: MoveFocus(FFocusRow - VisibleRows + 1, Shift);
    VK_NEXT: MoveFocus(FFocusRow + VisibleRows - 1, Shift);
    VK_HOME: MoveFocus(0, Shift);
    VK_END: MoveFocus(FRowCount - 1, Shift);
    VK_LEFT: FHScroll.Position := FHScroll.Position - S(40);
    VK_RIGHT: FHScroll.Position := FHScroll.Position + S(40);
    VK_SPACE:
      if (ssCtrl in Shift) and (FFocusRow >= 0) then
      begin
        SetSelected(FFocusRow, not FSel[FFocusRow]);
        DoSelChange;
      end
      else
        Exit;
    VK_RETURN: if (FFocusRow >= 0) and Assigned(FOnActivate) then FOnActivate(Self, FFocusRow);
    VK_APPS, VK_F10:
      begin
        if (Key = VK_F10) and not (ssShift in Shift) then Exit;
        if FFocusRow >= 0 then
        begin
          EnsureVisible(FFocusRow);
          P := ClientToScreen(Point(S(40), HeaderH + (FFocusRow - FTop + 1) * FRowH));
          if Assigned(FOnRowContext) then FOnRowContext(Self, FFocusRow, P);
        end;
      end;
  else
    if (ssCtrl in Shift) and (Key = Ord('A')) then SelectAll
    else Exit;
  end;
  Key := 0;
end;

procedure TAuListView.TypeAhead(const Ch: string);
var
  U, T: string;
  I, R, Start: Integer;
begin
  if not (Assigned(FOnTypeText) or Assigned(FOnGetCell)) or (FRowCount = 0) then Exit;
  if GetTickCount64 - FTypeTick > 900 then FTypeText := '';
  FTypeTick := GetTickCount64;
  FTypeText := FTypeText + Ch;
  U := UTF8LowerCase(FTypeText);
  Start := Math.Max(FFocusRow, 0);
  if Length(FTypeText) = Length(Ch) then Start := Start + 1;   // a new search starts after the focus
  for I := 0 to FRowCount - 1 do
  begin
    R := (Start + I) mod FRowCount;
    T := '';
    if Assigned(FOnTypeText) then T := FOnTypeText(Self, R)
    else FOnGetCell(Self, R, FTypeColumn, T);
    if Pos(U, UTF8LowerCase(TrimLeft(T))) = 1 then
    begin
      MoveFocus(R, []);
      Exit;
    end;
  end;
end;

procedure TAuListView.UTF8KeyPress(var UTF8Key: TUTF8Char);
begin
  inherited UTF8KeyPress(UTF8Key);
  { a space only inside a text being typed }
  if (Assigned(FOnTypeText) or Assigned(FOnGetCell)) and (UTF8Key <> '') and (UTF8Key[1] >= ' ') and
     not ((UTF8Key = ' ') and ((FTypeText = '') or (GetTickCount64 - FTypeTick > 900))) then
  begin
    TypeAhead(UTF8Key);
    UTF8Key := '';
  end;
end;

function TAuListView.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  if ssShift in Shift then FHScroll.Position := FHScroll.Position - Sign(WheelDelta) * S(60)
  else FVScroll.WheelRows(-Sign(WheelDelta) * 3, FRowH);   // the picture glides after it (DoPaint)
  FTop := FVScroll.Position;
  FScrollX := FHScroll.Position;
  Invalidate;
  Result := True;
end;

function TAuListView.PanBy(DX, DY: Integer): Boolean;
var
  N: Integer;
begin
  if not FVScroll.Visible then Exit(inherited PanBy(DX, DY));
  N := PanRows(DY, FRowH);
  if N <> 0 then
  begin
    FVScroll.Position := FVScroll.Position + N;
    FTop := FVScroll.Position;
    Invalidate;
  end;
  Result := True;
end;

function TAuListView.ScrollOffset: Integer;
begin
  Result := FTop;
end;

end.
