unit ACMainForm;

{ ==============================================================================
  Aulumic Converter - ACMainForm
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The main window: the list of the files to convert, with the buttons that
  add and remove them, and beside it the column of settings with the Start
  button (TConvertSettingsPane). Files also come from the command line, from a
  text file that lists them (--list=<file>) and by dropping files or folders
  on the window.

  Start makes a TConvertJob of the list; a timer asks it how far it is (the
  State column, the status line) and shows the report when it has ended.
  While it runs the list cannot be changed.

  The window is built in code on the GUI library of Aulumic (no .lfm). Its
  place, the settings and the theme are kept in AulumicConverter.ini beside the program.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, Dialogs, IniFiles, LCLType,
  AuGfx, AuTheme, AuIcons, AuControls, AuMenus, AuLists, AuForms, AuAppIcon, AuFolderPicker,
  ACFileList, ACConvert, ACJobs, ACSettingsPane, ACReport, ACHandOver, ACSourceInfo, ACAlbumRows;

const
  APP_NAME = 'Aulumic Converter';
  INI_NAME = 'AulumicConverter.ini';

type

  { TConverterForm }

  TConverterForm = class(TAuForm)
  private
    FFiles: TConvertList;
    FToolbar, FStatus: TAuPanel;
    FBtnAddFiles, FBtnAddFolder, FBtnRemove, FBtnClear: TAuButton;
    FList: TAuListView;
    FCount, FNote: TAuLabel;
    FBar: TAuProgress;
    FPane: TConvertSettingsPane;
    FJob: TConvertJob;
    FTimer: TAuTimer;
    FClosing: Boolean;
    FNoReport: Boolean;
    FReceiver: TListReceiver;
    FListArea: TAuPanel;
    FInfoLine: TAuLabel;
    FInfos: TSourceInfoStore;
    FInfoTimer: TAuTimer;
    FInfoSeen: Integer;
    FPaneLeft: Boolean;
    FRowMenu: TAuMenu;             // kept until its item has run
    FMenuFile: Integer;            // the file of the row the menu is for (an album: its first)
    FMenuNew: string;              // a new file of that row ('': none yet)
    { the rows of the list: albums and their files (ACAlbumRows) }
    FRows: TAlbumRows;
    FAlbumWas: array of Boolean;   // each album row was selected at the last change
    FFactsSeen: Integer;
    FIconBig, FIconSmall: HICON;
    FLastFolder: string;
    FThemeBtn: Integer;            // the title bar's sun / moon button
    procedure BuildUI;
    procedure ShowThemeButton;
    procedure ThemeLooksChanged(Sender: TObject);
    procedure ToolbarResize(Sender: TObject);
    procedure StatusResize(Sender: TObject);
    procedure ListCell(Sender: TObject; Row, Col: Integer; var AText: string);
    procedure ListDrawCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single; var Handled: Boolean);
    function ListTextWidth(const S: string): Single;
    procedure PaneChanged(Sender: TObject);
    procedure UpdateMainButton;
    procedure SetCount(const AText: string);
    procedure SetNote(const AText: string);
    procedure ListSelChange(Sender: TObject);
    procedure AddFilesClick(Sender: TObject);
    procedure AddFolderClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure FormDropFiles(Sender: TObject; const FileNames: array of string);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure ListChanged(AAdded: Integer; ASay: Boolean);
    procedure StartClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    procedure JobEnded;
    procedure ShowJobState;
    procedure SetToolsEnabled(AOn: Boolean);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure PlacePane(Sender: TObject);
    procedure ThemeClick(Sender: TObject);
    procedure SideClick(Sender: TObject);
    procedure HelpClick(Sender: TObject);
    procedure AboutClick(Sender: TObject);
    procedure InfoTick(Sender: TObject);
    procedure ShowInfoLine;
    procedure ListRowContext(Sender: TObject; Row: Integer; P: TPoint);
    procedure MnOpenSource(Sender: TObject);
    procedure MnOpenNew(Sender: TObject);
    function NewFileOf(AFile: Integer): string;
    procedure RebuildRows(AKeep: Boolean);
    function FileOfRow(ARow: Integer): Integer;
    function Busy: Boolean;
    function TakeHandedOver(const AListFile: string): Boolean;
    procedure TakeCommandLine;
    procedure RestorePlace;
    procedure SavePlace;
    function IniFileName: string;
  protected
    procedure CreateWnd; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    property Files: TConvertList read FFiles;
    property Pane: TConvertSettingsPane read FPane;
    property Job: TConvertJob read FJob;
    { the job's end shows no report window (pictures of the window) }
    property NoReport: Boolean read FNoReport write FNoReport;
    { True when the window can take files from another start now: no job
      runs and no dialog is open }
    function CanTakeFiles: Boolean;
    { as the Start button does it }
    procedure StartJob;
    { the status line's sentence about what Start will make, after the
      settings were set by the program (pictures) }
    procedure UpdateSummary;
    { chooses a row, as a click does (pictures) }
    procedure SelectRow(ARow: Integer);
    { waits, at most AMs, until every file of the list was looked at (pictures) }
    procedure WaitForInfo(AMs: Integer);
    { what the timer does, at once }
    procedure CheckJob;
  end;

var
  ConverterForm: TConverterForm;

{ The theme of the settings file, or of the command line, before the first
  window is made }
procedure ApplyStartTheme;

implementation

uses
  uAppConsts, AuHelp, AuAudioTypes, ACAbout;

const
  SEC_WINDOW = 'Window';
  SEC_UI = 'UI';
  MARGIN = 16;
  TOOLBAR_H = 64;
  STATUS_H = 34;
  BTN_H = 36;
  DEFAULT_W = 1180;
  DEFAULT_H = 680;
  { the list never gets narrower than this; the window holds it and the column }
  LIST_MIN_W = 590;
  INFO_H = 30;
  INFO_MS = 200;
  PANE_W = 300;
  MIN_W = MARGIN + LIST_MIN_W + PANE_W + 16;
  MIN_H = 480;
  TICK_MS = 200;
  COL_NAME = 0;
  COL_FORMAT = 1;
  COL_BITS = 2;
  COL_RATE = 3;
  COL_STATE = 4;
  COL_FOLDER = 5;

function IniPath: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + INI_NAME;
end;

procedure ApplyStartTheme;
var
  Ini: TIniFile;
  Mode, Accent: Integer;
begin
  Mode := Ord(tmDark);
  Accent := 0;
  try
    Ini := TIniFile.Create(IniPath);
    try
      Mode := Ini.ReadInteger(SEC_UI, 'ThemeMode', Ord(tmDark));
      Accent := Ini.ReadInteger(SEC_UI, 'Accent', 0);
    finally
      Ini.Free;
    end;
  except
    // a settings file that cannot be read: the standard look
  end;
  ChooseStartTheme(Application.GetOptionValue('theme'), Application.GetOptionValue('accent'),
    Mode, Accent, Mode, Accent);
  SetTheme(TAuThemeMode(Mode), Accent);
end;

{ The file dialog's filter, from the extensions the decoders know }
function MusicFilter: string;
var
  L: TStringList;
  I: Integer;
  Mask: string;
begin
  Mask := '';
  L := TStringList.Create;
  try
    L.CommaText := FILE_VALID_EXTS;
    for I := 0 to L.Count - 1 do
    begin
      if Mask <> '' then Mask := Mask + ';';
      Mask := Mask + '*' + L[I];
    end;
  finally
    L.Free;
  end;
  Result := 'Music files|' + Mask + '|All files|*.*';
end;

{ TConverterForm }

constructor TConverterForm.Create(AOwner: TComponent);
var
  D: Integer;
begin
  FFiles := TConvertList.Create;
  { built for the scaling of the screen it opens on; RestorePlace moves it }
  D := MonitorDpiAt(Screen.WorkAreaLeft + Screen.WorkAreaWidth div 2,
    Screen.WorkAreaTop + Screen.WorkAreaHeight div 2);
  CurDpi := D;

  CreateNew(AOwner, 0);
  PixelsPerInch := D;
  Caption := APP_NAME;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMinimize, biMaximize];
  KeyPreview := True;
  Constraints.MinWidth := S(MIN_W);
  Constraints.MinHeight := S(MIN_H);

  { the title bar first: it is the topmost control }
  EnableCustomFrame;
  TitleBar.BackRole := crBg;

  BuildUI;
  RestorePlace;

  OnClose := @FormClose;
  OnCloseQuery := @FormCloseQuery;
  AllowDropFiles := True;
  OnDropFiles := @FormDropFiles;
  ActiveControl := FList;
  TakeCommandLine;
  UpdateSummary;
  UpdateMainButton;
  { a window made for a picture is not one to hand files to }
  if not Application.HasOption('shot') then FReceiver := TListReceiver.Create(@TakeHandedOver);
end;

destructor TConverterForm.Destroy;
begin
  RemoveThemeListener(@ThemeLooksChanged);
  if FIconBig <> 0 then DestroyIcon(FIconBig);
  if FIconSmall <> 0 then DestroyIcon(FIconSmall);
  FreeAndNil(FReceiver);
  FreeAndNil(FRowMenu);
  CloseHelpWindow;
  if FInfoTimer <> nil then FInfoTimer.Enabled := False;
  if FTimer <> nil then FTimer.Enabled := False;
  { a job that still runs is cancelled and waited for }
  FreeAndNil(FJob);
  inherited Destroy;
  FInfos.Free;
  FFiles.Free;
end;

procedure TConverterForm.CreateWnd;
begin
  inherited CreateWnd;
  if FIconBig = 0 then FIconBig := AppIconHandle(GetSystemMetrics(SM_CXICON));
  if FIconSmall = 0 then FIconSmall := AppIconHandle(GetSystemMetrics(SM_CXSMICON));
  SendMessage(Handle, WM_SETICON, ICON_BIG, LPARAM(FIconBig));
  SendMessage(Handle, WM_SETICON, ICON_SMALL, LPARAM(FIconSmall));
end;

function TConverterForm.IniFileName: string;
begin
  Result := IniPath;
end;

procedure TConverterForm.BuildUI;

  function NewButton(const ACaption, AHint: string; AIcon: TAuIcon; AClick: TNotifyEvent): TAuButton;
  begin
    Result := TAuButton.Create(Self);
    Result.Parent := FToolbar;
    Result.Caption := ACaption;
    Result.Icon := AIcon;
    Result.Hint := AHint;
    Result.ShowHint := True;
    Result.OnClick := AClick;
  end;

  function NewLabel(AParent: TWinControl; ARole: TAuRole): TAuLabel;
  begin
    Result := TAuLabel.Create(Self);
    Result.Parent := AParent;
    Result.FontSize := 12;
    Result.TextRole := ARole;
  end;

begin
  Color := ToTColor(clBg);

  { the status line (alBottom before the client area) }
  FStatus := TAuPanel.Create(Self);
  FStatus.Parent := Self;
  FStatus.Align := alBottom;
  FStatus.Height := S(STATUS_H);
  FStatus.BackRole := crPanel;
  FStatus.BorderRole := crBorder;
  FStatus.BorderSides := 2;                 // a line along the top
  FStatus.TabStop := False;
  FCount := NewLabel(FStatus, crText);
  FNote := NewLabel(FStatus, crTextDim);
  FBar := TAuProgress.Create(Self);
  FBar.Parent := FStatus;
  FBar.Visible := False;
  FStatus.OnResize := @StatusResize;

  { the buttons }
  FToolbar := TAuPanel.Create(Self);
  FToolbar.Parent := Self;
  FToolbar.Align := alTop;
  FToolbar.Top := TitleBar.Top + TitleBar.Height;
  FToolbar.Height := S(TOOLBAR_H);
  FToolbar.BackRole := crBg;
  FToolbar.BorderSides := 0;
  FToolbar.TabStop := False;
  FBtnAddFiles := NewButton('Add files...', 'Add music files to the list (Insert).', icPlus, @AddFilesClick);
  FBtnAddFiles.Kind := bkPrimary;
  FBtnAddFolder := NewButton('Add folder...', 'Add the music files of a folder and its sub folders.',
    icFolderPlus, @AddFolderClick);
  FBtnRemove := NewButton('Remove', 'Take the selected files off the list (Delete). The files stay where they are.',
    icTrash, @RemoveClick);
  FBtnClear := NewButton('Clear', 'Empty the list. The files stay where they are.', icClose, @ClearClick);
  FToolbar.OnResize := @ToolbarResize;

  { the settings }
  FPane := TConvertSettingsPane.Create(Self);
  FPane.Parent := Self;
  FPane.Align := alRight;
  FPane.Width := S(PANE_W);
  FPane.OnStart := @StartClick;
  FPane.OnCancel := @CancelClick;
  FPane.OnChange := @PaneChanged;
  FThemeBtn := TitleBar.AddButton(icSun, '', @ThemeClick);
  ShowThemeButton;
  AddThemeListener(@ThemeLooksChanged);
  TitleBar.AddButton(icSidebar, 'Move the settings to the other side of the list', @SideClick);
  TitleBar.AddButton(icHelp, 'Help (F1)', @HelpClick);
  TitleBar.AddButton(icInfo, 'About Aulumic Converter', @AboutClick);

  FInfos := TSourceInfoStore.Create;
  FInfoTimer := TAuTimer.Create(Self);
  FInfoTimer.Enabled := False;
  FInfoTimer.Interval := INFO_MS;
  FInfoTimer.OnTimer := @InfoTick;

  FTimer := TAuTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := TICK_MS;
  FTimer.OnTimer := @TimerTick;

  { the files }
  FListArea := TAuPanel.Create(Self);
  FListArea.Parent := Self;
  FListArea.Align := alClient;
  FListArea.BackRole := crBg;
  FListArea.BorderSides := 0;
  FListArea.TabStop := False;
  FListArea.BorderSpacing.Bottom := S(6);
  { more about the file a click chose, under the list }
  FInfoLine := TAuLabel.Create(Self);
  FInfoLine.Parent := FListArea;
  FInfoLine.Align := alBottom;
  FInfoLine.Height := S(INFO_H);
  FInfoLine.FontSize := 12;
  FInfoLine.TextRole := crTextDim;
  FInfoLine.VAlign := 1;
  FList := TAuListView.Create(Self);
  FList.Parent := FListArea;
  FList.Align := alClient;
  FList.MultiSelect := True;
  FList.RowMenu := False;
  FList.AutoFit := True;
  FList.RowHeight := S(30);
  FList.BackRole := crCard;
  { the folder gives way first when the list is narrow }
  FList.AddColumn('Name', 240);
  FList.AddColumn('Format', 64);
  FList.AddColumn('Bit depth', 76);
  FList.AddColumn('Sample rate', 92);
  FList.AddColumn('State', 104);
  FList.AddColumn('Folder', 300, 0, True);
  FList.EmptyText := 'No files yet.' + LineEnding + 'Add files or folders, or drop them here.';
  FList.OnGetCell := @ListCell;
  FList.OnDrawCell := @ListDrawCell;
  FList.OnSelChange := @ListSelChange;
  FList.OnRowContext := @ListRowContext;

  ListChanged(0, False);
  PlacePane(nil);
end;

procedure TConverterForm.ToolbarResize(Sender: TObject);
var
  X: Integer;

  procedure Place(B: TAuButton; AMin, AGap: Integer);
  var
    W: Integer;
  begin
    W := Math.Max(S(AMin), B.PreferredWidth);
    B.SetBounds(X, S((TOOLBAR_H - BTN_H) div 2), W, S(BTN_H));
    Inc(X, W + S(AGap));
  end;

begin
  X := S(MARGIN);
  Place(FBtnAddFiles, 130, 10);
  Place(FBtnAddFolder, 130, 24);
  Place(FBtnRemove, 110, 10);
  Place(FBtnClear, 100, 0);
end;

procedure TConverterForm.StatusResize(Sender: TObject);
var
  BarW, Avail, CW, NoteX: Integer;
begin
  BarW := 0;
  if FBar.Visible then BarW := S(PANE_W - MARGIN * 2);
  { the summary as wide as it is; a note beside it keeps room to be read }
  Avail := Math.Max(0, FStatus.Width - S(MARGIN) * 2 - BarW - S(12));
  CW := Ceil(TextWidth(FCount.Caption, FCount.Font)) + S(4);
  if FNote.Caption <> '' then CW := Math.Min(CW, Avail * 3 div 5)
  else CW := Math.Min(CW, Avail);
  FCount.SetBounds(S(MARGIN), S(6), Math.Max(0, CW), S(22));
  NoteX := S(MARGIN) + CW + S(24);
  FNote.SetBounds(NoteX, S(6), Math.Max(0, FStatus.Width - NoteX - S(MARGIN) - BarW - S(12)), S(22));
  FBar.SetBounds(FStatus.Width - S(MARGIN) - BarW, (FStatus.Height - S(6)) div 2, BarW, S(6));
end;

{ the settings at the right or the left of the list (the button in the title bar) }
procedure TConverterForm.PlacePane(Sender: TObject);
begin
  if FPaneLeft then
  begin
    FPane.Align := alLeft;
    FPane.Left := 0;
    FListArea.BorderSpacing.Left := 0;
    FListArea.BorderSpacing.Right := S(MARGIN);
  end
  else
  begin
    FPane.Align := alRight;
    FPane.Left := ClientWidth - FPane.Width;
    FListArea.BorderSpacing.Left := S(MARGIN);
    FListArea.BorderSpacing.Right := 0;
  end;
  FListArea.Constraints.MinWidth := S(LIST_MIN_W);
end;

{ the sun in the dark theme, the moon in the light one: what a click
  switches to (a theme that follows Windows shows the look it has now) }
procedure TConverterForm.ShowThemeButton;
begin
  if ThemeIsDark then
    TitleBar.SetButton(FThemeBtn, icSun, 'Switch to the light theme')
  else
    TitleBar.SetButton(FThemeBtn, icMoon, 'Switch to the dark theme');
end;

procedure TConverterForm.ThemeLooksChanged(Sender: TObject);
begin
  ShowThemeButton;
end;

procedure TConverterForm.ThemeClick(Sender: TObject);
begin
  if ThemeIsDark then SetTheme(tmLight, AccentIndex)
  else SetTheme(tmDark, AccentIndex);
  ShowThemeButton;
end;

procedure TConverterForm.SideClick(Sender: TObject);
begin
  FPaneLeft := not FPaneLeft;
  PlacePane(nil);
end;

procedure TConverterForm.AboutClick(Sender: TObject);
begin
  ShowConverterAbout(Self);
end;

procedure TConverterForm.HelpClick(Sender: TObject);
begin
  ShowHelpWindow('');
end;

{ more files of the list were looked at: their columns and the line under the list }
procedure TConverterForm.InfoTick(Sender: TObject);
var
  More: Boolean;
begin
  More := False;
  if FInfos.Version <> FInfoSeen then
  begin
    FInfoSeen := FInfos.Version;
    More := True;
  end;
  if FInfos.FactsVersion <> FFactsSeen then
  begin
    FFactsSeen := FInfos.FactsVersion;
    More := True;
  end;
  if More then
  begin
    { album tags and what each file is in a stream decide the album rows }
    RebuildRows(True);
    FList.Invalidate;
    ShowInfoLine;
  end;
  if (FInfos.Pending = 0) and (FInfos.FactsPending = 0) then FInfoTimer.Enabled := False;
end;

function SameRows(const A, B: TAlbumRows): Boolean;
var
  I: Integer;
begin
  Result := Length(A) = Length(B);
  if Result then
    for I := 0 to High(A) do
      if (A[I].IsAlbum <> B[I].IsAlbum) or (A[I].First <> B[I].First) or (A[I].Count <> B[I].Count) or
         (A[I].OneStream <> B[I].OneStream) or (A[I].Settled <> B[I].Settled) or (A[I].Title <> B[I].Title) or
         (A[I].Parent <> B[I].Parent) then Exit(False);
end;

function ToIntegerArray(const A: TIntArray): TIntegerArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

{ The rows of the list from the files and what is known of them so far.
  AKeep: the files that were selected stay selected, the focus stays on its
  file (or album) and the first file in view stays in view. }
procedure TConverterForm.RebuildRows(AKeep: Boolean);
var
  RowFiles: TRowFiles;
  NewRows: TAlbumRows;
  Opt: TConvertOptions;
  Facts: TStreamFacts;
  Info: TSourceInfo;
  Sel: array of Boolean;
  SelFiles, SelRows: TIntArray;
  I, FocusFile, TopFile, Focus, TopRow_: Integer;
  FocusAlbum, TopAlbum: Boolean;

  { the row of a file, or of the album that begins with it }
  function RowFor(AFile: Integer; AAlbum: Boolean): Integer;
  begin
    Result := RowOfFile(FRows, AFile);
    if AAlbum and (Result > 0) and FRows[Result - 1].IsAlbum and (FRows[Result - 1].First = AFile) then Dec(Result);
  end;

begin
  Opt := FPane.Options;
  RowFiles := nil;
  SetLength(RowFiles, FFiles.Count);
  for I := 0 to FFiles.Count - 1 do
  begin
    RowFiles[I].Path := FFiles[I].Path;
    if FInfos.GetFacts(RowFiles[I].Path, Facts) then
    begin
      RowFiles[I].Known := True;
      RowFiles[I].Key := StreamKeyOf(Facts, Opt);
    end;
    if FInfos.Get(RowFiles[I].Path, Info) then RowFiles[I].Album := Info.Album;
  end;
  NewRows := BuildAlbumRows(RowFiles);
  if AKeep and SameRows(FRows, NewRows) then Exit;

  SelFiles := nil;
  FocusFile := -1;
  FocusAlbum := False;
  TopFile := -1;
  TopAlbum := False;
  if AKeep and (Length(FRows) = FList.RowCount) then
  begin
    Sel := nil;
    SetLength(Sel, Length(FRows));
    for I := 0 to High(FRows) do Sel[I] := FList.Selected[I];
    SelFiles := FilesOfRows(FRows, Sel);
    I := FList.FocusedRow;
    if (I >= 0) and (I <= High(FRows)) then
    begin
      FocusFile := FRows[I].First;
      FocusAlbum := FRows[I].IsAlbum;
    end;
    I := FList.TopRow;
    if (I >= 0) and (I <= High(FRows)) then
    begin
      TopFile := FRows[I].First;
      TopAlbum := FRows[I].IsAlbum;
    end;
  end;

  FRows := NewRows;
  FAlbumWas := nil;
  SetLength(FAlbumWas, Length(FRows));
  FList.RowCount := Length(FRows);
  if AKeep then
  begin
    SelRows := RowsOfFiles(FRows, SelFiles);
    for I := 0 to High(SelRows) do
      if FRows[SelRows[I]].IsAlbum then FAlbumWas[SelRows[I]] := True;
    Focus := -1;
    if FocusFile >= 0 then Focus := RowFor(FocusFile, FocusAlbum);
    Top := -1;
    if TopFile >= 0 then Top := RowFor(TopFile, TopAlbum);
    FList.RestoreSelection(ToIntegerArray(SelRows), Focus, Top);
  end
  else
    FList.ClearSelection;
  FList.Changed;
end;

function TConverterForm.FileOfRow(ARow: Integer): Integer;
begin
  Result := -1;
  if (ARow >= 0) and (ARow <= High(FRows)) and not FRows[ARow].IsAlbum then Result := FRows[ARow].First;
end;

{ the line under the list: more about the file or album that was clicked }
procedure TConverterForm.ShowInfoLine;
var
  Row, I, N: Integer;
  Rows: TIntegerArray;
  Info: TSourceInfo;
  Fmts: array of string;
  Infos: array of TSourceInfo;
  Known: array of Boolean;
begin
  Row := -1;
  if FList.SelCount > 0 then
  begin
    Row := FList.FocusedRow;
    if (Row < 0) or (Row > High(FRows)) or not FList.Selected[Row] then
    begin
      Rows := FList.SelectedRows;
      if Length(Rows) > 0 then Row := Rows[0] else Row := -1;
    end;
  end;
  if (Row < 0) or (Row > High(FRows)) then
  begin
    if FFiles.Count > 0 then FInfoLine.Caption := 'Click a file or an album to see more about it.'
    else FInfoLine.Caption := '';
  end
  else if FRows[Row].IsAlbum then
  begin
    N := FRows[Row].Count;
    Fmts := nil;
    Infos := nil;
    Known := nil;
    SetLength(Fmts, N);
    SetLength(Infos, N);
    SetLength(Known, N);
    for I := 0 to N - 1 do
    begin
      Fmts[I] := FFiles[FRows[Row].First + I].Format;
      Known[I] := FInfos.Get(FFiles[FRows[Row].First + I].Path, Infos[I]);
    end;
    FInfoLine.Caption := AlbumDetails(FRows[Row], Fmts, Infos, Known);
  end
  else
  begin
    I := FRows[Row].First;
    if FInfos.Get(FFiles[I].Path, Info) then
      FInfoLine.Caption := ACSourceInfo.DetailsText(FFiles[I].Format, Info)
    else
      FInfoLine.Caption := FFiles[I].Format + ' ...';
  end;
  FInfoLine.Invalidate;
end;

{ a click with the right button chooses the row as one with the left does }
procedure TConverterForm.ListRowContext(Sender: TObject; Row: Integer; P: TPoint);
var
  I: Integer;
  Album: Boolean;
begin
  if (Row < 0) or (Row > High(FRows)) then Exit;
  if not FList.Selected[Row] then
  begin
    FList.SelectOnly(Row);
    ListSelChange(nil);
  end;
  { the folders of the files and of what was made of them }
  Album := FRows[Row].IsAlbum;
  FMenuFile := FRows[Row].First;
  FMenuNew := '';
  for I := FRows[Row].First to FRows[Row].First + FRows[Row].Count - 1 do
    if FMenuNew = '' then FMenuNew := NewFileOf(I);
  FreeAndNil(FRowMenu);
  FRowMenu := TAuMenu.Create;
  FRowMenu.Add('Open folder...', @MnOpenSource, icFolder);
  if Album then FRowMenu.Add('Open folder of the new files...', @MnOpenNew, icFolder).Enabled := FMenuNew <> ''
  else FRowMenu.Add('Open folder of the new file...', @MnOpenNew, icFolder).Enabled := FMenuNew <> '';
  FRowMenu.Popup(P.X, P.Y);
end;

{ the file a job made of this file of the list ('': none yet) }
function TConverterForm.NewFileOf(AFile: Integer): string;
begin
  Result := '';
  if (FJob = nil) or (AFile < 0) or (AFile >= FJob.Count) then Exit;
  with FJob.FileAt(AFile) do
    if State = jsDone then Result := Target;
end;

procedure TConverterForm.MnOpenSource(Sender: TObject);
begin
  if (FMenuFile >= 0) and (FMenuFile < FFiles.Count) then
    ShowFileInFolder(CueRealFile(FFiles[FMenuFile].Path));
end;

procedure TConverterForm.MnOpenNew(Sender: TObject);
begin
  if FMenuNew <> '' then ShowFileInFolder(FMenuNew);
end;

{ a row of the list (an album row or a file's) }
procedure TConverterForm.SelectRow(ARow: Integer);
begin
  if (ARow < 0) or (ARow > High(FRows)) then Exit;
  FList.SelectOnly(ARow);
  ListSelChange(nil);
end;

procedure TConverterForm.WaitForInfo(AMs: Integer);
var
  Until_: QWord;
begin
  Until_ := GetTickCount64 + QWord(AMs);
  while ((FInfos.Pending > 0) or (FInfos.FactsPending > 0)) and (GetTickCount64 < Until_) do Sleep(10);
  InfoTick(nil);
end;

procedure TConverterForm.ListCell(Sender: TObject; Row, Col: Integer; var AText: string);
var
  Info: TSourceInfo;
  F: Integer;
begin
  AText := '';
  if (Row < 0) or (Row > High(FRows)) then Exit;
  F := FRows[Row].First;
  if FRows[Row].IsAlbum then
  begin
    case Col of
      COL_NAME: AText := FRows[Row].Title;
      COL_STATE: AText := AlbumJobState(FJob, FRows[Row]).Text;
      COL_FOLDER: AText := FFiles[F].Folder;
    end;
    Exit;
  end;
  case Col of
    COL_NAME: AText := FFiles[F].Name;
    COL_FORMAT: AText := FFiles[F].Format;
    COL_BITS, COL_RATE:
      if not FInfos.Get(FFiles[F].Path, Info) then AText := '...'
      else if Col = COL_BITS then AText := ACSourceInfo.BitsText(Info)
      else AText := ACSourceInfo.RateText(Info);
    COL_FOLDER: AText := FFiles[F].Folder;
    COL_STATE:
      if (FJob <> nil) and (F < FJob.Count) then
        with FJob.FileAt(F) do
          case State of
            jsWaiting: AText := 'Waiting';
            { how much of the file is written; the check after it is short }
            jsRunning:
              if AgainDB < 0 then AText := Format('Pass 2: %d %%', [Math.Min(100, Round(Progress / CONVERT_SHARE * 100))])
              else AText := Format('%d %%', [Math.Min(100, Round(Progress / CONVERT_SHARE * 100))]);
            jsDone:
              if Res.LoweredDB < 0 then AText := 'Done, lowered'
              else if Res.ClippedSamples > 0 then AText := 'Done, clipped'
              else AText := 'Done';
            jsLeft: AText := 'Left (was there)';
            jsFailed: AText := 'Failed';
            jsCancelled: AText := 'Cancelled';
          end;
  end;
end;

{ An album row: its icon and name over the first four columns, its state with
  a bar while a job writes it. The tracks of an album are indented under it.
  The Folder column shows the end of a path: the start is the same for most
  files, the end names the album. }
procedure TConverterForm.ListDrawCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single;
  var Handled: Boolean);
var
  Pad, Indent: Integer;
  C, Dim: TARGB;
  T, Count_: string;
  Span, TW, BX, BW: Single;
  Bold: TGfxFont;
  St: TAlbumJobState;
  Sel: Boolean;
begin
  if (Row < 0) or (Row > High(FRows)) then Exit;
  Pad := S(10);
  Sel := FList.Selected[Row];
  Dim := clTextDim;
  if Sel then Dim := clText;
  if FRows[Row].IsAlbum then
  begin
    Handled := True;
    case Col of
      COL_NAME:
        begin
          Span := FList.ColumnLeft(COL_STATE) - FList.ColumnLeft(COL_NAME) - 2 * Pad;
          DrawIcon(G, icAlbum, X + Pad + S(8), Y + H / 2, S(16), Dim);
          Indent := S(26);
          Bold := UIFont(13, True);
          T := FRows[Row].Title;
          Count_ := AlbumCountText(FRows[Row]);
          St := AlbumJobState(FJob, FRows[Row]);
          if St.AgainDB < 0 then Count_ := Count_ + ', ' + AgainText;
          TW := TextWidth(T, Bold);
          { the name gives way to the number of tracks, never the other way round }
          if TW > Span - Indent - TextWidth(Count_, UIFont(12)) - S(14) then
            TW := Math.Max(S(40), Span - Indent - TextWidth(Count_, UIFont(12)) - S(14));
          G.Text(T, X + Pad + Indent, Y, TW, H, Bold, clText, 0, 1);
          G.Text(Count_, X + Pad + Indent + TW + S(14), Y, Math.Max(0, Span - Indent - TW - S(14)), H, UIFont(12),
            Dim, 0, 1);
        end;
      COL_STATE:
        begin
          St := AlbumJobState(FJob, FRows[Row]);
          if St.Bar then
          begin
            G.Text(St.Text, X + Pad, Y, S(40), H, UIFont(13), Dim, 0, 1);
            BX := X + Pad + S(42);
            BW := W - 2 * Pad - S(42);
            if BW > S(8) then
            begin
              G.FillRound(BX, Y + H / 2 - S(2), BW, S(4), S(2), clBorder);
              if St.Fraction > 0 then
                G.FillRound(BX, Y + H / 2 - S(2), Math.Max(S(4), BW * St.Fraction), S(4), S(2), clAccent);
            end;
          end
          else
            G.Text(St.Text, X + Pad, Y, W - 2 * Pad, H, UIFont(13), Dim, 0, 1);
        end;
      COL_FOLDER:
        G.Text(PathTail(FFiles[FRows[Row].First].Folder, W - 2 * Pad, @ListTextWidth), X + Pad, Y, W - 2 * Pad, H,
          UIFont(13), Dim, 0, 1);
    end;
    { Format, Bit depth and Sample rate are under the name }
    Exit;
  end;
  case Col of
    COL_NAME:
      begin
        Handled := True;
        Indent := 0;
        if FRows[Row].Parent >= 0 then Indent := S(26);
        G.Text(FFiles[FRows[Row].First].Name, X + Pad + Indent, Y, W - 2 * Pad - Indent, H, UIFont(13), clText, 0, 1);
      end;
    COL_FOLDER:
      begin
        Handled := True;
        if Sel then C := clText else C := clTextDim;
        G.Text(PathTail(FFiles[FRows[Row].First].Folder, W - 2 * Pad, @ListTextWidth), X + Pad, Y, W - 2 * Pad, H,
          UIFont(13), C, 0, 1);
      end;
  end;
end;

function TConverterForm.ListTextWidth(const S: string): Single;
begin
  Result := TextWidth(S, UIFont(13));
end;

procedure TConverterForm.PaneChanged(Sender: TObject);
begin
  { a setting decides which albums are one stream }
  if not Busy then RebuildRows(True);
  UpdateSummary;
end;

{ The status line says what Start will make of the list }
procedure TConverterForm.UpdateSummary;
var
  Paths: array of string;
  I: Integer;
begin
  if Busy then Exit;
  Paths := nil;
  SetLength(Paths, FFiles.Count);
  for I := 0 to FFiles.Count - 1 do Paths[I] := FFiles[I].Path;
  SetCount(FPane.Summary(Paths));
end;

{ One main button at a time: Add files while the list is empty, Start once
  it holds files }
procedure TConverterForm.UpdateMainButton;
var
  HasFiles: Boolean;
begin
  HasFiles := FFiles.Count > 0;
  if HasFiles then FBtnAddFiles.Kind := bkNormal else FBtnAddFiles.Kind := bkPrimary;
  if not FPane.Running then
    if HasFiles then FPane.StartButton.Kind := bkPrimary else FPane.StartButton.Kind := bkNormal;
  FBtnAddFiles.Invalidate;
  FPane.StartButton.Invalidate;
end;

procedure TConverterForm.SetCount(const AText: string);
begin
  FCount.Caption := AText;
  FCount.Hint := AText;
  FCount.ShowHint := AText <> '';
  StatusResize(nil);
end;

procedure TConverterForm.SetNote(const AText: string);
begin
  FNote.Caption := AText;
  StatusResize(nil);
end;

procedure TConverterForm.ListSelChange(Sender: TObject);
var
  Sel: array of Boolean;
  I: Integer;
begin
  { an album row chosen takes its tracks along }
  if (Length(FRows) = FList.RowCount) and (Length(FAlbumWas) = Length(FRows)) then
  begin
    Sel := nil;
    SetLength(Sel, Length(FRows));
    for I := 0 to High(FRows) do Sel[I] := FList.Selected[I];
    SyncAlbumSelection(FRows, Sel, FAlbumWas);
    for I := 0 to High(FRows) do
      if FList.Selected[I] <> Sel[I] then FList.Selected[I] := Sel[I];
  end;
  FBtnRemove.Enabled := (FList.SelCount > 0) and not Busy;
  ShowInfoLine;
end;

{ After the list's content changed. ASay: tell in the status line what an
  action of the person added. }
procedure TConverterForm.ListChanged(AAdded: Integer; ASay: Boolean);
var
  S_: string;
  I: Integer;
begin
  { the states of a job that has ended belong to the list it was made of }
  if (FJob <> nil) and not Busy then FreeAndNil(FJob);
  FRows := nil;
  RebuildRows(False);
  { what was added shows in the list and in the summary; what was not, here }
  S_ := '';
  if ASay and (AAdded >= 0) then
  begin
    if FFiles.Skipped = 1 then S_ := '1 file left out: it isn''t there or is no music file.'
    else if FFiles.Skipped > 1 then
      S_ := Format('%d files left out: they aren''t there or are no music files.', [FFiles.Skipped]);
  end;
  SetNote(S_);
  UpdateSummary;
  UpdateMainButton;
  FFiles.ResetSkipped;
  FBtnRemove.Enabled := FList.SelCount > 0;
  FBtnClear.Enabled := FFiles.Count > 0;
  { what the files are is read in the background }
  for I := 0 to FFiles.Count - 1 do FInfos.Want(FFiles[I].Path);
  if (FInfos.Pending > 0) or (FInfos.FactsPending > 0) then FInfoTimer.Enabled := True;
  ShowInfoLine;
end;

function TConverterForm.CanTakeFiles: Boolean;
begin
  Result := (not Busy) and (not FClosing) and (Application.ModalLevel = 0) and FBtnAddFiles.Enabled;
end;

{ A list another start was given (ACHandOver): its files go into this
  window's list and the window comes to the front. False while a job runs or
  a dialog is open: that start then opens a window of its own. }
function TConverterForm.TakeHandedOver(const AListFile: string): Boolean;
var
  N: Integer;
begin
  Result := False;
  if not CanTakeFiles then Exit;
  N := FFiles.AddListFile(AListFile);
  if N < 0 then Exit;
  if IsHandedOverList(AListFile) then SysUtils.DeleteFile(AListFile);
  ListChanged(N, True);
  if FList.RowCount > 0 then FList.EnsureVisible(FList.RowCount - 1);
  if HandleAllocated then
  begin
    if IsIconic(Handle) then ShowWindow(Handle, SW_RESTORE);
    SetForegroundWindow(Handle);
  end;
  Result := True;
end;

function TConverterForm.Busy: Boolean;
begin
  Result := (FJob <> nil) and not FJob.Finished;
end;

procedure TConverterForm.SetToolsEnabled(AOn: Boolean);
begin
  FBtnAddFiles.Enabled := AOn;
  FBtnAddFolder.Enabled := AOn;
  FBtnRemove.Enabled := AOn and (FList.SelCount > 0);
  FBtnClear.Enabled := AOn and (FFiles.Count > 0);
  AllowDropFiles := AOn;
end;

procedure TConverterForm.StartClick(Sender: TObject);
var
  Settings: TJobSettings;
  Why: string;
  Paths: array of string;
  I: Integer;
begin
  if Busy then Exit;
  if FFiles.Count = 0 then
  begin
    SetNote('Add files first.');
    Exit;
  end;
  if not FPane.JobSettings(Settings, Why) then
  begin
    { the one thing that can be missing is the folder: ask for it now }
    if not FPane.ChooseFolder then
    begin
      SetNote(Why);
      Exit;
    end;
    if not FPane.JobSettings(Settings, Why) then Exit;
  end;
  FreeAndNil(FJob);
  Paths := nil;
  SetLength(Paths, FFiles.Count);
  for I := 0 to FFiles.Count - 1 do Paths[I] := FFiles[I].Path;
  FJob := TConvertJob.Create(Paths, Settings);
  FPane.Running := True;
  SetToolsEnabled(False);
  FBar.Position := 0;
  FBar.Visible := True;
  StatusResize(nil);
  FJob.Start;
  ShowJobState;
  FTimer.Enabled := True;
end;

procedure TConverterForm.StartJob;
begin
  StartClick(nil);
end;

procedure TConverterForm.CheckJob;
begin
  TimerTick(nil);
end;

procedure TConverterForm.CancelClick(Sender: TObject);
begin
  if not Busy then Exit;
  FJob.Cancel;
  SetNote('Stopping...');
end;

procedure TConverterForm.TimerTick(Sender: TObject);
begin
  if FJob = nil then
  begin
    FTimer.Enabled := False;
    Exit;
  end;
  ShowJobState;
  if FJob.Finished then JobEnded;
end;

procedure TConverterForm.ShowJobState;
var
  C: TJobCounts;
  P, Sec, Left_, AgainDB: Double;
  Ended, AgainAlbums, AgainFiles: Integer;
  T: string;
begin
  if FJob = nil then Exit;
  C := FJob.Counts;
  P := FJob.Progress;
  FBar.Position := P;
  FList.Invalidate;
  Ended := C.Done + C.Left + C.Failed + C.Cancelled;
  SetCount(Format('%d of %d files', [Ended, C.Total]));
  if FJob.Cancelled then T := 'Stopping...'
  else
  begin
    { an album as one stream is written track by track on one core }
    T := CoresText(FJob.BusyWorkers, FJob.ThreadCount);
    FJob.AgainRunning(AgainAlbums, AgainFiles, AgainDB);
    if AgainAlbums + AgainFiles > 0 then T := T + ', ' + AgainStatusText(AgainAlbums, AgainFiles, AgainDB);
    if C.Failed = 1 then T := T + ', 1 failed'
    else if C.Failed > 1 then T := T + Format(', %d failed', [C.Failed]);
    Sec := FJob.Seconds;
    { a guess only once enough is done to go by }
    if (P >= 0.05) and (Sec >= 5) then
    begin
      Left_ := Sec * (1 - P) / P;
      if Left_ >= 90 then T := T + Format(', about %d min left', [Round(Left_ / 60)])
      else T := T + Format(', about %d s left', [Math.Max(1, Round(Left_))]);
    end;
  end;
  SetNote(T);
end;

procedure TConverterForm.JobEnded;
var
  L, Made: TStringList;
  I: Integer;
  Sum: string;
begin
  FTimer.Enabled := False;
  FPane.Running := False;
  SetToolsEnabled(True);
  FBar.Visible := False;
  StatusResize(nil);
  FList.Invalidate;
  Sum := FJob.Summary;
  SetNote(Sum);
  UpdateSummary;
  UpdateMainButton;
  if FClosing then
  begin
    Close;
    Exit;
  end;
  if FNoReport then Exit;
  L := TStringList.Create;
  Made := TStringList.Create;
  try
    FJob.Report(L);
    for I := 0 to FJob.Count - 1 do
      if NewFileOf(I) <> '' then Made.Add(NewFileOf(I));
    ShowReport(Self, L, Sum, Made);
  finally
    Made.Free;
    L.Free;
  end;
end;

procedure TConverterForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  if not Busy then Exit;
  CanClose := False;
  if FClosing then Exit;
  if AuMessage('Files are being converted. Stop and close?', amQuestion, abYesNo, 'Close') <> mrYes then Exit;
  FClosing := True;
  FJob.Cancel;
end;

procedure TConverterForm.AddFilesClick(Sender: TObject);
var
  D: TOpenDialog;
  Names: array of string;
  I: Integer;
begin
  if Busy then Exit;
  D := TOpenDialog.Create(Self);
  try
    D.Title := 'Add files';
    D.Filter := MusicFilter;
    D.Options := D.Options + [ofAllowMultiSelect, ofFileMustExist, ofPathMustExist];
    if FLastFolder <> '' then D.InitialDir := FLastFolder;
    if not D.Execute then Exit;
    Names := nil;
    SetLength(Names, D.Files.Count);
    for I := 0 to D.Files.Count - 1 do Names[I] := D.Files[I];
    if Length(Names) > 0 then FLastFolder := ExtractFilePath(Names[0]);
  finally
    D.Free;
  end;
  ListChanged(FFiles.AddPaths(Names), True);
end;

procedure TConverterForm.AddFolderClick(Sender: TObject);
var
  Dir: string;
  N: Integer;
begin
  if Busy then Exit;
  Dir := FLastFolder;
  if not AuPickFolder('Add folder', Dir) then Exit;
  FLastFolder := IncludeTrailingPathDelimiter(Dir);
  Screen.Cursor := crHourGlass;
  try
    N := FFiles.AddPath(Dir);
  finally
    Screen.Cursor := crDefault;
  end;
  ListChanged(N, True);
end;

procedure TConverterForm.RemoveClick(Sender: TObject);
var
  Sel: array of Boolean;
  Gone: TIntArray;
  I, First: Integer;
begin
  if Busy then Exit;
  if Length(FRows) <> FList.RowCount then Exit;
  Sel := nil;
  SetLength(Sel, Length(FRows));
  for I := 0 to High(FRows) do Sel[I] := FList.Selected[I];
  { an album row selected has its tracks selected: they go with it }
  Gone := FilesOfRows(FRows, Sel);
  if Length(Gone) = 0 then Exit;
  First := Gone[0];
  FFiles.Remove(Gone);
  ListChanged(0, False);
  { the file that moved up into the place of the first one removed }
  if FFiles.Count > 0 then SelectRow(RowOfFile(FRows, Math.Min(First, FFiles.Count - 1)));
  FBtnRemove.Enabled := FList.SelCount > 0;
end;

procedure TConverterForm.ClearClick(Sender: TObject);
begin
  if Busy then Exit;
  FFiles.Clear;
  ListChanged(0, False);
  PlacePane(nil);
end;

procedure TConverterForm.FormDropFiles(Sender: TObject; const FileNames: array of string);
var
  N: Integer;
begin
  if Busy then Exit;
  Screen.Cursor := crHourGlass;
  try
    N := FFiles.AddPaths(FileNames);
  finally
    Screen.Cursor := crDefault;
  end;
  ListChanged(N, True);
end;

procedure TConverterForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (ActiveControl = FList) and (Shift = []) and (Key = VK_DELETE) then
  begin
    RemoveClick(nil);
    Key := 0;
  end
  else if (ActiveControl = FList) and (Shift = [ssCtrl]) and (Key = VK_A) then
  begin
    FList.SelectAll;
    FBtnRemove.Enabled := FList.SelCount > 0;
    Key := 0;
  end
  else if (Shift = []) and (Key = VK_F1) then
  begin
    HelpClick(nil);
    Key := 0;
  end
  else if (Shift = []) and (Key = VK_INSERT) then
  begin
    AddFilesClick(nil);
    Key := 0;
  end;
  if Key <> 0 then inherited KeyDown(Key, Shift);
end;

{ Paths on the command line are files or folders; --list=<file> names a text
  file with one path per line, --list-once=<file> one that is deleted after
  reading. }
procedure TConverterForm.TakeCommandLine;
var
  I, N, Listed: Integer;
  P, ListFile: string;
  Any: Boolean;
begin
  N := 0;
  Any := False;
  ListFile := Application.GetOptionValue('list');
  if ListFile <> '' then
  begin
    Any := True;
    Listed := FFiles.AddListFile(ListFile);
    if Listed > 0 then Inc(N, Listed);
  end;
  { a list another program wrote for this start: read and taken away }
  ListFile := ClaimedList;
  if ListFile = '' then ListFile := Application.GetOptionValue('list-once');
  if ListFile <> '' then
  begin
    Any := True;
    Listed := FFiles.AddListFile(ListFile);
    if Listed > 0 then Inc(N, Listed);
    if IsHandedOverList(ListFile) then SysUtils.DeleteFile(ListFile);
  end;
  for I := 1 to ParamCount do
  begin
    P := ParamStr(I);
    if (P = '') or (P[1] = '-') then Continue;
    Any := True;
    Inc(N, FFiles.AddPath(P));
  end;
  if Any then ListChanged(N, True);
end;

procedure TConverterForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  { hidden, not freed: the program frees the window as soon as its message
    loop has ended, while everything the window uses is still there }
  CloseAction := caHide;
  Application.Terminate;
  SavePlace;
end;

{ The window where it was closed, on a screen that is there now; else in the
  middle of the main screen. The size is kept with the scaling it had. }
procedure TConverterForm.RestorePlace;
var
  Ini: TIniFile;
  L, T, W, H, D, I: Integer;
  Max_, Found: Boolean;
  R, A, X: TRect;
begin
  L := 0; T := 0; W := 0; H := 0; D := 0; Max_ := False;
  try
    Ini := TIniFile.Create(IniFileName);
    try
      L := Ini.ReadInteger(SEC_WINDOW, 'Left', 0);
      T := Ini.ReadInteger(SEC_WINDOW, 'Top', 0);
      W := Ini.ReadInteger(SEC_WINDOW, 'Width', 0);
      H := Ini.ReadInteger(SEC_WINDOW, 'Height', 0);
      D := Ini.ReadInteger(SEC_WINDOW, 'SizeDpi', 0);
      Max_ := Ini.ReadBool(SEC_WINDOW, 'Maximized', False);
      FLastFolder := Ini.ReadString(SEC_UI, 'LastFolder', '');
      FPane.LoadFrom(Ini);
      { settings files that kept the side with the conversion settings }
      FPaneLeft := Ini.ReadBool(SEC_UI, 'PaneLeft', Ini.ReadInteger('Convert', 'Side', 0) = 1);
      PlacePane(nil);
    finally
      Ini.Free;
    end;
  except
    W := 0;
  end;
  Position := poDesigned;
  Found := False;
  if (W > 0) and (H > 0) and (D >= 48) and (D <= 960) then
  begin
    W := MulDiv(W, PixelsPerInch, D);
    H := MulDiv(H, PixelsPerInch, D);
    R := Bounds(L, T, W, H);
    { enough of it on one of the screens to take hold of }
    for I := 0 to Screen.MonitorCount - 1 do
    begin
      A := Screen.Monitors[I].WorkareaRect;
      X := Default(TRect);
      if IntersectRect(X, A, R) and (X.Right - X.Left >= S(120)) and (X.Bottom - X.Top >= S(60)) then
      begin
        Found := True;
        Break;
      end;
    end;
  end;
  if not Found then
  begin
    A := Screen.PrimaryMonitor.WorkareaRect;
    W := Math.Min(S(DEFAULT_W), A.Right - A.Left);
    H := Math.Min(S(DEFAULT_H), A.Bottom - A.Top);
    R := Bounds(A.Left + (A.Right - A.Left - W) div 2, A.Top + (A.Bottom - A.Top - H) div 2, W, H);
  end;
  SetBounds(R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top);
  if Max_ then WindowState := wsMaximized;
end;

procedure TConverterForm.SavePlace;
var
  Ini: TIniFile;
begin
  if (not HandleAllocated) or IsIconic(Handle) then Exit;
  try
    Ini := TIniFile.Create(IniFileName);
    try
      if WindowState = wsMaximized then
      begin
        Ini.WriteInteger(SEC_WINDOW, 'Left', RestoredLeft);
        Ini.WriteInteger(SEC_WINDOW, 'Top', RestoredTop);
        Ini.WriteInteger(SEC_WINDOW, 'Width', RestoredWidth);
        Ini.WriteInteger(SEC_WINDOW, 'Height', RestoredHeight);
      end
      else
      begin
        Ini.WriteInteger(SEC_WINDOW, 'Left', Left);
        Ini.WriteInteger(SEC_WINDOW, 'Top', Top);
        Ini.WriteInteger(SEC_WINDOW, 'Width', Width);
        Ini.WriteInteger(SEC_WINDOW, 'Height', Height);
      end;
      Ini.WriteInteger(SEC_WINDOW, 'SizeDpi', PixelsPerInch);
      Ini.WriteBool(SEC_WINDOW, 'Maximized', WindowState = wsMaximized);
      Ini.WriteString(SEC_UI, 'LastFolder', FLastFolder);
      FPane.SaveTo(Ini);
      Ini.WriteBool(SEC_UI, 'PaneLeft', FPaneLeft);
      { the theme as it is now: Aulumic's when it started this window, else
        what the sun / moon button chose }
      Ini.WriteInteger(SEC_UI, 'ThemeMode', Ord(ThemeMode));
      Ini.WriteInteger(SEC_UI, 'Accent', AccentIndex);
      Ini.UpdateFile;
    finally
      Ini.Free;
    end;
  except
    // a folder that cannot be written: the window opens in the middle next time
  end;
end;

end.
