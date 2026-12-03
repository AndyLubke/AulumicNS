unit AuPropertiesForm;

{ ==============================================================================
  AulumicNS - AuPropertiesForm
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Properties dialog (the tag editor; Main menu > Tools > Properties..., Alt+Enter, the library and playlist menus):
    left        the files (a dot marks a changed one, ! one whose tag could
                not be read - it is never saved)
    Tags        Title, Artist, Album Artist, Album, Genre, Year, Track, Disc,
                Composer, Performer, Comment (several lines); the cover with
                Load..., Search the Web and Remove (Ctrl+V pastes an image, an
                image file can be dropped on the window)
    Inspector   the audio format, the file, the play statistics and every tag
  With several files selected a field that differs shows "Varies";
  Title and Track show "Unique" and are set per track. Only the fields the user changes
  are written. Save hands the changed files to the metadata custodian
  (background thread) and closes.
  The dialog is sizable (Layout); it opens at the size it had.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, Dialogs, LCLType, Clipbrd,
  AuGfx, AuTheme, AuIcons, AuControls, AuLists, AuForms, AuTagLoader, uLibraryManager;

{ the editor for the loaded records (AuTagLoader); takes them over }
procedure ShowPropertiesDialog(AOwner: TComponent; var AData: TList; ALibrary: TLibraryManager);
{ the dialog, not shown (screenshot mode); takes AData over }
function CreatePropertiesForm(AOwner: TComponent; var AData: TList; ALibrary: TLibraryManager): TAuForm;
{ screenshot mode: the tab shown (0 Tags, 1 Inspector) }
procedure SelectPropertiesTab(AForm: TAuForm; ATab: Integer);

{ For tests, on a form of CreatePropertiesForm. A field is named by its
  caption ('Title', 'Album artist', 'Work' ...). }
{ these rows of the file list become the selection }
procedure PropertiesSelectRows(AForm: TAuForm; const ARows: array of Integer);
{ what a field shows, its grey hint, and whether it can be edited }
function PropertiesFieldText(AForm: TAuForm; const ACaption: string): string;
function PropertiesFieldHint(AForm: TAuForm; const ACaption: string): string;
function PropertiesFieldEnabled(AForm: TAuForm; const ACaption: string): Boolean;
{ a text typed into a field }
procedure PropertiesTypeField(AForm: TAuForm; const ACaption, AText: string);
{ the record of a file (owned by the form) }
function PropertiesRecord(AForm: TAuForm; AIndex: Integer): PTagEditNodeData;
{ what the Inspector shows for the selection }
function PropertiesInspectorText(AForm: TAuForm): string;

implementation

uses
  AuAudioTypes, Graphics, LCLIntf, DateUtils, ALMetadata, uMetaUtils, uAppConsts, uAppStrings, uOSUtils,
  uMetadataPayloads, uEngineStateManager, uUserStatsManager, uLibraryTypes, AuLog,
  uSettingsManager, AuDialogs, AudioTag, baseTag, tag_id3v2, uMetadataCustodian, AuMenus, uAudioUtils,
  uPlaylistRows, uInspectorSummary;

type
  TTagField = (tfTitle, tfArtist, tfAlbumArtist, tfAlbum, tfGenre, tfYear, tfTrack, tfDisc,
    tfComposer, tfPerformer, tfWork, tfComment);
  TTagFields = set of TTagField;

  { TPropertiesForm }

  TPropertiesForm = class(TAuForm)
  private
    FLibrary: TLibraryManager;
    FItems: TList;                    // PTagEditNodeData
    FList: TAuListView;
    FTabs: TAuTabs;
    { the Tags page scrolls when the window is low }
    FPageTags: TAuScrollBox;
    FTags: TWinControl;               // its content: the fields and the cover column
    FPageInspector: TAuPanel;
    FEdits: array[TTagField] of TAuEdit;   // the comment is the memo
    FCaps: array[TTagField] of TAuLabel;
    FMemo: TAuMemo;
    FCover: TAuCover;
    FCoverInfo, FCoverLbl, FCoverNote, FTagsNote: TAuLabel;
    FBtnLoad, FBtnWeb, FBtnClear, FBtnSave, FBtnCancel, FBtnFolder: TAuButton;
    FRowMenu: TAuMenu;                // the menu of a right-clicked file (kept until its entry ran)
    // shown while a selected file has a damaged tag that is not yet marked
    // for repair
    FBtnRepair: TAuButton;
    // in its place while the one selected file has a repair that can be undone
    FBtnUndo: TAuButton;
    FInsTitle: TAuLabel;
    // a read-only memo like the Comment field
    FInsMemo: TAuMemo;
    FStatus: TAuLabel;
    FMixed: TTagFields;
    // the selection as it was last shown: the fields that said "Varies", the
    // rows and the values of each row (an empty text in such a field stands
    // for them, not for "empty every file")
    FShownMixed: TTagFields;
    FShownRows: TIntegerArray;
    FShownValues: array of TAudioTagValues;
    FUpdating, FCommitting: Boolean;
    FShownCoverLen: SizeInt;
    FShownCoverHash: QWord;
    function Item(I: Integer): PTagEditNodeData;
    procedure FolderClick(Sender: TObject);
    procedure ListContext(Sender: TObject; Row: Integer; ScreenPt: TPoint);
    function FieldEdit(F: TTagField): TAuEdit;
    function FieldText(F: TTagField): string;
    procedure SetFieldText(F: TTagField; const AText: string);
    procedure SyncUIToSelection;
    procedure EditorChange(Sender: TObject);
    procedure MarkRows;
    procedure ShowCoverBytes(const ABytes: TBytes);
    procedure ApplyNewCover(const ABytes: TBytes; const AMime: string);
    function LoadCoverFile(const AFileName: string): Boolean;
    function PasteCover: Boolean;
    function JpegFromBitmap(B: TGfxBitmap; out ABytes: TBytes): Boolean;
    procedure RefreshInspector;
    procedure InspectorSingle(D: PTagEditNodeData);
    procedure InspectorMulti;
    function StatsOf(D: PTagEditNodeData; AInLib: Boolean; const ALib: TTrackInfo): PUserTrackStats;
    procedure InvalidateThumb(const Artist, AlbumArtist, Album, FolderPath: string);
    function ListRowName(Sender: TObject; Row: Integer): string;
    procedure ListDraw(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single; var Handled: Boolean);
    procedure ListSel(Sender: TObject);
    procedure TabChange(Sender: TObject);
    procedure LoadClick(Sender: TObject);
    procedure WebClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure SaveClick(Sender: TObject);
    procedure RepairClick(Sender: TObject);
    procedure UndoClick(Sender: TObject);
    procedure ShowDamageNote(const ASel: TIntegerArray);
    procedure FormDrop(Sender: TObject; const FileNames: array of string);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure Layout;
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure Resize; override;
  public
    constructor CreateProps(AOwner: TComponent; AData: TList; ALibrary: TLibraryManager);
    destructor Destroy; override;
  end;

const
  { the size it opens with the first time (then the size it
    had). With the title bar the height must fit 1920 x 1080 at 150 %,
    which leaves 688; 612 fits
    1280 x 720 at 100 % too. }
  DLG_W = 1000;
  DLG_H = 612;
  MIN_W = 920;                     // the fields keep about 360 px
  MIN_H = 440;
  COMMENT_H = 80;                  // the comment memo at its smallest
  LIST_W = 260;
  FOLDER_BTN_W = 150;              // Open folder, at the left of the bottom row
  PX = LIST_W + 44;                // the right part
  SHORT_FIELD_MIN_W = 65;          // Track, Disc: room for "Unique" / "Varies"
  YEAR_FIELD_MIN_W = 96;           // room for a full date (2026-05-01)
  COVER_W = 204;                  // the cover column (at the right of the Tags page)
  { the Tags page at its smallest: five rows of fields, the Comment with its
    smallest memo, the note under it; a lower page scrolls }
  TAGS_MIN_H = 5 * 66 + 22 + COMMENT_H + 10 + 40;
  MAX_COVER_PX = 1500;
  COVER_PREVIEW_PX = 1024;   // the cover as the dialog decodes it for its preview
  MAX_COVER_BYTES = 15 * BYTES_PER_MB;
  FIELD_CAPTIONS: array[TTagField] of string = ('Title', 'Artist', 'Album artist', 'Album', 'Genre',
    'Year', 'Track', 'Disc', 'Composer', 'Performer', 'Work', 'Comment');
  { the fields in the order of the Tab key (as they are placed) }
  FIELD_TAB_ORDER: array[0..11] of TTagField = (tfTitle, tfArtist, tfAlbumArtist, tfAlbum, tfGenre,
    tfComposer, tfYear, tfTrack, tfDisc, tfWork, tfPerformer, tfComment);
  FIELD_HINTS: array[TTagField] of string = (
    'The title of the track.',
    'The performing artist(s). Separate several with ";".',
    'The artist of the whole album (groups the album in the library). Separate several with ";".',
    'The album.',
    'The genre(s). Separate several with ";".',
    'The year or the date of the recording.',
    'The track number, or the number and the total ("5/12").',
    'The disc number, or the number and the total ("1/2").',
    'The composer(s). Separate several with ";".',
    'The performer(s), e.g. soloists. Separate several with ";".',
    'The work this track is a part of, e.g. a symphony whose movements are tracks.',
    'A comment (several lines).');

{$PUSH}{$Q-}{$R-}
function CoverHash(const ABytes: TBytes): QWord;
var
  I, Len, Step: SizeInt;
begin
  Len := Length(ABytes);
  if Len = 0 then Exit(0);
  Result := QWord($CBF29CE484222325);
  Step := Math.Max(1, Len div 4096);
  I := 0;
  while I < Len do
  begin
    Result := (Result xor ABytes[I]) * QWord($100000001B3);
    Inc(I, Step);
  end;
  Result := (Result xor ABytes[Len - 1]) * QWord($100000001B3);
end;
{$POP}

{ the order of the files: disc, track, then the file name (natural) }
function CompareNodes(Item1, Item2: Pointer): Integer;
var
  D1, D2: PTagEditNodeData;
begin
  if Item1 = Item2 then Exit(0);
  if Item1 = nil then Exit(-1);
  if Item2 = nil then Exit(1);
  D1 := PTagEditNodeData(Item1);
  D2 := PTagEditNodeData(Item2);
  if (D1^.Current.Disc > 0) and (D2^.Current.Disc > 0) and (D1^.Current.Disc <> D2^.Current.Disc) then
    Exit(IfThen(D1^.Current.Disc < D2^.Current.Disc, -1, 1));
  if (D1^.Current.Track > 0) and (D2^.Current.Track > 0) and (D1^.Current.Track <> D2^.Current.Track) then
    Exit(IfThen(D1^.Current.Track < D2^.Current.Track, -1, 1));
  Result := NaturalCompareText(ExtractFileName(D1^.FilePath), ExtractFileName(D2^.FilePath));
end;

function FirstArtistOf(const S: string): string;
var
  P: Integer;
begin
  Result := Trim(S);
  P := Pos(';', Result);
  if P > 0 then Result := Trim(Copy(Result, 1, P - 1));
end;

function URLEncode(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then Result := Result + S[I]
    else if S[I] = ' ' then Result := Result + '+'
    else Result := Result + '%' + IntToHex(Ord(S[I]), 2);
end;

procedure ShowPropertiesDialog(AOwner: TComponent; var AData: TList; ALibrary: TLibraryManager);
var
  F: TPropertiesForm;
begin
  F := TPropertiesForm.CreateProps(AOwner, AData, ALibrary);
  AData := nil;
  try
    F.ShowModal;
  finally
    F.Free;
  end;
end;

function CreatePropertiesForm(AOwner: TComponent; var AData: TList; ALibrary: TLibraryManager): TAuForm;
begin
  Result := TPropertiesForm.CreateProps(AOwner, AData, ALibrary);
  AData := nil;
end;

procedure SelectPropertiesTab(AForm: TAuForm; ATab: Integer);
begin
  if not (AForm is TPropertiesForm) then Exit;
  TPropertiesForm(AForm).FTabs.TabIndex := ATab;
  TPropertiesForm(AForm).TabChange(nil);
end;

{ ---- for tests ---- }

function FieldByCaption(const ACaption: string; out AField: TTagField): Boolean;
var
  F: TTagField;
begin
  for F := Low(TTagField) to High(TTagField) do
    if SameText(FIELD_CAPTIONS[F], ACaption) then
    begin
      AField := F;
      Exit(True);
    end;
  AField := tfTitle;
  Result := False;
end;

procedure PropertiesSelectRows(AForm: TAuForm; const ARows: array of Integer);
var
  I: Integer;
  P: TPropertiesForm;
begin
  if not (AForm is TPropertiesForm) then Exit;
  P := TPropertiesForm(AForm);
  P.FList.ClearSelection;
  for I := 0 to High(ARows) do P.FList.Selected[ARows[I]] := True;
  P.SyncUIToSelection;
end;

function PropertiesFieldText(AForm: TAuForm; const ACaption: string): string;
var
  F: TTagField;
begin
  Result := '';
  if (AForm is TPropertiesForm) and FieldByCaption(ACaption, F) then Result := TPropertiesForm(AForm).FieldText(F);
end;

function PropertiesInspectorText(AForm: TAuForm): string;
begin
  Result := '';
  if not (AForm is TPropertiesForm) then Exit;
  SelectPropertiesTab(AForm, 1);
  Result := TPropertiesForm(AForm).FInsMemo.Text;
end;

function PropertiesFieldHint(AForm: TAuForm; const ACaption: string): string;
var
  F: TTagField;
begin
  Result := '';
  if (AForm is TPropertiesForm) and FieldByCaption(ACaption, F) then
    Result := TPropertiesForm(AForm).FEdits[F].Placeholder;
end;

function PropertiesFieldEnabled(AForm: TAuForm; const ACaption: string): Boolean;
var
  F: TTagField;
begin
  Result := (AForm is TPropertiesForm) and FieldByCaption(ACaption, F) and TPropertiesForm(AForm).FEdits[F].Enabled;
end;

procedure PropertiesTypeField(AForm: TAuForm; const ACaption, AText: string);
var
  F: TTagField;
  P: TPropertiesForm;
begin
  if not ((AForm is TPropertiesForm) and FieldByCaption(ACaption, F)) then Exit;
  P := TPropertiesForm(AForm);
  P.SetFieldText(F, AText);
  { (a text set by the program tells nobody: the change as a key press makes it) }
  P.EditorChange(P.FEdits[F]);
end;

function PropertiesRecord(AForm: TAuForm; AIndex: Integer): PTagEditNodeData;
begin
  if AForm is TPropertiesForm then Result := TPropertiesForm(AForm).Item(AIndex) else Result := nil;
end;

{ ---- TPropertiesForm ---- }

constructor TPropertiesForm.CreateProps(AOwner: TComponent; AData: TList; ALibrary: TLibraryManager);
var
  F: TTagField;
  I, W, H: Integer;

  { a field (its caption and edit); Layout places it }
  procedure Field(AF: TTagField);
  begin
    FCaps[AF] := AddLabel(FTags, FIELD_CAPTIONS[AF], 0, 0, 100, True);
    FCaps[AF].FontSize := 12;
    if AF = tfComment then
    begin
      FMemo := TAuMemo.Create(Self);
      FMemo.Parent := FTags;
      FMemo.OnChange := @EditorChange;
      FMemo.Hint := FIELD_HINTS[AF];
      FMemo.ShowHint := True;
      FEdits[AF] := FMemo;
    end
    else
    begin
      FEdits[AF] := AddEdit(FTags, 0, 22, 100);
      FEdits[AF].OnChange := @EditorChange;
      FEdits[AF].Hint := FIELD_HINTS[AF];
      FEdits[AF].ShowHint := True;
      { a number, or a number and its total ("5/12") }
      if AF in [tfTrack, tfDisc] then FEdits[AF].AllowedChars := '0123456789/';
    end;
  end;

begin
  { sizable; the size it had last time (96-DPI units), else
    DLG_W x DLG_H; at most the screen (FitToWorkArea) }
  W := AppSettings.Data.PropsWinW;
  H := AppSettings.Data.PropsWinH;
  if (W < MIN_W) or (H < MIN_H) then
  begin
    W := DLG_W;
    H := DLG_H;
  end;
  CreateAu(AOwner, CAP_TAG_EDITOR_PROPERTIES, W, H);
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Constraints.MinWidth := S(MIN_W);
  Constraints.MinHeight := S(MIN_H);
  FitToWorkArea;
  HelpKeyword := 'Properties';
  FLibrary := ALibrary;
  FItems := TList.Create;
  if AData <> nil then
  begin
    for I := 0 to AData.Count - 1 do
      if AData[I] <> nil then FItems.Add(AData[I]);
    AData.Free;
  end;
  FItems.Sort(@CompareNodes);

  { the files }
  AddHeading(Self, 'Files', 24, 14, LIST_W);
  FList := TAuListView.Create(Self);
  FList.Parent := Body;
  FList.ShowHeader := False;
  FList.MultiSelect := True;
  FList.RowMenu := False;
  FList.AutoFit := True;
  FList.RowHeight := S(30);
  FList.AddColumn('File', 200, 0, True);
  FList.BackRole := crCard;
  FList.OnDrawCell := @ListDraw;
  FList.OnTypeText := @ListRowName;
  FList.OnSelChange := @ListSel;
  FList.OnRowContext := @ListContext;
  FList.TabOrder := 0;

  { the pages }
  FTabs := TAuTabs.Create(Self);
  FTabs.Parent := Body;
  FTabs.SetBounds(S(PX), S(10), S(300), S(38));
  FTabs.AddTab('Tags');
  FTabs.AddTab('Inspector');
  FTabs.OnChange := @TabChange;
  FTabs.TabOrder := 1;
  FPageTags := TAuScrollBox.Create(Self);
  FPageTags.Parent := Body;
  FPageTags.TabOrder := 2;
  FTags := FPageTags.Content;
  FPageInspector := TAuPanel.Create(Self);
  FPageInspector.Parent := Body;
  FPageInspector.BorderSides := 0;
  FPageInspector.Visible := False;

  for F := Low(TTagField) to High(TTagField) do Field(F);
  for I := 0 to High(FIELD_TAB_ORDER) do FEdits[FIELD_TAB_ORDER[I]].TabOrder := I;

  { the cover }
  FCoverLbl := AddLabel(FTags, 'Cover', 0, 0, COVER_W, True);
  FCoverLbl.FontSize := 12;
  FCover := TAuCover.Create(Self);
  FCover.Parent := FTags;
  FCover.Radius := 8;
  FCover.Shadow := False;
  FCover.OnClick := @LoadClick;
  FCover.Cursor := crHandPoint;
  FCover.Hint := 'Click to load a cover from a file.';
  FCover.ShowHint := True;
  FCoverInfo := AddLabel(FTags, '', 0, 0, COVER_W);
  FCoverInfo.FontSize := 11.5;
  FCoverInfo.HAlign := 1;
  FBtnLoad := AddButton(FTags, 'Load...', 0, 0, COVER_W, bkNormal, @LoadClick);
  FBtnLoad.Icon := icImage;
  FBtnLoad.Hint := 'Load the cover from an image file (JPEG, PNG or BMP) for the selected files.';
  FBtnLoad.ShowHint := True;
  FBtnWeb := AddButton(FTags, 'Search the web', 0, 0, COVER_W, bkNormal, @WebClick);
  FBtnWeb.Icon := icGlobe;
  FBtnWeb.Hint := HINT_BTN_WEB_COVER;
  FBtnWeb.ShowHint := True;
  FBtnClear := AddButton(FTags, 'Remove', 0, 0, COVER_W, bkNormal, @ClearClick);
  FBtnClear.Icon := icTrash;
  FBtnClear.Hint := 'Remove the cover from the selected files.';
  FBtnClear.ShowHint := True;
  FBtnLoad.TabOrder := 20;
  FBtnWeb.TabOrder := 21;
  FBtnClear.TabOrder := 22;
  FCoverNote := AddLabel(FTags, 'Ctrl+V pastes a copied image; an image file can be dropped here.', 0, 0,
    COVER_W);
  with FCoverNote do
  begin
    FontSize := 11.5;
    WordWrap := True;
    VAlign := 0;
    Height := S(40);
    TextRole := crTextFaint;
  end;
  FTagsNote := AddLabel(FTags, 'Several values in one field: separate them with ";". Only the changed ' +
    'fields are written; the files keep all their other tags.', 0, 0, 400);
  with FTagsNote do
  begin
    FontSize := 11.5;
    WordWrap := True;
    VAlign := 0;
    Height := S(40);
    TextRole := crTextFaint;
  end;

  { the inspector }
  FInsTitle := AddLabel(FPageInspector, LBL_INSPECTOR_DEFAULT, 0, 0, 400, False);
  FInsTitle.Bold := True;
  FInsMemo := TAuMemo.Create(Self);
  FInsMemo.Parent := FPageInspector;
  FInsMemo.ReadOnly := True;
  FInsMemo.Hint := 'Select text and press Ctrl+C to copy it.';
  FInsMemo.ShowHint := True;

  { the buttons }
  FStatus := AddLabel(Self, '', 24, 0, 500);
  FStatus.Height := S(34);
  FBtnFolder := AddButton(Self, 'Open folder', 0, 0, FOLDER_BTN_W, bkNormal, @FolderClick);
  FBtnFolder.Icon := icFolder;
  FBtnFolder.Hint := 'Show the selected file in Explorer.';
  FBtnFolder.ShowHint := True;
  FBtnFolder.TabOrder := 27;
  FBtnCancel := AddButton(Self, 'Cancel', 0, 0, 110);
  FBtnCancel.ModalResult := mrCancel;
  FBtnSave := AddButton(Self, 'Save', 0, 0, 110, bkPrimary, @SaveClick);
  DefaultButton := FBtnSave;
  FBtnRepair := AddButton(Self, CAP_REPAIR_TAG + '...', 0, 0, 140, bkNormal, @RepairClick);
  FBtnRepair.Hint := HINT_REPAIR_TAG;
  FBtnRepair.ShowHint := True;
  FBtnRepair.Visible := False;
  FBtnRepair.TabOrder := 29;
  FBtnUndo := AddButton(Self, CAP_UNDO_REPAIR + '...', 0, 0, 140, bkNormal, @UndoClick);
  FBtnUndo.Hint := HINT_UNDO_REPAIR;
  FBtnUndo.ShowHint := True;
  FBtnUndo.Visible := False;
  FBtnUndo.TabOrder := 28;
  FBtnCancel.TabOrder := 30;
  FBtnSave.TabOrder := 31;
  Layout;

  AllowDropFiles := True;
  OnDropFiles := @FormDrop;
  OnCloseQuery := @FormCloseQuery;

  FList.RowCount := FItems.Count;
  if FItems.Count = 1 then FList.SelectOnly(0)
  else
  begin
    FList.SelectAll;
    SyncUIToSelection;
  end;
  if FItems.Count = 1 then Caption := CAP_TAG_EDITOR_PROPERTIES + ' - ' + ExtractFileName(Item(0)^.FilePath)
  else Caption := Format('%s - %d files', [CAP_TAG_EDITOR_PROPERTIES, FItems.Count]);
  ActiveControl := FList;
end;

destructor TPropertiesForm.Destroy;
var
  I: Integer;
begin
  FRowMenu.Free;
  for I := 0 to FItems.Count - 1 do Dispose(PTagEditNodeData(FItems[I]));
  FItems.Free;
  inherited Destroy;
end;

{ every position from the window's size (the dialog is
  sizable): the file list and the Inspector grow with the height, the
  fields with the width; the Comment memo takes the rest of the width and
  all the extra height. Below TAGS_MIN_H the Tags page scrolls (1920 x 1080
  at 175 % leaves about 590 px; the default height is 612). }
procedure TPropertiesForm.Layout;
var
  K: Single;
  Wd, Ht, PW, PH, FW, CX, Y, MemoH, BY, Half, RH, Small: Integer;
  Scrolls: Boolean;

  procedure Place(C: TControl; X, AY, W, H: Integer);
  begin
    C.SetBounds(S(X), S(AY), S(W), S(H));
  end;

  { the caption, and the edit 22 px below it (the memo MemoH high) }
  procedure PlaceField(AF: TTagField; X, AY, W: Integer);
  begin
    FCaps[AF].SetBounds(S(X), S(AY), S(W), FCaps[AF].Height);
    if AF = tfComment then Place(FMemo, X, AY + 22, W, MemoH)
    else FEdits[AF].SetBounds(S(X), S(AY + 22), S(W), FEdits[AF].Height);
  end;

begin
  if (FList = nil) or (FBtnSave = nil) or (FInsMemo = nil) then Exit;
  UseDpiOf(Self);
  K := UIScale;
  if K <= 0 then K := 1;
  Wd := Trunc(ClientWidth / K);
  Ht := Trunc(BodyHeight / K);
  PW := Wd - PX - 24;
  PH := Ht - 58 - 72;
  Place(FList, 24, 50, LIST_W, Ht - 50 - 72);
  Place(FPageTags, PX, 58, PW, PH);
  Place(FPageInspector, PX, 58, PW, PH);
  FInsTitle.SetBounds(0, 0, S(PW), FInsTitle.Height);
  Place(FInsMemo, 0, 28, PW, PH - 28);

  { the Tags page: the fields left, the cover column right (fixed width);
    with the scroll bar the content is 12 px narrower }
  Scrolls := PH < TAGS_MIN_H;
  FW := PW - 28 - COVER_W;
  if Scrolls then Dec(FW, 16);
  CX := FW + 28;
  MemoH := Math.Max(COMMENT_H, PH - TAGS_MIN_H + COMMENT_H);
  Half := (FW - 16) div 2;
  Y := 0;
  PlaceField(tfTitle, 0, Y, FW);
  Inc(Y, 66);
  PlaceField(tfArtist, 0, Y, Half);
  PlaceField(tfAlbumArtist, Half + 16, Y, FW - Half - 16);
  Inc(Y, 66);
  PlaceField(tfAlbum, 0, Y, Half);
  PlaceField(tfGenre, Half + 16, Y, FW - Half - 16);
  Inc(Y, 66);
  { the composer, and the three short fields in the other half, equally
    wide: each has room for the text a field shows when the selected files
    differ in it }
  RH := FW - Half - 16;
  { in a narrow window the short fields keep the width their texts need (a
    full date in the year) and the composer gives way }
  Small := Math.Max(SHORT_FIELD_MIN_W, (RH - 16) div 3);
  RH := Math.Max(YEAR_FIELD_MIN_W, RH - 16 - 2 * Small) + 2 * Small + 16;
  PlaceField(tfComposer, 0, Y, FW - RH - 16);
  PlaceField(tfYear, FW - RH, Y, RH - 16 - 2 * Small);
  PlaceField(tfTrack, FW - 2 * Small - 8, Y, Small);
  PlaceField(tfDisc, FW - Small, Y, Small);
  Inc(Y, 66);
  PlaceField(tfWork, 0, Y, Half);
  PlaceField(tfPerformer, Half + 16, Y, FW - Half - 16);
  Inc(Y, 66);
  PlaceField(tfComment, 0, Y, FW);
  FTagsNote.SetBounds(0, S(Y + 22 + MemoH + 10), S(FW), S(40));
  { content as high as the page (0) unless the page is lower than the fields }
  if Scrolls then FPageTags.ContentHeight := S(TAGS_MIN_H) else FPageTags.ContentHeight := 0;

  FCoverLbl.SetBounds(S(CX), 0, S(COVER_W), FCoverLbl.Height);
  Place(FCover, CX, 22, COVER_W, COVER_W);
  FCoverInfo.SetBounds(S(CX), S(22 + COVER_W + 6), S(COVER_W), FCoverInfo.Height);
  BY := 22 + COVER_W + 34;
  FBtnLoad.SetBounds(S(CX), S(BY), S(COVER_W), FBtnLoad.Height);
  FBtnWeb.SetBounds(S(CX), S(BY + 40), S(COVER_W), FBtnWeb.Height);
  FBtnClear.SetBounds(S(CX), S(BY + 80), S(COVER_W), FBtnClear.Height);
  FCoverNote.SetBounds(S(CX), S(BY + 124), S(COVER_W), S(40));

  { the bottom: Open folder and the status left, Cancel and Save right }
  FBtnFolder.SetBounds(S(24), S(Ht - 24 - 34), S(FOLDER_BTN_W), FBtnFolder.Height);
  if FBtnRepair.Visible or FBtnUndo.Visible then
  begin
    FStatus.SetBounds(S(24 + FOLDER_BTN_W + 12), S(Ht - 24 - 34),
      S(Math.Max(100, Wd - 2 * 110 - 140 - 20 - 72 - FOLDER_BTN_W - 12)), FStatus.Height);
    FBtnRepair.SetBounds(S(Wd - 24 - 2 * 110 - 140 - 20), S(Ht - 24 - 34), S(140), FBtnRepair.Height);
    FBtnUndo.SetBounds(FBtnRepair.Left, FBtnRepair.Top, FBtnRepair.Width, FBtnUndo.Height);
  end
  else
    FStatus.SetBounds(S(24 + FOLDER_BTN_W + 12), S(Ht - 24 - 34),
      S(Math.Max(100, Wd - 2 * 110 - 10 - 72 - FOLDER_BTN_W - 12)), FStatus.Height);
  FBtnCancel.SetBounds(S(Wd - 24 - 2 * 110 - 10), S(Ht - 24 - 34), S(110), FBtnCancel.Height);
  FBtnSave.SetBounds(S(Wd - 24 - 110), S(Ht - 24 - 34), S(110), FBtnSave.Height);
end;

procedure TPropertiesForm.Resize;
begin
  inherited Resize;
  Layout;
  { the size for the next time (not a maximized one) }
  if Showing and (WindowState = wsNormal) then
    SizeToRemember(AppSettings.Data.PropsWinW, AppSettings.Data.PropsWinH);
end;

{ Explorer at the first selected file }
procedure TPropertiesForm.FolderClick(Sender: TObject);
var
  Sel: TIntegerArray;
  D: PTagEditNodeData;
begin
  Sel := FList.SelectedRows;
  if Length(Sel) = 0 then Exit;
  D := Item(Sel[0]);
  if D <> nil then OpenFolderWithWindow(Self, D^.FilePath);
end;

procedure TPropertiesForm.ListContext(Sender: TObject; Row: Integer; ScreenPt: TPoint);
begin
  if FList.SelCount = 0 then Exit;
  FRowMenu.Free;
  FRowMenu := TAuMenu.Create;
  FRowMenu.Add('Open folder...', @FolderClick, icFolder);
  FRowMenu.Popup(ScreenPt.X, ScreenPt.Y);
end;

function TPropertiesForm.Item(I: Integer): PTagEditNodeData;
begin
  if (I >= 0) and (I < FItems.Count) then Result := PTagEditNodeData(FItems[I]) else Result := nil;
end;

function TPropertiesForm.FieldEdit(F: TTagField): TAuEdit;
begin
  Result := FEdits[F];
end;

function TPropertiesForm.FieldText(F: TTagField): string;
begin
  if F = tfComment then Result := FMemo.Text else Result := FEdits[F].Text;
end;

procedure TPropertiesForm.SetFieldText(F: TTagField; const AText: string);
begin
  if F = tfComment then
  begin
    if FMemo.Text <> AText then FMemo.Text := AText;
  end
  else if FEdits[F].Text <> AText then
    FEdits[F].Text := AText;
end;

procedure TPropertiesForm.ListDraw(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single;
  var Handled: Boolean);
var
  D: PTagEditNodeData;
  C: TARGB;
begin
  D := Item(Row);
  if D = nil then Exit;
  Handled := True;
  if D^.ReadFailed then DrawIcon(G, icWarning, X + S(12), Y + H / 2, S(13), clWarn)
  else if D^.IsModified or D^.CoverModified then G.FillCircle(X + S(12), Y + H / 2, SF(3.5), clAccentText);
  if D^.ReadFailed then C := clTextDim else C := clText;
  G.Text(ExtractFileName(D^.FilePath), X + S(24), Y, W - S(28), H, UIFont(12.5), C, 0, 1);
end;

{ what typing the first letters is matched against: the file's name }
function TPropertiesForm.ListRowName(Sender: TObject; Row: Integer): string;
var
  D: PTagEditNodeData;
begin
  D := Item(Row);
  if D = nil then Result := '' else Result := ExtractFileName(D^.FilePath);
end;

procedure TPropertiesForm.MarkRows;
begin
  FList.Invalidate;
end;

procedure TPropertiesForm.ListSel(Sender: TObject);
begin
  SyncUIToSelection;
end;

procedure TPropertiesForm.TabChange(Sender: TObject);
begin
  FPageTags.Visible := FTabs.TabIndex = 0;
  FPageInspector.Visible := FTabs.TabIndex = 1;
  if FTabs.TabIndex = 1 then RefreshInspector;
end;

{ ---- the selection into the fields ---- }

procedure TPropertiesForm.SyncUIToSelection;
var
  Sel: TIntegerArray;
  First, D: PTagEditNodeData;
  F: TTagField;
  I: Integer;
  AnyCue: Boolean;
  Meta: TAudioMetadata;

  { a track or disc number, with the total when one was typed }
  function NumberText(ANumber, ATotal: Integer): string;
  begin
    if ANumber > 0 then Result := IntToStr(ANumber) else Result := '';
    if (ANumber > 0) and (ATotal > 0) then Result := Result + '/' + IntToStr(ATotal);
  end;

  function Value(AD: PTagEditNodeData; AF: TTagField): string;
  begin
    case AF of
      tfTitle: Result := AD^.Current.Title;
      tfArtist: Result := AD^.Current.Artist;
      tfAlbumArtist: Result := AD^.Current.AlbumArtist;
      tfAlbum: Result := AD^.Current.Album;
      tfGenre: Result := AD^.Current.Genre;
      tfYear: Result := AD^.Current.DateStr;
      tfTrack: Result := NumberText(AD^.Current.Track, AD^.Current.TrackTotal);
      tfDisc: Result := NumberText(AD^.Current.Disc, AD^.Current.DiscTotal);
      tfComposer: Result := AD^.Current.Composer;
      tfPerformer: Result := AD^.Current.Performer;
      tfWork: Result := AD^.Current.Work;
    else
      Result := AD^.Current.Comment;
    end;
  end;

begin
  Sel := FList.SelectedRows;
  if Length(Sel) = 0 then
  begin
    FStatus.Caption := 'No file selected.';
    Exit;
  end;
  First := Item(Sel[0]);
  if First = nil then Exit;
  FUpdating := True;
  try
    FMixed := [];
    if Length(Sel) = 1 then
    begin
      { a track of a cue file: its music file, and that nothing can be edited }
      if IsCuePath(First^.FilePath) then
        FStatus.Caption := Format(LBL_CUE_TRACK_READ_ONLY, [CueRealFile(First^.FilePath), CueTrackNumber(First^.FilePath)])
      else
        FStatus.Caption := First^.FilePath;
      for F := Low(TTagField) to High(TTagField) do
      begin
        FEdits[F].Enabled := not (First^.ReadFailed or First^.UndoRepair or IsCuePath(First^.FilePath) or
          (First^.TagDamaged and not First^.RepairTag));
        FEdits[F].Placeholder := '';
        SetFieldText(F, Value(First, F));
      end;
      if FTabs.TabIndex = 1 then InspectorSingle(First);
    end
    else
    begin
      FStatus.Caption := Format('%d of %d files selected.', [Length(Sel), FItems.Count]);
      { with a track of a cue file among them nothing is edited }
      AnyCue := False;
      for I := 0 to High(Sel) do
        if (Item(Sel[I]) <> nil) and IsCuePath(Item(Sel[I])^.FilePath) then AnyCue := True;
      if AnyCue then FStatus.Caption := FStatus.Caption + '  ' + LBL_CUE_TRACKS_READ_ONLY;
      for F := Low(TTagField) to High(TTagField) do
      begin
        if F in [tfTitle, tfTrack] then
        begin
          { unique per track }
          FEdits[F].Enabled := False;
          FEdits[F].Placeholder := LBL_UNIQUE_PER_TRACK;
          SetFieldText(F, '');
          Continue;
        end;
        FEdits[F].Enabled := not AnyCue;
        for I := 1 to High(Sel) do
        begin
          D := Item(Sel[I]);
          if (D <> nil) and (Value(D, F) <> Value(First, F)) then
          begin
            Include(FMixed, F);
            Break;
          end;
        end;
        if F in FMixed then
        begin
          FEdits[F].Placeholder := LBL_MULTIPLE_VALUES;
          SetFieldText(F, '');
        end
        else
        begin
          FEdits[F].Placeholder := '';
          SetFieldText(F, Value(First, F));
        end;
      end;
      if FTabs.TabIndex = 1 then InspectorMulti;
    end;
    for F := Low(TTagField) to High(TTagField) do FEdits[F].Invalidate;
    FShownMixed := FMixed;
    { the cover read for the file shown before is let go when another file is
      shown first (a new cover stays: it is to be saved) }
    if (Length(FShownRows) > 0) and ((Length(Sel) = 0) or (FShownRows[0] <> Sel[0])) then
    begin
      D := Item(FShownRows[0]);
      if (D <> nil) and not D^.CoverModified then D^.CoverData := nil;
    end;
    FShownRows := Sel;
    SetLength(FShownValues, Length(Sel));
    for I := 0 to High(Sel) do
      if Item(Sel[I]) <> nil then FShownValues[I] := Item(Sel[I])^.Current
      else FShownValues[I] := Default(TAudioTagValues);
    { the cover of the first selected file }
    if First^.HasCover then
    begin
      { the drive may have gone to sleep while the window was open }
      if (Length(First^.CoverData) = 0) and WakePathWithWindow(Self, First^.FilePath) then
      begin
        Meta := ReadTrackMetadata(First^.FilePath, True, False, False, First^.RepairTag);
        First^.CoverData := Meta.CoverData;
        Meta.CoverData := nil;
      end;
      ShowCoverBytes(First^.CoverData);
    end
    else
      ShowCoverBytes(nil);
    ShowDamageNote(Sel);
  finally
    FUpdating := False;
  end;
end;

{ The selected files with a damaged tag: the status line says so and the
  Repair button is there; once they are marked the line says that Save
  repairs them. }
procedure TPropertiesForm.ShowDamageNote(const ASel: TIntegerArray);
var
  I, Damaged, Pending: Integer;
  D: PTagEditNodeData;
  WasVisible, CanUndo: Boolean;
begin
  Damaged := 0;
  Pending := 0;
  for I := 0 to High(ASel) do
  begin
    D := Item(ASel[I]);
    if (D = nil) or (not D^.TagDamaged) then Continue;
    if D^.RepairTag then Inc(Pending) else Inc(Damaged);
  end;
  if Damaged > 0 then
  begin
    if Length(ASel) = 1 then FStatus.Caption := LBL_TAG_DAMAGED_ONE
    else FStatus.Caption := Format(FMT_TAG_DAMAGED_MANY, [Damaged]);
  end
  else if Pending > 0 then
  begin
    if Pending = 1 then FStatus.Caption := LBL_TAG_REPAIR_PENDING
    else FStatus.Caption := Format(FMT_TAG_REPAIR_PENDING_MANY, [Pending]);
  end;
  { one file, not damaged: a repair of it that can be undone }
  CanUndo := False;
  if (Length(ASel) = 1) and (Damaged = 0) and (Pending = 0) then
  begin
    D := Item(ASel[0]);
    if (D <> nil) and not D^.ReadFailed then
    begin
      if not D^.BackupChecked then
      begin
        D^.BackupChecked := True;
        { the copy of a FLAC file is the tag that stood in front of it, which
          is not put back }
        if not SameText(ExtractFileExt(D^.FilePath), '.flac') then
          D^.BackupFile := FindTagBackup(D^.FilePath, AppTagBackupDir, D^.BackupWhen);
      end;
      if D^.UndoRepair then FStatus.Caption := LBL_UNDO_REPAIR_PENDING
      else CanUndo := D^.BackupFile <> '';
    end;
  end;
  WasVisible := FBtnRepair.Visible or FBtnUndo.Visible;
  FBtnRepair.Visible := Damaged > 0;
  FBtnUndo.Visible := CanUndo;
  if WasVisible <> (FBtnRepair.Visible or FBtnUndo.Visible) then Layout;
end;

{ The question, then the file is marked: Save puts the old tag back. The
  fields are closed meanwhile - nothing typed would be written. }
procedure TPropertiesForm.UndoClick(Sender: TObject);
var
  Sel: TIntegerArray;
  D: PTagEditNodeData;
begin
  Sel := FList.SelectedRows;
  if Length(Sel) <> 1 then Exit;
  D := Item(Sel[0]);
  if (D = nil) or (D^.BackupFile = '') or D^.UndoRepair then Exit;
  if ALMessageDlg(CAP_UNDO_REPAIR, Format(FMT_UNDO_REPAIR_INFO, [ExtractFileName(D^.FilePath), D^.BackupWhen]) +
    LineEnding + LineEnding + MSG_UNDO_REPAIR_TEXT + LineEnding + LineEnding + MSG_UNDO_REPAIR_QUESTION,
    [mbYes, mbNo], mbNo, mkQuestion) <> mrYes then Exit;
  D^.UndoRepair := True;
  { what was typed is not written: back to the values as read }
  D^.Current := D^.Original;
  D^.IsModified := False;
  D^.CoverModified := False;
  FList.Invalidate;
  SyncUIToSelection;
end;

{ What a repair of the selected damaged tags would keep, then the question;
  on Yes the records get the values of a repairing read and are marked - the
  files are written by Save. }
procedure TPropertiesForm.RepairClick(Sender: TObject);
var
  Sel: TIntegerArray;
  I, N, Fields, Rescued, Sizes: Integer;
  Bytes: Int64;
  D, R: PTagEditNodeData;
  Reader: TTagReader;
  T: TID3Tags;
  Msg, FirstName: string;
begin
  Sel := FList.SelectedRows;
  N := 0;
  Fields := 0;
  Rescued := 0;
  Sizes := 0;
  Bytes := 0;
  FirstName := '';
  Screen.Cursor := crHourGlass;
  try
    for I := 0 to High(Sel) do
    begin
      D := Item(Sel[I]);
      if (D = nil) or (not D^.TagDamaged) or D^.RepairTag then Continue;
      if not WakePathWithWindow(Self, D^.FilePath) then Continue;
      Reader := GetFileTagsObject(D^.FilePath, False, True);
      try
        if (Reader <> nil) and (Reader.Tags is TID3Tags) and TID3Tags(Reader.Tags).Recovered then
        begin
          T := TID3Tags(Reader.Tags);
          Inc(N);
          if N = 1 then FirstName := ExtractFileName(D^.FilePath);
          Inc(Fields, T.Count);
          Inc(Rescued, T.RecoverRescued);
          Inc(Bytes, T.RecoverDiscarded);
          if T.RecoverPlainSizes then Inc(Sizes);
        end;
      finally
        Reader.Free;
      end;
    end;
  finally
    Screen.Cursor := crDefault;
  end;
  if N = 0 then Exit;

  if N = 1 then Msg := Format(FMT_REPAIR_ONE, [FirstName])
  else Msg := Format(FMT_REPAIR_MANY, [N]);
  Msg := Msg + LineEnding + LineEnding + Format(FMT_REPAIR_FIELDS, [Fields]);
  if N > Sizes then
    Msg := Msg + LineEnding + Format(FMT_REPAIR_RESCUED, [Rescued]) + LineEnding +
      Format(FMT_REPAIR_DISCARDED, [Bytes]);
  if (N = 1) and (Sizes = 1) then Msg := Msg + LineEnding + LineEnding + MSG_REPAIR_SIZES
  else if Sizes > 0 then Msg := Msg + LineEnding + Format(FMT_REPAIR_SIZES_MANY, [Sizes]);
  Msg := Msg + LineEnding + LineEnding + MSG_REPAIR_COPY + LineEnding + LineEnding;
  if N = 1 then Msg := Msg + MSG_REPAIR_QUESTION_ONE else Msg := Msg + MSG_REPAIR_QUESTION_MANY;
  if ALMessageDlg(CAP_REPAIR_TAG, Msg, [mbYes, mbNo], mbYes, mkQuestion) <> mrYes then Exit;

  Screen.Cursor := crHourGlass;
  try
    for I := 0 to High(Sel) do
    begin
      D := Item(Sel[I]);
      if (D = nil) or (not D^.TagDamaged) or D^.RepairTag then Continue;
      R := ReadTagRecord(D^.FilePath, True);
      try
        if R^.RepairTag and not R^.ReadFailed then D^ := R^;
      finally
        Dispose(R);
      end;
    end;
  finally
    Screen.Cursor := crDefault;
  end;
  FList.Invalidate;
  SyncUIToSelection;
end;

{ an edit of the user goes into every selected file }
procedure TPropertiesForm.EditorChange(Sender: TObject);
var
  F, Field: TTagField;
  Sel: TIntegerArray;
  I: Integer;
  D: PTagEditNodeData;
  T: string;
  Keep: Boolean;
  Num, Tot: Integer;

  { the value the row had when the selection was shown }
  procedure PutShownValue(AD: PTagEditNodeData; const AShown: TAudioTagValues);
  begin
    case Field of
      tfArtist: AD^.Current.Artist := AShown.Artist;
      tfAlbumArtist: AD^.Current.AlbumArtist := AShown.AlbumArtist;
      tfAlbum: AD^.Current.Album := AShown.Album;
      tfGenre: AD^.Current.Genre := AShown.Genre;
      tfYear: AD^.Current.DateStr := AShown.DateStr;
      tfDisc:
        begin
          AD^.Current.Disc := AShown.Disc;
          AD^.Current.DiscTotal := AShown.DiscTotal;
        end;
      tfComposer: AD^.Current.Composer := AShown.Composer;
      tfPerformer: AD^.Current.Performer := AShown.Performer;
      tfWork: AD^.Current.Work := AShown.Work;
      tfComment: AD^.Current.Comment := AShown.Comment;
    end;
  end;

begin
  if FUpdating or (FItems.Count = 0) then Exit;
  Field := tfTitle;
  for F := Low(TTagField) to High(TTagField) do
    if Sender = FEdits[F] then Field := F;
  if Field = tfComment then T := FMemo.Text else T := FEdits[Field].Text;
  Sel := FList.SelectedRows;
  { a field that said "Varies" and is empty (again) shows that hint: every
    file keeps the value it had, and only a typed text goes to all of them }
  Keep := (T = '') and (Field in FShownMixed) and (Length(Sel) = Length(FShownRows));
  if Keep then
    for I := 0 to High(Sel) do
      if Sel[I] <> FShownRows[I] then Keep := False;
  if Keep then Include(FMixed, Field) else Exclude(FMixed, Field);
  for I := 0 to High(Sel) do
  begin
    D := Item(Sel[I]);
    if (D = nil) or D^.ReadFailed then Continue;
    if (Field in [tfTitle, tfTrack]) and (Length(Sel) > 1) then Continue;
    if Keep then
      PutShownValue(D, FShownValues[I])
    else
    case Field of
      tfTitle: D^.Current.Title := T;
      tfArtist: D^.Current.Artist := T;
      tfAlbumArtist: D^.Current.AlbumArtist := T;
      tfAlbum: D^.Current.Album := T;
      tfGenre: D^.Current.Genre := T;
      tfYear: D^.Current.DateStr := T;
      { "5" or "5/12"; an empty field takes the number away. A text without
        a number in front leaves the number the file has. }
      tfTrack:
        if SplitTagNumber(T, Num, Tot) then
        begin
          D^.Current.Track := Num;
          D^.Current.TrackTotal := Tot;
        end
        else if Tot > 0 then
          D^.Current.TrackTotal := Tot;
      tfDisc:
        if SplitTagNumber(T, Num, Tot) then
        begin
          D^.Current.Disc := Num;
          D^.Current.DiscTotal := Tot;
        end
        else if Tot > 0 then
          D^.Current.DiscTotal := Tot;
      tfComposer: D^.Current.Composer := T;
      tfPerformer: D^.Current.Performer := T;
      tfWork: D^.Current.Work := T;
      tfComment: D^.Current.Comment := T;
    end;
    D^.IsModified :=
      (D^.Current.Title <> D^.Original.Title) or (D^.Current.Artist <> D^.Original.Artist) or
      (D^.Current.AlbumArtist <> D^.Original.AlbumArtist) or (D^.Current.Album <> D^.Original.Album) or
      (D^.Current.Genre <> D^.Original.Genre) or (D^.Current.DateStr <> D^.Original.DateStr) or
      (D^.Current.Track <> D^.Original.Track) or (D^.Current.Composer <> D^.Original.Composer) or
      (D^.Current.Performer <> D^.Original.Performer) or (D^.Current.Comment <> D^.Original.Comment) or
      (D^.Current.Work <> D^.Original.Work) or
      (D^.Current.Disc <> D^.Original.Disc) or
      (D^.Current.TrackTotal <> D^.Original.TrackTotal) or (D^.Current.DiscTotal <> D^.Original.DiscTotal);
  end;
  MarkRows;
end;

{ ---- the cover ---- }

procedure TPropertiesForm.ShowCoverBytes(const ABytes: TBytes);
var
  B: TGfxBitmap;
  W, H: Integer;
  Kind: string;
begin
  if Length(ABytes) = 0 then
  begin
    FShownCoverLen := 0;
    FShownCoverHash := 0;
    FCover.SetBitmap(nil, False);
    FCover.Invalidate;
    FCoverInfo.Caption := 'No cover';
    Exit;
  end;
  if (Length(ABytes) = FShownCoverLen) and (CoverHash(ABytes) = FShownCoverHash) then Exit;
  { the size from the header, the picture itself only as large as it is shown
    (a 6000 px scan at full size: 144 MB for a thumbnail-sized preview) }
  B := nil;
  if ImageSizeFromBytes(ABytes, W, H) then
  begin
    if not ImagePixelsAllowed(W, H) then
    begin
      FShownCoverLen := 0;
      FShownCoverHash := 0;
      FCover.SetBitmap(nil, False);
      FCover.Invalidate;
      FCoverInfo.Caption := Format('%d x %d: too large to show', [W, H]);
      Exit;
    end;
    B := ImageFromBytes(ABytes, COVER_PREVIEW_PX);
  end;
  if B = nil then
  begin
    FShownCoverLen := 0;
    FShownCoverHash := 0;
    FCover.SetBitmap(nil, False);
    FCover.Invalidate;
    FCoverInfo.Caption := 'The cover cannot be shown';
    Exit;
  end;
  if (Length(ABytes) >= 4) and (ABytes[0] = $89) and (ABytes[1] = $50) then Kind := 'PNG' else Kind := 'JPEG';
  FCoverInfo.Caption := Format('%d x %d  %s  %.0f KB', [W, H, Kind, Length(ABytes) / 1024]);
  FCover.SetBitmap(B, True);
  FCover.Invalidate;
  FShownCoverLen := Length(ABytes);
  FShownCoverHash := CoverHash(ABytes);
end;

{ the new cover for every selected file that can be changed }
procedure TPropertiesForm.ApplyNewCover(const ABytes: TBytes; const AMime: string);
var
  Sel: TIntegerArray;
  I: Integer;
  D: PTagEditNodeData;
begin
  Sel := FList.SelectedRows;
  if (Length(Sel) = 0) or (Length(ABytes) = 0) then Exit;
  if Length(ABytes) > MAX_COVER_BYTES then
  begin
    AuMessage(ERR_COVER_TOO_LARGE, amWarning, abOK, TITLE_COVER_TOO_LARGE);
    Exit;
  end;
  for I := 0 to High(Sel) do
  begin
    D := Item(Sel[I]);
    if (D = nil) or D^.ReadFailed then Continue;
    D^.HasCover := True;
    D^.CoverModified := True;
    D^.CoverMimeType := AMime;
    { one buffer for all of them (counted references; nothing writes into
      it): a large picture for hundreds of files is not copied for each }
    D^.CoverData := ABytes;
  end;
  ShowCoverBytes(ABytes);
  MarkRows;
end;

{ a bitmap as JPEG bytes (encoded in memory) }
function TPropertiesForm.JpegFromBitmap(B: TGfxBitmap; out ABytes: TBytes): Boolean;
begin
  ABytes := BitmapToBytes(B, True);
  Result := Length(ABytes) > 0;
end;

{ a cover from a file: JPEG and PNG up to 1500 px are taken as
  they are, anything else (larger, BMP) becomes a JPEG of at most 1500 px }
function TPropertiesForm.LoadCoverFile(const AFileName: string): Boolean;
var
  FS: TFileStream;
  Bytes, NewBytes: TBytes;
  IsJpeg, IsPng: Boolean;
  B: TGfxBitmap;
  W, H: Integer;
begin
  Result := False;
  if (AFileName = '') or not FileExists(LongPath(AFileName)) or (FList.SelCount = 0) then Exit;
  try
    FS := TFileStream.Create(LongPath(AFileName), fmOpenRead or fmShareDenyNone);
    try
      if FS.Size < 4 then Exit;
      if FS.Size > MAX_COVER_BYTES then
      begin
        AuMessage(SafeFormat(FMT_ERR_COVER_FILE_TOO_LARGE, [ExtractFileName(AFileName), FS.Size / BYTES_PER_MB]),
          amWarning, abOK, TITLE_COVER_TOO_LARGE);
        Exit;
      end;
      SetLength(Bytes, FS.Size);
      FS.ReadBuffer(Bytes[0], FS.Size);
    finally
      FS.Free;
    end;
  except
    Exit;
  end;
  IsJpeg := (Bytes[0] = $FF) and (Bytes[1] = $D8) and (Bytes[2] = $FF);
  IsPng := (Bytes[0] = $89) and (Bytes[1] = $50) and (Bytes[2] = $4E) and (Bytes[3] = $47);
  { the size from the header: nothing is decoded unless the picture must be
    made smaller }
  if not ImageSizeFromBytes(Bytes, W, H) then Exit;
  if not ImagePixelsAllowed(W, H) then
  begin
    AuMessage(SafeFormat(FMT_ERR_COVER_TOO_MANY_PIXELS, [ExtractFileName(AFileName), W, H]),
      amWarning, abOK, TITLE_COVER_TOO_LARGE);
    Exit;
  end;
  B := nil;
  try
    if (W > MAX_COVER_PX) or (H > MAX_COVER_PX) or not (IsJpeg or IsPng) then
    begin
      B := ImageFromBytes(Bytes, MAX_COVER_PX);
      if not JpegFromBitmap(B, NewBytes) then Exit;
      ApplyNewCover(NewBytes, MIME_JPEG);
    end
    else if IsPng then ApplyNewCover(Bytes, MIME_PNG)
    else ApplyNewCover(Bytes, MIME_JPEG);
    Result := True;
  finally
    if B <> nil then DisposeBitmap(B);
  end;
end;

{ Ctrl+V: a copied picture (as a bitmap, saved and read back as a picture file) }
function TPropertiesForm.PasteCover: Boolean;
var
  Bmp: Graphics.TBitmap;
  Tmp: string;
begin
  Result := False;
  if FList.SelCount = 0 then Exit;
  try
    if Clipboard.HasFormat(CF_BITMAP) then
    begin
      Tmp := GetTempDir(False) + Format('AulumicNS_paste_%d.bmp', [GetCurrentProcessId]);
      Bmp := Graphics.TBitmap.Create;
      try
        Bmp.LoadFromClipboardFormat(CF_BITMAP);
        Bmp.SaveToFile(Tmp);
      finally
        Bmp.Free;
      end;
      try
        Result := LoadCoverFile(Tmp);
      finally
        SysUtils.DeleteFile(LongPath(Tmp));
      end;
    end;
  except
    Result := False;
  end;
end;

procedure TPropertiesForm.LoadClick(Sender: TObject);
var
  D: TOpenDialog;
  Sel: TIntegerArray;
begin
  Sel := FList.SelectedRows;
  if Length(Sel) = 0 then Exit;
  D := TOpenDialog.Create(Self);
  try
    D.Title := DLG_SELECT_COVER_ART_TITLE;
    D.Filter := DLG_FILTER_COVER_ART;
    D.InitialDir := ExtractFileDir(Item(Sel[0])^.FilePath);
    D.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing];
    if D.Execute then LoadCoverFile(D.FileName);
  finally
    D.Free;
  end;
end;

{ an image search for the album in the browser }
procedure TPropertiesForm.WebClick(Sender: TObject);
var
  Sel: TIntegerArray;
  First: PTagEditNodeData;
  Artist, Album, Q: string;
begin
  Sel := FList.SelectedRows;
  if Length(Sel) > 0 then First := Item(Sel[0]) else First := Item(0);
  if First = nil then Exit;
  if tfAlbumArtist in FMixed then Artist := '' else Artist := Trim(FEdits[tfAlbumArtist].Text);
  if (Artist = '') and not (tfArtist in FMixed) then Artist := Trim(FEdits[tfArtist].Text);
  if Artist = '' then
  begin
    Artist := Trim(First^.Current.AlbumArtist);
    if Artist = '' then Artist := Trim(First^.Current.Artist);
  end;
  Artist := FirstArtistOf(Artist);
  if SameText(Artist, LBL_UNKNOWN_ARTIST) then Artist := '';
  if tfAlbum in FMixed then Album := '' else Album := Trim(FEdits[tfAlbum].Text);
  if Album = '' then
  begin
    Album := Trim(First^.Current.Album);
    if Album = '' then Album := Trim(First^.Current.Title);
  end;
  if (Artist <> '') and (Album <> '') then Q := Artist + ' ' + Album + ' cover'
  else if Album <> '' then Q := Album + ' cover'
  else if Artist <> '' then Q := Artist + ' cover'
  else Exit;
  OpenURL('https://www.google.com/search?tbm=isch&q=' + URLEncode(Q));
end;

procedure TPropertiesForm.ClearClick(Sender: TObject);
var
  Sel: TIntegerArray;
  I: Integer;
  D: PTagEditNodeData;
begin
  Sel := FList.SelectedRows;
  if Length(Sel) = 0 then Exit;
  for I := 0 to High(Sel) do
  begin
    D := Item(Sel[I]);
    if (D = nil) or D^.ReadFailed then Continue;
    D^.HasCover := False;
    D^.CoverModified := True;
    D^.CoverMimeType := '';
    D^.CoverData := nil;
  end;
  ShowCoverBytes(nil);
  MarkRows;
end;

procedure TPropertiesForm.FormDrop(Sender: TObject; const FileNames: array of string);
var
  I: Integer;
  Ext: string;
begin
  if FCommitting or (FList.SelCount = 0) then Exit;
  for I := 0 to High(FileNames) do
  begin
    Ext := LowerCase(ExtractFileExt(FileNames[I]));
    if ((Ext = '.jpg') or (Ext = '.jpeg') or (Ext = '.png') or (Ext = '.bmp')) and LoadCoverFile(FileNames[I]) then
      Break;
  end;
end;

procedure TPropertiesForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key = Ord('V')) and (Shift = [ssCtrl]) and not (ActiveControl is TAuEdit) then
  begin
    if (not FCommitting) and PasteCover then
    begin
      Key := 0;
      Exit;
    end;
  end;
  inherited KeyDown(Key, Shift);
end;

procedure TPropertiesForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FCommitting;
end;

{ ---- the inspector ---- }

procedure TPropertiesForm.RefreshInspector;
var
  Sel: TIntegerArray;
begin
  Sel := FList.SelectedRows;
  if Length(Sel) = 1 then InspectorSingle(Item(Sel[0]))
  else if Length(Sel) > 1 then InspectorMulti;
end;

procedure TPropertiesForm.InspectorSingle(D: PTagEditNodeData);
var
  Meta: TAudioMetadata;
  St: PUserTrackStats;
  Lib: TTrackInfo;
  InLib, NeedCover: Boolean;
  SR: TSearchRec;
  S: string;
begin
  if D = nil then Exit;
  { the drive may have gone to sleep while the window was open }
  if not WakePathWithWindow(Self, D^.FilePath) then Exit;
  NeedCover := D^.HasCover and (Length(D^.CoverData) = 0);
  Meta := ReadTrackMetadata(D^.FilePath, NeedCover, True);
  if NeedCover and (Length(Meta.CoverData) > 0) then
  begin
    D^.CoverData := Meta.CoverData;
    Meta.CoverData := nil;
  end;
  S := INS_HDR_AUDIO_CHAR + sLineBreak;
  S := S + INS_LBL_FORMAT + FormatNameOf(D^.FilePath) + sLineBreak;
  if Meta.SampleRate > 0 then S := S + INS_LBL_SAMPLE_RATE + SafeFormat(FMT_INS_SAMPLE_RATE, [Meta.SampleRate]) + sLineBreak;
  if Meta.BitDepth > 0 then S := S + INS_LBL_BIT_DEPTH + SafeFormat(FMT_INS_BIT_DEPTH, [Meta.BitDepth]) + sLineBreak;
  S := S + INS_LBL_DURATION + Meta.DurationStr + sLineBreak + sLineBreak;
  S := S + INS_HDR_FILE_INFO + sLineBreak;
  InLib := (FLibrary <> nil) and FLibrary.TryGetTrack(D^.FilePath, Lib);
  if InLib and (Lib.FileSize > 0) then
    S := S + INS_LBL_FILE_SIZE + SafeFormat(FMT_SIZE_MB, [Lib.FileSize / BYTES_PER_MB]) + sLineBreak
  else if FindFirst(LongPath(D^.FilePath), faAnyFile, SR) = 0 then
  begin
    try
      S := S + INS_LBL_FILE_SIZE + SafeFormat(FMT_SIZE_MB, [SR.Size / BYTES_PER_MB]) + sLineBreak;
    finally
      SysUtils.FindClose(SR);
    end;
  end;
  S := S + INS_LBL_FOLDER_PATH + ExtractFileDir(D^.FilePath) + sLineBreak;
  S := S + INS_LBL_FILE_NAME + ExtractFileName(D^.FilePath) + sLineBreak;
  if InLib and (Lib.DateAdded > 0) then
    S := S + INS_LBL_DATE_ADDED + DateTimeToStr(UnixToDateTime(Lib.DateAdded, False)) + sLineBreak;
  S := S + sLineBreak;
  if UserStatsManager <> nil then
  begin
    S := S + INS_HDR_USER_STATS + sLineBreak;
    St := StatsOf(D, InLib, Lib);
    if St <> nil then
    begin
      S := S + INS_LBL_PLAY_COUNT + IntToStr(St^.PlayCount) + sLineBreak;
      if St^.LastPlayed > 0 then
        S := S + INS_LBL_LAST_PLAYED + DateTimeToStr(UnixToDateTime(St^.LastPlayed, False)) + sLineBreak
      else
        S := S + INS_LBL_LAST_PLAYED + LBL_NEVER + sLineBreak;
      S := S + INS_LBL_RATING + SafeFormat(FMT_INS_RATING, [St^.Rating]) + sLineBreak;
    end
    else
      S := S + INS_LBL_PLAY_COUNT + '0' + sLineBreak + INS_LBL_LAST_PLAYED + LBL_NEVER + sLineBreak +
        INS_LBL_RATING + SafeFormat(FMT_INS_RATING, [0]) + sLineBreak;
  end;
  S := S + sLineBreak + INS_HDR_RAW_META + sLineBreak;
  if Meta.AllTagsDisplay <> '' then S := S + Meta.AllTagsDisplay else S := S + Meta.AllTags;
  FInsMemo.Text := TrimRight(S);
  FInsTitle.Caption := Trim(LBL_INSPECTOR_FILE_PREFIX) + ' ' + ExtractFileName(D^.FilePath);
end;

{ the play statistics of a file: by its tags as they stand in the editor,
  else by the fingerprints of its library record; nil = none }
function TPropertiesForm.StatsOf(D: PTagEditNodeData; AInLib: Boolean; const ALib: TTrackInfo): PUserTrackStats;
var
  Art: string;
begin
  Result := nil;
  if (D = nil) or (UserStatsManager = nil) then Exit;
  Art := Trim(D^.Current.AlbumArtist);
  if Art = '' then Art := Trim(D^.Current.Artist);
  Result := UserStatsManager.PeekStats(UserStatsManager.GenerateFingerprint(Art, D^.Current.Album, D^.Current.Title));
  if (Result = nil) and (Trim(D^.Current.Artist) <> '') and not SameText(Art, Trim(D^.Current.Artist)) then
    Result := UserStatsManager.PeekStats(UserStatsManager.GenerateFingerprint(D^.Current.Artist, D^.Current.Album,
      D^.Current.Title));
  if (Result = nil) and AInLib then
  begin
    Result := UserStatsManager.PeekStats(ALib.PrimaryFingerprint);
    if (Result = nil) and (ALib.FallbackFingerprint <> '') then
      Result := UserStatsManager.PeekStats(ALib.FallbackFingerprint);
  end;
end;

{ Several files: what they have in common, from the library's records, the
  values in the editor and the play statistics. No file is read. }
procedure TPropertiesForm.InspectorMulti;
var
  Sel: TIntegerArray;
  Items: TInspectorItems;
  I, N: Integer;
  Lib: TTrackInfo;
  D: PTagEditNodeData;
  St: PUserTrackStats;
begin
  Sel := FList.SelectedRows;
  Items := nil;
  SetLength(Items, Length(Sel));
  N := 0;
  for I := 0 to High(Sel) do
  begin
    D := Item(Sel[I]);
    if D = nil then Continue;
    Items[N] := Default(TInspectorItem);
    Items[N].FilePath := D^.FilePath;
    Items[N].FormatName := FormatNameOf(D^.FilePath);
    Items[N].AlbumArtist := D^.Current.AlbumArtist;
    Items[N].Album := D^.Current.Album;
    Items[N].Year := D^.Current.DateStr;
    Items[N].Genre := D^.Current.Genre;
    Lib := Default(TTrackInfo);
    Items[N].InLibrary := (FLibrary <> nil) and FLibrary.TryGetTrack(D^.FilePath, Lib);
    if Items[N].InLibrary then
    begin
      Items[N].FileSize := Lib.FileSize;
      Items[N].Seconds := TimeStrToSecs(Lib.DurationStr);
      Items[N].SampleRate := Lib.SampleRate;
      Items[N].BitDepth := Lib.BitDepth;
      Items[N].DateAdded := Lib.DateAdded;
      Items[N].HasReplayGain := Lib.HasReplayGain;
    end;
    St := StatsOf(D, Items[N].InLibrary, Lib);
    if St <> nil then
    begin
      Items[N].PlayCount := St^.PlayCount;
      Items[N].LastPlayed := St^.LastPlayed;
      Items[N].Rating := St^.Rating;
      Items[N].Favourite := St^.IsFavorite;
    end;
    Inc(N);
  end;
  SetLength(Items, N);
  FInsMemo.Text := InspectorSummary(Items, UserStatsManager <> nil);
  FInsTitle.Caption := LBL_INSPECTOR_MULTI_SELECTION;
end;

{ ---- saving ---- }

procedure TPropertiesForm.InvalidateThumb(const Artist, AlbumArtist, Album, FolderPath: string);
var
  EffArtist, EffAlbumArtist, EffAlbum, Target: string;
begin
  if AppCacheThumbsDir = '' then Exit;
  if AppStateManager <> nil then AppStateManager.ClearThumbCache;
  EffArtist := NormalizeSemicolons(Trim(Artist));
  if EffArtist = '' then EffArtist := LBL_UNKNOWN_ARTIST;
  EffAlbumArtist := NormalizeSemicolons(Trim(AlbumArtist));
  if EffAlbumArtist = '' then EffAlbumArtist := EffArtist;
  EffAlbum := Trim(Album);
  if EffAlbum = '' then EffAlbum := LBL_UNKNOWN_ALBUM;
  Target := AppCacheThumbsDir + GenerateAlbumHash(EffAlbumArtist, EffAlbum, FolderPath) + '.jpg';
  if FileExists(LongPath(Target)) then SysUtils.DeleteFile(LongPath(Target));
end;

procedure TPropertiesForm.SaveClick(Sender: TObject);
var
  J, Skipped, Damaged: Integer;
  D: PTagEditNodeData;
  Job: PMetadataJob;
  Batch: TList;
  Folder: string;
  AlbumChanged: Boolean;
begin
  if FCommitting then Exit;
  FCommitting := True;
  FBtnSave.Enabled := False;
  FBtnCancel.Enabled := False;
  Skipped := 0;
  Damaged := 0;
  Batch := TList.Create;
  try
    for J := 0 to FItems.Count - 1 do
    begin
      D := Item(J);
      if D = nil then Continue;
      if D^.ReadFailed then
      begin
        Inc(Skipped);
        Continue;
      end;
      { a track of a cue file has no tags of its own to write }
      if IsCuePath(D^.FilePath) then Continue;
      { a damaged tag is only written when its repair was chosen }
      if D^.TagDamaged and not D^.RepairTag then
      begin
        if D^.IsModified or D^.CoverModified then Inc(Damaged);
        Continue;
      end;
      { the undo of a repair: only the old tag is written }
      if D^.UndoRepair then
      begin
        Folder := ExtractFileDir(D^.FilePath);
        InvalidateThumb(D^.Original.Artist, D^.Original.AlbumArtist, D^.Original.Album, Folder);
        New(Job);
        Job^ := Default(TMetadataJob);
        Job^.FilePath := D^.FilePath;
        Job^.AlbumName := D^.Original.Album;
        Job^.ActionType := matTagEditor;
        Job^.TagEditor.Current := D^.Original;
        Job^.TagEditor.Original := D^.Original;
        Job^.TagEditor.RestoreTagFrom := D^.BackupFile;
        Batch.Add(Job);
        Continue;
      end;
      if not (D^.IsModified or D^.CoverModified or D^.RepairTag) then Continue;
      AlbumChanged := (D^.Current.Album <> D^.Original.Album) or
        (D^.Current.AlbumArtist <> D^.Original.AlbumArtist) or (D^.Current.Artist <> D^.Original.Artist);
      if D^.CoverModified or AlbumChanged then
      begin
        Folder := ExtractFileDir(D^.FilePath);
        InvalidateThumb(D^.Original.Artist, D^.Original.AlbumArtist, D^.Original.Album, Folder);
        if AlbumChanged then InvalidateThumb(D^.Current.Artist, D^.Current.AlbumArtist, D^.Current.Album, Folder);
      end;
      New(Job);
      Job^ := Default(TMetadataJob);
      Job^.FilePath := D^.FilePath;
      Job^.AlbumName := D^.Current.Album;
      Job^.ActionType := matTagEditor;
      Job^.TagEditor.Current := D^.Current;
      Job^.TagEditor.Original := D^.Original;
      Job^.TagEditor.IsModified := D^.IsModified;
      Job^.TagEditor.CoverModified := D^.CoverModified;
      Job^.TagEditor.HasCover := D^.HasCover;
      Job^.TagEditor.RepairTag := D^.RepairTag;
      if D^.CoverModified and D^.HasCover then
      begin
        Job^.TagEditor.CoverData := D^.CoverData;
        D^.CoverData := nil;            // the job owns the buffer now
        Job^.TagEditor.CoverMimeType := D^.CoverMimeType;
      end;
      Batch.Add(Job);
    end;
    if Skipped > 0 then AddLog(SafeFormat(FMT_LOG_TAGEDIT_SKIPPED, [Skipped]), False, True);
    if Damaged > 0 then AddLog(SafeFormat(FMT_LOG_TAGEDIT_DAMAGED, [Damaged]), False, True);
    if Batch.Count > 0 then
    begin
      if AppStateManager <> nil then AppStateManager.EnqueueMetadataBatch(Batch)
      else
        for J := 0 to Batch.Count - 1 do Dispose(PMetadataJob(Batch[J]));
    end;
  finally
    Batch.Free;
    FCommitting := False;
  end;
  ModalResult := mrOK;
end;

end.
