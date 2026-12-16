unit AuPrefs;

{ ==============================================================================
  AulumicNS - AuPrefs
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Preferences dialog (Main menu > Preferences..., Ctrl+P, the gear in the
  title bar): the pages on the left, every setting with a description
  line under its name (no hint bar).

  Nine pages, grouped by
  subject, with CARDS for the settings that are set once and then left
  alone. A card is one row (title, a line that sums up its settings, a
  chevron); a click opens it in place. With all cards closed every page fits
  the dialog without scrolling at 1920 x 1080 / 150 % (the screenshot run
  writes prefs-fit.txt); a page scrolls when open cards make it longer, and
  on smaller screens. The open cards stay open until the program closes (PrefsCards). "Related
  settings" buttons lead to the page or card where a neighbouring subject
  lives.

    Library      the library folders (with Scan and Repair), watching the
                 folders, the scan at start
    Appearance   theme and accent (shown at once; Cancel puts them back),
                 the text size. Cards: Main window (the library tree's
                 double click and accordion; the groups and the peak meter
                 shown or not), Text size of the panes
    Playlists    the default grouping and formats of the playlists, cursor
                 follows playback
    Output       WASAPI exclusive / ASIO, the device, the PCM buffer.
                 Related: DSD, Audio thread
    DSD          native DSD, low-pass, gain, the DSD buffer. Related:
                 Output, Resampler
    Resampler    on / off, the target rates, exclusions, DSD. Card: Quality
                 and filter (quality, the phases, bandwidth, anti-aliasing)
    Volume       lock to 100 %, ReplayGain, headroom, soft clipping. Card:
                 ReplayGain scan (tracks at the same time)
    System       keeping the drives awake; animations, the graphics card.
                 Cards: Audio thread (CPU affinity, MMCSS, the timer), Log,
                 Internet (the check for a newer version at start, the Last.fm API key)
    Shortcuts    the keyboard shortcuts

  A new setting goes where its subject is: visible when people change it
  now and then, into a card when it is set once. A page that would scroll
  with its cards closed gets a card more, not a page more.
  The dialog edits a copy of the settings and of the folder list; the main
  window applies them after OK (TMainForm.ShowPrefsPage). Scan
  and Repair hand the folder list to the main window at once and start the
  scan; the progress shows in the dialog.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Controls, Forms, LCLType,
  AuGfx, AuAnim, AuTheme, AuIcons, AuControls, AuLists, AuForms, AuFolderPicker,
  uAppConsts, uSettingsManager, uLibraryManager, uPlaybackManager, AuRemoteQr, AuRemoteAccess;

type
  { Scan / Repair: apply these folders and scan (FullRebuild = Repair) }
  TPrefsScanEvent = procedure(AFolders: TStrings; FullRebuild: Boolean) of object;
  { Apply: the dialog's settings are in AppSettings.Data and AFolders holds
    the library folders; the owner puts them to work while the dialog stays open }
  TPrefsApplyEvent = procedure(AFolders: TStrings) of object;

const
  PREFS_LIBRARY = 0;
  PREFS_APPEARANCE = 1;
  PREFS_PLAYLISTS = 2;
  PREFS_OUTPUT = 3;
  PREFS_DSD = 4;
  PREFS_RESAMPLER = 5;
  PREFS_VOLUME = 6;
  PREFS_SYSTEM = 7;
  PREFS_NETWORK = 8;
  PREFS_SHORTCUTS = 9;
  PREFS_PAGE_COUNT = 10;

  { the cards (PrefsCards lists the ids of the open ones) }
  CARD_MAINWINDOW = 'mainwindow';
  CARD_PANETEXT = 'panetext';
  CARD_FILTER = 'filter';
  CARD_THREAD = 'thread';
  CARD_CUE = 'cue';
  CARD_REMOTE = 'remote';

{ shows AppSettings.Data; with OK (True) its own settings are written back
  into AppSettings.Data and AFolders holds the new library folders. APage < 0
  opens the page shown last time in this run of the program (AppSettings.Data.PrefsPage). }
function ShowPreferences(AOwner: TComponent; AFolders: TStrings; ALibrary: TLibraryManager;
  AOnScan: TPrefsScanEvent; AOnApply: TPrefsApplyEvent; APage: Integer = -1): Boolean;
{ Puts the settings of one page (PREFS_*) in D back to those of ADef. Left as
  they are: the output interface and device, the volume lock (a reset must
  not make the music louder) and the Last.fm key. }
procedure CopyPageDefaults(APage: Integer; const ADef: TAppSettingsData; var D: TAppSettingsData);
{ a page with settings that can be reset (not the list of shortcuts) }
function PageHasSettings(APage: Integer): Boolean;
{ the heading of the help that describes page APage (PREFS_*): the title
  bar's help button and F1 open the help there }
function PrefsPageTopic(APage: Integer): string;
{ the open dialog shows the scan's progress; '' = the scan has ended }
procedure PrefsScanStatus(const AText: string);
function PrefsOpen: Boolean;
{ the dialog, not shown (screenshot mode). AOpenCard: this card of the page
  open and in view, all others closed ('': all closed) }
function CreatePrefsForm(AOwner: TComponent; AFolders: TStrings; APage: Integer;
  const AOpenCard: string = ''): TAuForm;
{ the height every page needs and has, one line per page (logical pixels;
  the screenshot run writes it next to the pictures) }
function PrefsPageFit(AForm: TAuForm): string;
{ The stored library folders that an edited list no longer holds - neither
  themselves nor as part of a folder in it -, one per line ('': none) }
function FoldersTakenOut(AStored, AEdited: TStrings): string;
{ Scan now of the dialog AForm (from CreatePrefsForm), as a click does it,
  with this library and scan event (tests) }
procedure PrefsClickScan(AForm: TAuForm; ALibrary: TLibraryManager; AOnScan: TPrefsScanEvent);
{ The answer in the window "Sample rate not supported": PCM is resampled, and
  the files of ARate's family go to ARate. It goes into AppSettings.Data and,
  while the dialog is open (AForm; nil: the one on the screen), into the
  dialog too - its OK and Apply write every setting from its controls, and
  would write the ones it was opened with over the answer. }
procedure ChooseResampleRate(ARate: Integer; AForm: TAuForm = nil);
{ What OK does with the settings of the dialog AForm (tests) }
procedure PrefsStoreValues(AForm: TAuForm);

var
  { screenshot mode: the device list shows a made-up device instead of the
    devices of this computer (the help screenshots) }
  PrefsDemoDevices: Boolean = False;
  { Answers the question whether Scan now / Repair may take these folders
    (one per line) out of the library; nil: the message window asks }
  PrefsAskTakeOut: function(const AFolders: string): Boolean = nil;
{ True when a changed audio setting needs the playing track restarted
  (the device is compared by the caller) }
function PlaybackRestartNeeded(const A, B: TManagerConfig): Boolean;

implementation

uses
  Dialogs, uAppStrings, uOSUtils, uLibraryWatcher, uAudioUtils, uSettingsLog, AuDialogs,
  ALAudioEngine, uPlaylistFormat, AuFormatBoxes, AuMenus, AuTagLoader, Clipbrd, AuRemoteServer;

function PlaybackRestartNeeded(const A, B: TManagerConfig): Boolean;
begin
  Result :=
    (A.VolumeLocked <> B.VolumeLocked) or
    (A.PreampDB <> B.PreampDB) or
    (A.EnableSoftClipping <> B.EnableSoftClipping) or
    (A.AutoHeadroom <> B.AutoHeadroom) or
    (A.UseDoP <> B.UseDoP) or
    (A.AsioNativeDsd <> B.AsioNativeDsd) or
    (A.ResamplePCM <> B.ResamplePCM) or
    (A.TargetSampleRate44 <> B.TargetSampleRate44) or
    (A.TargetSampleRate48 <> B.TargetSampleRate48) or
    (A.ResampleQuality <> B.ResampleQuality) or
    (A.UpsamplePhase <> B.UpsamplePhase) or
    (A.DownsamplePhase <> B.DownsamplePhase) or
    (A.ResampleBandWidthIndex <> B.ResampleBandWidthIndex) or
    (A.ResampleAntiAliasIndex <> B.ResampleAntiAliasIndex) or
    (A.BypassThreshold <> B.BypassThreshold) or
    (A.PCMBufferMs <> B.PCMBufferMs) or
    (A.ReplayGainMode <> B.ReplayGainMode) or
    (A.DisableResampleForDSD <> B.DisableResampleForDSD) or
    (A.DSDBufferMs <> B.DSDBufferMs) or
    (A.DsdToPcmGain <> B.DsdToPcmGain) or
    (A.DsdLowPassFilter <> B.DsdLowPassFilter) or
    (A.UseHighResTimer <> B.UseHighResTimer) or
    (A.OptimizeAffinity <> B.OptimizeAffinity) or
    (A.EnableMMCSS <> B.EnableMMCSS);
end;

type
  TPrefsRow = record
    Ctrl: TControl;
    Cap, Desc: TAuLabel;
  end;

  { the line under a card's title: what its settings are at the moment }
  TCardSummary = function: string of object;

  { the head of a card: its title, the summary, a chevron. A click or the
    space bar opens and closes it. }
  TPrefsCardHead = class(TAuControl)
  private
    FTitle: string;
    FIcon: TAuIcon;
    FOpen: Boolean;
    FOpenA: TAuAnim;                 // 0 = closed, 1 = open: the body on its way
    FSummary: TCardSummary;
    FOnToggle: TNotifyEvent;
  protected
    procedure DoPaint(G: TGfx); override;
    procedure Click; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

  { the body of a card: its rows, on the card's colour, round at the bottom }
  TPrefsCardBody = class(TAuControl)
  protected
    procedure DoPaint(G: TGfx); override;
  end;

  { the remote control's address as a QR code: dark on white in both themes,
    whole pixels per module, a light edge around it }
  TPrefsQr = class(TAuControl)
  private
    FText: string;
    FCode: TQrMatrix;
    procedure SetText(const V: string);
  protected
    procedure DoPaint(G: TGfx); override;
  public
    property Text: string read FText write SetText;
  end;

  { what a page consists of, from the top: segments (rows outside cards) and
    the heads and bodies of cards. LayoutPage stacks them. }
  TPrefsBlockKind = (pbSegment, pbHead, pbBody);
  TPrefsBlock = record
    Page: Integer;
    Kind: TPrefsBlockKind;
    Ctrl: TControl;
    H: Integer;                      // unscaled
    Card: Integer;
  end;

  TPrefsCard = record
    Id: string;
    Page: Integer;
    Head: TPrefsCardHead;
    Body: TPrefsCardBody;
  end;

  TPrefsLink = record
    Btn: TAuButton;
    Page: Integer;
    Card: string;
  end;

  { TPrefsForm }

  TPrefsForm = class(TAuForm)
  private
    FData: TAppSettingsData;
    FLibrary: TLibraryManager;
    FOnScan: TPrefsScanEvent;
    FOnApply: TPrefsApplyEvent;
    FBtnReset, FBtnApply: TAuButton;
    FOrigTheme, FOrigAccent: Integer;
    FNav: TAuListView;
    FPages: array of TAuScrollBox;
    FNeed: array of Integer;          // the height each page's content needs (logical)
    FNavCaptions: array of string;
    FNavIcons: array of TAuIcon;
    FRows: array of TPrefsRow;
    FStatus: TAuLabel;
    { the page being built }
    FCur: TWinControl;
    FPageContent: TWinControl;
    FX, FY: Integer;                  // FX: the left edge of the rows (X0; inside a card CARD_PAD)
    FBlocks: array of TPrefsBlock;
    FCards: array of TPrefsCard;
    FLinks: array of TPrefsLink;
    FFirstRow, FFirstSection: Boolean;
    FLastCap, FLastDesc: TAuLabel;
    { library }
    FFolders: TStringList;
    FFolderList: TAuListView;
    FBtnAdd, FBtnRemove, FBtnScan, FBtnRepair: TAuButton;
    FBtnOpenFolder: TAuIconButton;    // Explorer at the selected library folder
    FFolderMenu: TAuMenu;             // the menu of a right-clicked folder (kept until its entry ran)
    FWatch, FRescan, FCueFiles, FAccordion, FCursorFollows, FStickyHeaders, FCompactRows: TAuSwitch;
    FDblClick: TAuCombo;
    FCuePage: TAuCombo;
    FScanning: Boolean;
    { output }
    FApi: TAuSegmented;
    FDevice: TAuCombo;
    FDevIds: TStringList;
    FWasapiId, FAsioId: string;
    FDoP, FDsdLowPass: TAuSwitch;
    FDsdGain, FPcmBuffer, FDsdBuffer, FStartSilence: TAuCombo;
    { resampler }
    FResample, FNoDsdResample: TAuSwitch;
    FTarget44, FTarget48, FBypass, FQuality, FUpPhase, FDownPhase, FBandwidth, FAntiAlias: TAuCombo;
    { volume }
    FLockVolume, FSoftClip: TAuSwitch;
    FReplayGain, FPreamp: TAuCombo;
    { appearance }
    FTheme: TAuSegmented;
    FAccent: TAuSwatches;
    FAnimations, FGpuPaint: TAuSwitch;
    FTextSize: TAuSegmented;
    FLibFont, FPlFont: TAuEdit;
    FLastFmKey: TAuEdit;
    FGrouping, FTileSize: TAuCombo;
    FHeaderFmt, FTrackFmt: TFormatBoxes;
    FShowArtist, FShowComposer, FShowAlbum, FShowGenre, FPeakMeter: TAuSwitch;
    { system }
    FAffinity, FMMCSS, FKeepAwake, FHighRes, FAlwaysLog, FCheckUpdates: TAuSwitch;
    FRgThreads: TAuCombo;
    FShortcuts: TAuListView;
    { remote control }
    FRemoteOn: TAuSwitch;
    FRemotePort: TAuEdit;
    FRemoteAddr, FRemoteCode, FRemoteStatus: TAuLabel;
    FRemoteQr: TPrefsQr;
    FBtnCopyAddr, FBtnNewCode, FBtnRemoveDev: TAuButton;
    FRemoteDevs: TAuListView;
    FRemoteList: TRemoteDevices;      // the devices as the list shows them
    FRemoteSeen: Integer;             // TRemoteAccess.Version of that list
    FRemoteTimer: TAuTimer;
    { building }
    procedure NewPage(const ACaption: string; AIcon: TAuIcon);
    procedure EndPage;
    procedure StartSegment(AFirstY: Integer);
    procedure CloseSegment;
    procedure AddBlock(AKind: TPrefsBlockKind; ACtrl: TControl; AH, ACard: Integer);
    procedure BeginCard(const AId, ATitle: string; AIcon: TAuIcon; ASummary: TCardSummary);
    procedure EndCard;
    procedure LinkRow(const ATitles: array of string; const APages: array of Integer;
      const ACards: array of string);
    procedure LayoutPage(APage: Integer);
    function PageHeight(APage: Integer; AAllClosed: Boolean): Integer;
    function CardIndex(const AId: string): Integer;
    procedure SetCardOpen(AIndex: Integer; AOpen, AAnimate: Boolean);
    procedure CardToggle(Sender: TObject);
    procedure CardStep(Sender: TObject; ADone: Boolean);
    procedure LinkClick(Sender: TObject);
    procedure GoToPage(APage: Integer; const ACard: string; AFocus: Boolean);
    function OpenCardIds: string;
    procedure RestoreScrolls(Data: PtrInt);
    procedure KeepScrolls;
    function SumMainWindow: string;
    function SumPaneText: string;
    function SumFilter: string;
    function SumCue: string;
    function SumThread: string;
    procedure Section(const ATitle: string);
    procedure RowGap;
    function TextBlock(const ACaption, ADesc: string; AW: Integer): Integer;
    procedure AddRow(ACtrl: TControl);
    function ComboRow(const ACaption, ADesc: string; const AOpts: array of TFormatDef): TAuCombo;
    function FormatRow(const ACaption, ADesc: string; AKind: TFmtKind): TFormatBoxes;
    function SwitchRow(const ACaption, ADesc: string): TAuSwitch;
    function SpinRow(const ACaption, ADesc: string; AMin, AMax: Integer): TAuEdit;
    procedure StackRow(const ACaption, ADesc: string; ACtrl: TControl; AW, AH: Integer);
    procedure SideRow(const ACaption, ADesc: string; ACtrl: TControl; AW, AH: Integer);
    procedure SetRowEnabled(ACtrl: TControl; AEnabled: Boolean);
    procedure BuildLibrary;
    procedure BuildPlaylists;
    procedure BuildOutput;
    procedure BuildDsd;
    procedure BuildResampler;
    procedure BuildVolume;
    procedure BuildAppearance;
    procedure BuildSystem;
    procedure BuildNetwork;
    procedure BuildShortcuts;
    { values }
    procedure LoadValues;
    procedure StoreValues(var D: TAppSettingsData);
    procedure TakeResampling(ARate: Integer);
    procedure EnableControls;
    { the description under a target rate box: what the box is for, or - for
      a DSD rate that needs a fast computer - a warning in its place }
    procedure ShowTargetNote(ABox: TAuCombo; const AOpts: array of TFormatDef; const AText: string);
    procedure FillDevices;
    function SelectedApi: Integer;
    { events }
    function NavRowName(Sender: TObject; Row: Integer): string;
    procedure NavCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single; var Handled: Boolean);
    procedure NavSel(Sender: TObject);
    function ShownPage: Integer;
    procedure NavActivate(Sender: TObject; Row: Integer);
    procedure AnyChange(Sender: TObject);
    procedure ApiChange(Sender: TObject);
    procedure DeviceChange(Sender: TObject);
    procedure ThemePreview(Sender: TObject);
    function FolderRowName(Sender: TObject; Row: Integer): string;
    procedure FolderCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single; var Handled: Boolean);
    procedure FolderSel(Sender: TObject);
    procedure FolderKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ShortcutCell(Sender: TObject; Row, Col: Integer; var AText: string);
    function SumRemote: string;
    procedure RemoteRefresh(AForce: Boolean);
    procedure RemoteTick(Sender: TObject);
    procedure RemoteCell(Sender: TObject; Row, Col: Integer; var AText: string);
    procedure RemoteSel(Sender: TObject);
    procedure RemoteCopyClick(Sender: TObject);
    procedure RemoteNewCodeClick(Sender: TObject);
    procedure RemoteRemoveClick(Sender: TObject);
    procedure AddFolderClick(Sender: TObject);
    procedure RemoveFolderClick(Sender: TObject);
    procedure ResetPageClick(Sender: TObject);
    procedure ApplyClick(Sender: TObject);
    procedure OpenFolderClick(Sender: TObject);
    procedure FolderContext(Sender: TObject; Row: Integer; ScreenPt: TPoint);
    function MayApplyFolders: Boolean;
    procedure ScanClick(Sender: TObject);
    procedure RepairClick(Sender: TObject);
    procedure UpdateLibraryButtons;
  public
    constructor CreatePrefs(AOwner: TComponent; AFolders: TStrings; APage: Integer);
    destructor Destroy; override;
  protected
    procedure DpiUpdated; override;
    function HelpTopic: string; override;
    function HelpHint: string; override;
  public
    procedure ScanStatus(const AText: string);
    function CurrentPage: Integer;
  end;

const
  DLG_W = 900;
  DLG_H = 640;
  SIDE_W = 216;
  REMOTE_QR = 120;        // the QR code of the remote control's address
  REMOTE_LIST_H = 112;
  BOTTOM_H = 64;
  X0 = 32;                   // left edge of the rows on a page
  RW = 616;                  // row width (the page is DLG_W - SIDE_W wide)
  CTRL_W = 270;              // the control on the right of a row
  FOLDER_LIST_H = 150;       // the list of library folders
  RESET_BTN_W = 170;         // Reset this page, at the left of the bottom row
  CARD_PAD = 14;             // a card reaches this far left and right of the rows
  CARD_H = 58;               // the head of a card
  CARD_GAP = 8;              // between two cards
  PAGE_W = DLG_W - SIDE_W;
  TEXT_SIZES: array[0..3] of Integer = (90, 100, 110, 120);
  { under the two target rate boxes of the Resampler page (the warning takes
    the description's place and must not need more lines than it) }
  TARGET_NOTE_44 = 'For the 44.1 kHz family. A DSD rate converts to DSD.';
  TARGET_NOTE_48 = 'For the 48 kHz family. A DSD rate converts to DSD.';
  TARGET_NOTE_WARNING = 'DSD512 needs much power. Choose lower if it stutters.';

  { the keyboard shortcuts of the Shortcuts page }
  SHORTCUTS: array[0..39, 0..1] of string = (
    ('Space', 'Play / pause'),
    ('Ctrl+Left / Ctrl+Right', 'Back / forward 10 seconds'),
    ('Ctrl+Up / Ctrl+Down', 'Volume up / down'),
    ('Ctrl+M', 'Mute on / off'),
    ('Ctrl+S', 'Shuffle off / tracks / albums'),
    ('Ctrl+R', 'Repeat off / all / one'),
    ('Ctrl+J', 'Jump to Now Playing'),
    ('Ctrl+E', 'Stop after current track'),
    ('Ctrl+T', 'EQ'),
    ('Ctrl+Shift+T', 'Compare the EQ with off and back'),
    ('Media keys', 'Play / pause, stop, next, previous'),
    ('Ctrl+O', 'Add files to the playlist'),
    ('Ctrl+F', 'Search the library'),
    ('Ctrl+G', 'Library as a tree / as album tiles'),
    ('F11', 'Full screen on / off'),
    ('F12', 'Mini player on / off'),
    ('Enter', 'Play the selection (library or playlist)'),
    ('Del', 'Remove the selected tracks from the playlist'),
    ('Ctrl+1 .. Ctrl+5', 'Rate the selected playlist tracks (a header: its whole album)'),
    ('Ctrl+0', 'Clear the rating of the selected playlist tracks'),
    ('Ctrl+A', 'Select all'),
    ('Ctrl+Tab', 'Switch between the library and the playlist'),
    ('F5', 'Refresh the library folder and the playlist'),
    ('Ctrl+F5', 'Rescan the library'),
    ('Alt+P', 'Playlist Manager'),
    ('Alt+Enter', 'Properties (tags) of the selection'),
    ('Ctrl+P', 'Preferences'),
    ('Ctrl+L', 'Log window'),
    ('Ctrl+D', 'Debug Play Queue'),
    ('F1', 'Help'),
    ('F10 / Alt', 'Main menu'),
    ('Ctrl+Q', 'Quit'),
    ('Ctrl+Plus / Ctrl+Minus', 'Text size of the library or playlist (tiles: their size)'),
    ('Ctrl+Plus / Minus / 0', 'Booklet Viewer and help: larger, smaller, standard size'),
    ('Shift+F10 / Menu key', 'Context menu of the selection'),
    ('Right click / three dots', 'Context menu (also on touch screens)'),
    ('Tab / Shift+Tab', 'Move between the controls'),
    ('Esc', 'Close a dialog or menu'),
    ('Arrow keys', 'Move in lists and the tree; open and close folders'),
    ('Page Up / Page Down / Home / End', 'Scroll lists and the tree'));

var
  GPrefs: TPrefsForm = nil;
  { how far each page was scrolled when the window was closed (pixels); as
    the page shown and the open cards, kept only while the program runs }
  GPrefsScroll: array[0..PREFS_PAGE_COUNT - 1] of Integer;

procedure FillOptions(C: TAuCombo; const AOpts: array of TFormatDef);
var
  I: Integer;
begin
  C.Items.Clear;
  for I := Low(AOpts) to High(AOpts) do
    if AOpts[I].DataStr <> '' then C.Items.Add(AOpts[I].DisplayName);
end;

{ the row of the option with this value (0 when it is not among them) }
procedure SelectOption(C: TAuCombo; const AOpts: array of TFormatDef; const AValue: string);
var
  R: Integer;
begin
  R := ComboRowOfOption(AOpts, FormatOptionByData(AOpts, AValue));
  if (R < 0) or (R >= C.Items.Count) then R := 0;
  C.ItemIndex := R;
end;

function OptionValue(C: TAuCombo; const AOpts: array of TFormatDef; const ADefault: string): string;
var
  I: Integer;
begin
  I := OptionOfComboRow(AOpts, C.ItemIndex);
  if I >= 0 then Result := AOpts[I].DataStr else Result := ADefault;
end;

function OptionInt(C: TAuCombo; const AOpts: array of TFormatDef; ADefault: Integer): Integer;
begin
  Result := StrToIntDef(OptionValue(C, AOpts, IntToStr(ADefault)), ADefault);
end;

{ ---- the calls ---- }

function CreatePrefsForm(AOwner: TComponent; AFolders: TStrings; APage: Integer;
  const AOpenCard: string): TAuForm;
var
  F: TPrefsForm;
  I: Integer;
begin
  F := TPrefsForm.CreatePrefs(AOwner, AFolders, APage);
  { whatever the settings say: the pictures show what was asked for }
  for I := 0 to High(F.FCards) do F.SetCardOpen(I, F.FCards[I].Id = AOpenCard, False);
  if AOpenCard <> '' then F.GoToPage(APage, AOpenCard, False);
  Result := F;
end;

function PrefsPageFit(AForm: TAuForm): string;
var
  F: TPrefsForm;
  I, Avail: Integer;
  Note: string;
begin
  Result := '';
  if not (AForm is TPrefsForm) then Exit;
  F := TPrefsForm(AForm);
  { the room of the shown page (hidden ones are not laid out); pixels of
    the window's scaling, as ContentHeight }
  Avail := F.FPages[F.CurrentPage].ClientHeight;
  for I := 0 to High(F.FPages) do
  begin
    if F.FPages[I].ContentHeight > Avail then Note := '  SCROLLS' else Note := '';
    Result := Result + Format('%-18s needs %4d of %4d px (%d logical)%s', [F.FNavCaptions[I],
      F.FPages[I].ContentHeight, Avail, F.FNeed[I], Note]) + LineEnding;
  end;
end;

function PageHasSettings(APage: Integer): Boolean;
begin
  Result := (APage >= 0) and (APage < PREFS_SHORTCUTS);
end;

function PrefsPageTopic(APage: Integer): string;
const
  { in the order of the PREFS_* constants, as the pages are named }
  NAMES: array[0..PREFS_PAGE_COUNT - 1] of string = ('Library', 'Appearance',
    'Playlists', 'Output', 'DSD', 'Resampler', 'Volume', 'System', 'Network', 'Shortcuts');
begin
  if (APage < 0) or (APage >= PREFS_PAGE_COUNT) then Exit('Preferences');
  Result := Format('%d. %s page', [APage + 1, NAMES[APage]]);
end;

procedure CopyPageDefaults(APage: Integer; const ADef: TAppSettingsData; var D: TAppSettingsData);
begin
  case APage of
    PREFS_LIBRARY:
      begin
        D.WatchFolders := ADef.WatchFolders;
        D.AutoRescanLibrary := ADef.AutoRescanLibrary;
        D.ReadCueFiles := ADef.ReadCueFiles;
        D.CueCodePage := ADef.CueCodePage;
      end;
    PREFS_APPEARANCE:
      begin
        D.ThemeMode := ADef.ThemeMode;
        D.Accent := ADef.Accent;
        D.UIFontSize := ADef.UIFontSize;
        D.CompactRows := ADef.CompactRows;
        D.DoubleClickAction := ADef.DoubleClickAction;
        D.AccordionEnabled := ADef.AccordionEnabled;
        D.ShowLibArtist := ADef.ShowLibArtist;
        D.ShowLibComposer := ADef.ShowLibComposer;
        D.ShowLibAlbum := ADef.ShowLibAlbum;
        D.ShowLibGenre := ADef.ShowLibGenre;
        D.ShowPeakmeter := ADef.ShowPeakmeter;
        D.LibraryFontSize := ADef.LibraryFontSize;
        D.PlaylistFontSize := ADef.PlaylistFontSize;
        D.LibraryTileSize := ADef.LibraryTileSize;
      end;
    PREFS_PLAYLISTS:
      begin
        D.DefaultGroupingMode := ADef.DefaultGroupingMode;
        D.DefaultHeaderFormat := ADef.DefaultHeaderFormat;
        D.DefaultTrackFormat := ADef.DefaultTrackFormat;
        D.CursorFollowsPlayback := ADef.CursorFollowsPlayback;
        D.StickyHeaders := ADef.StickyHeaders;
      end;
    PREFS_OUTPUT:
      begin
        D.Audio.PCMBufferMs := ADef.Audio.PCMBufferMs;
        D.Audio.StartSilenceMs := ADef.Audio.StartSilenceMs;
      end;
    PREFS_DSD:
      begin
        D.Audio.UseDoP := ADef.Audio.UseDoP;
        D.Audio.DsdLowPassFilter := ADef.Audio.DsdLowPassFilter;
        D.Audio.DsdToPcmGain := ADef.Audio.DsdToPcmGain;
        D.Audio.DSDBufferMs := ADef.Audio.DSDBufferMs;
      end;
    PREFS_RESAMPLER:
      begin
        D.Audio.ResamplePCM := ADef.Audio.ResamplePCM;
        D.Audio.TargetSampleRate44 := ADef.Audio.TargetSampleRate44;
        D.Audio.TargetSampleRate48 := ADef.Audio.TargetSampleRate48;
        D.Audio.BypassThreshold := ADef.Audio.BypassThreshold;
        D.Audio.DisableResampleForDSD := ADef.Audio.DisableResampleForDSD;
        D.Audio.ResampleQuality := ADef.Audio.ResampleQuality;
        D.Audio.UpsamplePhase := ADef.Audio.UpsamplePhase;
        D.Audio.DownsamplePhase := ADef.Audio.DownsamplePhase;
        D.Audio.ResampleBandWidthIndex := ADef.Audio.ResampleBandWidthIndex;
        D.Audio.ResampleAntiAliasIndex := ADef.Audio.ResampleAntiAliasIndex;
      end;
    PREFS_VOLUME:
      begin
        D.Audio.ReplayGainMode := ADef.Audio.ReplayGainMode;
        D.Audio.AutoHeadroom := ADef.Audio.AutoHeadroom;
        D.Audio.PreampDB := ADef.Audio.PreampDB;
        D.Audio.EnableSoftClipping := ADef.Audio.EnableSoftClipping;
        D.RGScanThreads := ADef.RGScanThreads;
      end;
    PREFS_SYSTEM:
      begin
        D.Audio.KeepDrivesAwake := ADef.Audio.KeepDrivesAwake;
        D.Animations := ADef.Animations;
        D.GpuPaint := ADef.GpuPaint;
        D.Audio.OptimizeAffinity := ADef.Audio.OptimizeAffinity;
        D.Audio.EnableMMCSS := ADef.Audio.EnableMMCSS;
        D.Audio.UseHighResTimer := ADef.Audio.UseHighResTimer;
        D.AlwaysSaveLog := ADef.AlwaysSaveLog;
      end;
    PREFS_NETWORK:
      begin
        D.CheckUpdatesAtStart := ADef.CheckUpdatesAtStart;
        { the switch and the port; the code and the devices that were let in stay }
        D.RemoteEnabled := ADef.RemoteEnabled;
        D.RemotePort := ADef.RemotePort;
      end;
  end;
end;

function ShowPreferences(AOwner: TComponent; AFolders: TStrings; ALibrary: TLibraryManager;
  AOnScan: TPrefsScanEvent; AOnApply: TPrefsApplyEvent; APage: Integer): Boolean;
var
  F: TPrefsForm;
begin
  Result := False;
  if GPrefs <> nil then Exit;
  if APage < 0 then APage := AppSettings.Data.PrefsPage;
  APage := EnsureRange(APage, 0, PREFS_SHORTCUTS);
  F := TPrefsForm.CreatePrefs(AOwner, AFolders, APage);
  GPrefs := F;
  try
    F.FLibrary := ALibrary;
    F.FOnScan := AOnScan;
    F.FOnApply := AOnApply;
    if (ALibrary <> nil) and ALibrary.IsScanning then F.ScanStatus(STATUS_SCANNING_FULL);
    { once the window is laid out: its pages where they were scrolled to }
    Application.QueueAsyncCall(@F.RestoreScrolls, 0);
    Result := F.ShowModal = mrOK;
    F.KeepScrolls;
    AppSettings.Data.PrefsPage := F.CurrentPage;
    AppSettings.Data.PrefsCards := F.OpenCardIds;        // kept with OK and with Cancel, as the page
    if Result then
    begin
      F.StoreValues(AppSettings.Data);
      AFolders.Assign(F.FFolders);
    end
    else if (Ord(ThemeMode) <> F.FOrigTheme) or (AccentIndex <> F.FOrigAccent) then
      SetTheme(TAuThemeMode(F.FOrigTheme), F.FOrigAccent);
  finally
    GPrefs := nil;
    F.Free;
  end;
end;

procedure PrefsScanStatus(const AText: string);
begin
  if GPrefs <> nil then GPrefs.ScanStatus(AText);
end;

function PrefsOpen: Boolean;
begin
  Result := GPrefs <> nil;
end;

{ ---- TPrefsForm ---- }

constructor TPrefsForm.CreatePrefs(AOwner: TComponent; AFolders: TStrings; APage: Integer);
var
  Side, Bottom: TAuPanel;
  B: TAuButton;
  I: Integer;
begin
  CreateAu(AOwner, TITLE_PREFERENCES, DLG_W, DLG_H);
  { the pages scroll, the buttons are aligned at the bottom:
    on a small screen at a large scaling the window gets lower }
  FitToWorkArea;
  HelpKeyword := 'Preferences';
  FData := AppSettings.Data;
  FFolders := TStringList.Create;
  if AFolders <> nil then FFolders.Assign(AFolders);
  FDevIds := TStringList.Create;
  FOrigTheme := Ord(ThemeMode);
  FOrigAccent := AccentIndex;

  Bottom := TAuPanel.Create(Self);
  Bottom.Parent := Body;
  Bottom.Align := alBottom;
  Bottom.Height := S(BOTTOM_H);
  Bottom.BorderRole := crBorder;
  Bottom.BorderSides := 2;

  Side := TAuPanel.Create(Self);
  Side.Parent := Body;
  Side.Align := alLeft;
  Side.Width := S(SIDE_W);
  Side.BackRole := crPanel;
  Side.BorderRole := crBorder;
  Side.BorderSides := 4;

  FNav := TAuListView.Create(Self);
  FNav.Parent := Side;
  FNav.Align := alClient;
  FNav.BorderSpacing.Around := S(10);
  FNav.ShowHeader := False;
  FNav.MultiSelect := False;
  FNav.RowMenu := False;
  FNav.RowHeight := S(40);
  FNav.AddColumn('', 100, 0, True);
  FNav.AutoFit := True;
  FNav.BackRole := crPanel;
  FNav.OnDrawCell := @NavCell;
  FNav.OnTypeText := @NavRowName;
  FNav.OnSelChange := @NavSel;
  FNav.OnActivate := @NavActivate;

  { in the order of the PREFS_* constants }
  BuildLibrary;
  BuildAppearance;
  BuildPlaylists;
  BuildOutput;
  BuildDsd;
  BuildResampler;
  BuildVolume;
  BuildSystem;
  BuildNetwork;
  BuildShortcuts;
  Assert(Length(FPages) = PREFS_PAGE_COUNT);
  { the cards that were open last time }
  for I := 0 to High(FCards) do
    SetCardOpen(I, Pos(',' + FCards[I].Id + ',', ',' + AppSettings.Data.PrefsCards + ',') > 0, False);
  FNav.RowCount := Length(FPages);

  { the bottom: Reset this page and the scan's progress left; Apply, Cancel, OK right }
  FBtnReset := AddButton(Bottom, 'Reset this page', 24, 16, RESET_BTN_W, bkNormal, @ResetPageClick);
  FBtnReset.Hint := 'Set the settings of this page back to their defaults. Nothing changes until OK or Apply.';
  FBtnReset.ShowHint := True;
  FStatus := AddLabel(Bottom, '', 24 + RESET_BTN_W + 14, 16, DLG_W - 24 - 3 * 110 - 50 - RESET_BTN_W - 14);
  FStatus.Height := S(32);
  FBtnApply := AddButton(Bottom, 'Apply', DLG_W - 24 - 3 * 110 - 20, 16, 110, bkNormal, @ApplyClick);
  FBtnApply.Hint := 'Use the settings now and keep this window open.';
  FBtnApply.ShowHint := True;
  B := AddButton(Bottom, 'Cancel', DLG_W - 24 - 2 * 110 - 10, 16, 110);
  B.ModalResult := mrCancel;
  B := AddButton(Bottom, 'OK', DLG_W - 24 - 110, 16, 110, bkPrimary);
  B.ModalResult := mrOK;
  DefaultButton := B;
  { the bottom line was made first (its alignment needs that), but the Tab
    key reaches it last: the page list, the page, then these buttons }
  Bottom.TabOrder := High(TTabOrder);

  LoadValues;
  if (APage < 0) or (APage > High(FPages)) then APage := 0;
  FNav.SelectOnly(APage);
  for I := 0 to High(FPages) do FPages[I].Visible := I = APage;
  FBtnReset.Enabled := PageHasSettings(APage);
  ActiveControl := FNav;
end;

procedure TPrefsForm.RestoreScrolls(Data: PtrInt);
var
  I: Integer;
begin
  UseDpiOf(Self);
  for I := 0 to Math.Min(High(FPages), High(GPrefsScroll)) do
    if GPrefsScroll[I] > 0 then FPages[I].ScrollTo(GPrefsScroll[I]);
end;

procedure TPrefsForm.KeepScrolls;
var
  I: Integer;
begin
  for I := 0 to Math.Min(High(FPages), High(GPrefsScroll)) do GPrefsScroll[I] := FPages[I].ScrollOffset;
end;

destructor TPrefsForm.Destroy;
begin
  Application.RemoveAsyncCalls(Self);
  if GPrefs = Self then GPrefs := nil;
  FFolderMenu.Free;
  FFolders.Free;
  FDevIds.Free;
  inherited Destroy;
end;

{ the page on the screen (the list's focus can be elsewhere) }
function TPrefsForm.ShownPage: Integer;
var
  I: Integer;
begin
  for I := 0 to High(FPages) do
    if FPages[I].Visible then Exit(I);
  Result := CurrentPage;
end;

function TPrefsForm.HelpTopic: string;
begin
  { F1 and the "?" button open the help at the page shown }
  Result := PrefsPageTopic(ShownPage);
end;

function TPrefsForm.HelpHint: string;
begin
  Result := 'Help for this page (F1)';
end;

function TPrefsForm.CurrentPage: Integer;
begin
  Result := FNav.FocusedRow;
  if (Result < 0) or (Result > High(FPages)) then Result := 0;
end;

{ ---- building the pages ---- }

procedure TPrefsForm.NewPage(const ACaption: string; AIcon: TAuIcon);
var
  N: Integer;
  Box: TAuScrollBox;
  L: TAuLabel;
begin
  Box := TAuScrollBox.Create(Self);
  Box.Parent := Body;
  Box.Align := alClient;
  Box.Visible := False;
  N := Length(FPages);
  SetLength(FPages, N + 1);
  SetLength(FNavCaptions, N + 1);
  SetLength(FNavIcons, N + 1);
  FPages[N] := Box;
  FNavCaptions[N] := ACaption;
  FNavIcons[N] := AIcon;
  FPageContent := Box.Content;
  FX := X0;
  StartSegment(0);
  L := AddHeading(FCur, ACaption, X0, 20, RW);
  L.FontSize := 20;
  L.Height := S(34);
  FY := 62;
  FFirstRow := True;
  FFirstSection := True;
end;

procedure TPrefsForm.EndPage;
var
  P: Integer;
begin
  CloseSegment;
  P := High(FPages);
  LayoutPage(P);
  SetLength(FNeed, Length(FPages));
  FNeed[P] := PageHeight(P, True);
end;

{ ---- segments and cards ---- }

procedure TPrefsForm.AddBlock(AKind: TPrefsBlockKind; ACtrl: TControl; AH, ACard: Integer);
var
  N: Integer;
begin
  N := Length(FBlocks);
  SetLength(FBlocks, N + 1);
  FBlocks[N].Page := High(FPages);
  FBlocks[N].Kind := AKind;
  FBlocks[N].Ctrl := ACtrl;
  FBlocks[N].H := AH;
  FBlocks[N].Card := ACard;
end;

{ the rows that follow go into a new strip of the page (they move as one
  when a card above them opens) }
procedure TPrefsForm.StartSegment(AFirstY: Integer);
var
  P: TAuPanel;
begin
  P := TAuPanel.Create(Self);
  P.Parent := FPageContent;
  P.BorderSides := 0;
  FCur := P;
  FX := X0;
  FY := AFirstY;
  FFirstRow := True;
end;

procedure TPrefsForm.CloseSegment;
begin
  if FCur = nil then Exit;
  if FCur.ControlCount = 0 then FCur.Free
  else AddBlock(pbSegment, FCur, FY, -1);
  FCur := nil;
end;

{ the rows up to EndCard are the content of a card }
procedure TPrefsForm.BeginCard(const AId, ATitle: string; AIcon: TAuIcon; ASummary: TCardSummary);
var
  N: Integer;
begin
  CloseSegment;
  N := Length(FCards);
  SetLength(FCards, N + 1);
  FCards[N].Id := AId;
  FCards[N].Page := High(FPages);
  FCards[N].Head := TPrefsCardHead.Create(Self);
  FCards[N].Head.Parent := FPageContent;
  FCards[N].Head.FTitle := ATitle;
  FCards[N].Head.FIcon := AIcon;
  FCards[N].Head.FSummary := ASummary;
  FCards[N].Head.FOnToggle := @CardToggle;
  FCards[N].Body := TPrefsCardBody.Create(Self);
  FCards[N].Body.Parent := FPageContent;
  FCards[N].Body.BackRole := crCard;
  FCards[N].Body.Visible := False;
  AddBlock(pbHead, FCards[N].Head, CARD_H, N);
  FCur := FCards[N].Body;
  FX := CARD_PAD;
  FY := 16;
  FFirstRow := True;
  FFirstSection := True;
end;

procedure TPrefsForm.EndCard;
begin
  AddBlock(pbBody, FCur, FY + 16, High(FCards));
  { what follows the card on the page }
  StartSegment(12);
  FFirstSection := False;
end;

function TPrefsForm.CardIndex(const AId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FCards) do
    if FCards[I].Id = AId then Exit(I);
  Result := -1;
end;

{ the height of a page (unscaled); AAllClosed: as if every card were closed }
function TPrefsForm.PageHeight(APage: Integer; AAllClosed: Boolean): Integer;
var
  I: Integer;
  Prev: TPrefsBlockKind;
  First: Boolean;
begin
  Result := 0;
  Prev := pbSegment;
  First := True;
  for I := 0 to High(FBlocks) do
    if FBlocks[I].Page = APage then
    begin
      case FBlocks[I].Kind of
        pbSegment: Inc(Result, FBlocks[I].H);
        pbHead:
          begin
            if not First then
            begin
              if Prev = pbSegment then Inc(Result, 18) else Inc(Result, CARD_GAP);
            end;
            Inc(Result, CARD_H);
          end;
        pbBody:
          if not AAllClosed then
            Inc(Result, Round(FBlocks[I].H * FCards[FBlocks[I].Card].Head.FOpenA.Value));
      end;
      Prev := FBlocks[I].Kind;
      First := False;
    end;
  Inc(Result, 28);
end;

{ stacks the page's segments and cards from the top; a body shows as much of
  itself as its card is open }
procedure TPrefsForm.LayoutPage(APage: Integer);
var
  I, Y, H: Integer;
  Prev: TPrefsBlockKind;
  First: Boolean;
begin
  if (APage < 0) or (APage > High(FPages)) then Exit;
  Y := 0;
  Prev := pbSegment;
  First := True;
  for I := 0 to High(FBlocks) do
    if FBlocks[I].Page = APage then
    begin
      case FBlocks[I].Kind of
        pbSegment:
          begin
            FBlocks[I].Ctrl.SetBounds(0, S(Y), S(PAGE_W - 12), S(FBlocks[I].H));
            Inc(Y, FBlocks[I].H);
          end;
        pbHead:
          begin
            if not First then
            begin
              if Prev = pbSegment then Inc(Y, 18) else Inc(Y, CARD_GAP);
            end;
            FBlocks[I].Ctrl.SetBounds(S(X0 - CARD_PAD), S(Y), S(RW + 2 * CARD_PAD), S(CARD_H));
            Inc(Y, CARD_H);
          end;
        pbBody:
          begin
            H := Round(FBlocks[I].H * FCards[FBlocks[I].Card].Head.FOpenA.Value);
            FBlocks[I].Ctrl.Visible := H > 0;
            if H > 0 then
              FBlocks[I].Ctrl.SetBounds(S(X0 - CARD_PAD), S(Y), S(RW + 2 * CARD_PAD), S(H));
            Inc(Y, H);
          end;
      end;
      Prev := FBlocks[I].Kind;
      First := False;
    end;
  FPages[APage].ContentHeight := S(Y + 28);
end;

procedure TPrefsForm.SetCardOpen(AIndex: Integer; AOpen, AAnimate: Boolean);
var
  Head: TPrefsCardHead;
begin
  if (AIndex < 0) or (AIndex > High(FCards)) then Exit;
  Head := FCards[AIndex].Head;
  Head.FOpen := AOpen;
  Head.Invalidate;
  if AAnimate then AnimTo(Head.FOpenA, Ord(AOpen), ANIM_NORMAL, Head, @CardStep)
  else
  begin
    AnimSet(Head.FOpenA, Ord(AOpen));
    LayoutPage(FCards[AIndex].Page);
  end;
end;

procedure TPrefsForm.CardToggle(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to High(FCards) do
    if FCards[I].Head = Sender then SetCardOpen(I, not FCards[I].Head.FOpen, True);
end;

{ a card on its way open or closed: the page is stacked anew at every step;
  an opened card is brought into view }
procedure TPrefsForm.CardStep(Sender: TObject; ADone: Boolean);
var
  I: Integer;
begin
  for I := 0 to High(FCards) do
    if FCards[I].Head = Sender then
    begin
      LayoutPage(FCards[I].Page);
      FCards[I].Head.Invalidate;
      if ADone and FCards[I].Head.FOpen then
      begin
        FPages[FCards[I].Page].ScrollIntoView(FCards[I].Body);
        FPages[FCards[I].Page].ScrollIntoView(FCards[I].Head);
      end;
    end;
end;

function TPrefsForm.OpenCardIds: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(FCards) do
    if FCards[I].Head.FOpen then
    begin
      if Result <> '' then Result := Result + ',';
      Result := Result + FCards[I].Id;
    end;
end;

{ "Related settings": buttons that lead to another page (and a card there) }
procedure TPrefsForm.LinkRow(const ATitles: array of string; const APages: array of Integer;
  const ACards: array of string);
var
  I, N, X, W: Integer;
  B: TAuButton;
begin
  Section('Related settings');
  X := FX;
  for I := 0 to High(ATitles) do
  begin
    W := Ceil(TextWidth(ATitles[I], UIFont(13)) / UIScale) + 58;
    B := AddButton(FCur, ATitles[I], X, FY, W, bkNormal, @LinkClick);
    B.Icon := icChevronRight;
    N := Length(FLinks);
    SetLength(FLinks, N + 1);
    FLinks[N].Btn := B;
    FLinks[N].Page := APages[I];
    FLinks[N].Card := ACards[I];
    Inc(X, W + 10);
  end;
  Inc(FY, 32);
end;

procedure TPrefsForm.LinkClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to High(FLinks) do
    if FLinks[I].Btn = Sender then
    begin
      GoToPage(FLinks[I].Page, FLinks[I].Card, True);
      Exit;
    end;
end;

{ shows a page; ACard <> '': that card open and in view }
procedure TPrefsForm.GoToPage(APage: Integer; const ACard: string; AFocus: Boolean);
var
  I, C: Integer;
begin
  if (APage < 0) or (APage > High(FPages)) then Exit;
  FNav.SelectOnly(APage);
  if not FPages[APage].Visible then
  begin
    for I := 0 to High(FPages) do FPages[I].Visible := I = APage;
    if AFocus then EntranceFade(FPages[APage], S(12));
  end;
  C := CardIndex(ACard);
  if C < 0 then Exit;
  SetCardOpen(C, True, False);
  FPages[APage].ScrollIntoView(FCards[C].Body);
  FPages[APage].ScrollIntoView(FCards[C].Head);
  if AFocus and FCards[C].Head.CanFocus then FCards[C].Head.SetFocus;
end;

procedure TPrefsForm.DpiUpdated;
var
  I: Integer;
begin
  inherited DpiUpdated;
  for I := 0 to High(FPages) do LayoutPage(I);
end;

{ ---- the cards' summaries ---- }

function ComboText(C: TAuCombo): string;
begin
  if (C <> nil) and (C.ItemIndex >= 0) and (C.ItemIndex < C.Items.Count) then Result := C.Items[C.ItemIndex]
  else Result := '';
end;

{ an option's name without what follows in brackets: 'High (24-bit Precision)' -> 'High' }
function ShortText(C: TAuCombo): string;
var
  P: Integer;
begin
  Result := ComboText(C);
  P := Pos(' (', Result);
  if P > 1 then Result := Copy(Result, 1, P - 1);
end;

function TPrefsForm.SumMainWindow: string;
var
  S1: string;
  procedure Add(AOn: Boolean; const AName: string);
  begin
    if not AOn then Exit;
    if S1 <> '' then S1 := S1 + ', ';
    S1 := S1 + AName;
  end;
begin
  S1 := '';
  Add(FShowArtist.Checked, 'Artists');
  Add(FShowComposer.Checked, 'Composers');
  Add(FShowAlbum.Checked, 'Albums');
  Add(FShowGenre.Checked, 'Genres');
  Add(FPeakMeter.Checked, 'peak meter');
  if S1 = '' then S1 := 'only the folders';
  Result := 'Shown: ' + S1 + '. Double click: ' + ComboText(FDblClick);
end;

function TPrefsForm.SumPaneText: string;
begin
  Result := Format('Library %s, playlist %s, tiles %s', [FLibFont.Text, FPlFont.Text,
    LowerCase(TILE_SIZE_OPTIONS[EnsureRange(OptionInt(FTileSize, TILE_SIZE_OPTIONS, 2), 0, High(TILE_SIZE_OPTIONS))].DisplayName)]);
end;

function TPrefsForm.SumFilter: string;
begin
  if not FResample.Checked then Exit('Not used: PCM resampling is off');
  Result := Format('Quality %s; %s up, %s down; %s', [ShortText(FQuality),
    StringReplace(ShortText(FUpPhase), ' Phase', '', []), StringReplace(ShortText(FDownPhase), ' Phase', '', []),
    ShortText(FBandwidth)]);
end;

function TPrefsForm.SumCue: string;
begin
  if FCueFiles.Checked then Result := 'Cue files are read  •  Code page: ' + ComboText(FCuePage)
  else Result := 'Cue files are not read';
end;

function TPrefsForm.SumThread: string;
var
  S1: string;
  procedure Add(AOn: Boolean; const AName: string);
  begin
    if not AOn then Exit;
    if S1 <> '' then S1 := S1 + ', ';
    S1 := S1 + AName;
  end;
begin
  S1 := '';
  Add(FAffinity.Checked, 'core affinity');
  Add(FMMCSS.Checked, 'MMCSS');
  Add(FHighRes.Checked, '1 ms timer');
  if S1 = '' then Result := 'All off' else Result := 'On: ' + S1;
end;

{ ---- TPrefsCardHead / TPrefsCardBody ---- }

constructor TPrefsCardHead.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  TabStop := True;
  Cursor := crHandPoint;
end;

procedure TPrefsCardHead.DoPaint(G: TGfx);
var
  Bg: TARGB;
  R, T: Single;
  Sum: string;
begin
  G.FillRect(0, 0, Width, Height, ParentBack);
  Bg := HoverMix(clCard, clHover);
  R := S(8);
  T := FOpenA.Value;
  G.FillRound(0, 0, Width, Height, R, Bg);
  G.StrokeRound(0, 0, Width, Height, R, 1, clBorder);
  if T > 0 then
  begin
    { open: square below, where the body joins }
    G.FillRect(0, Height - R, Width, R, Bg);
    G.FillRect(0, Height - R, 1, R, clBorder);
    G.FillRect(Width - 1, Height - R, 1, R, clBorder);
    G.FillRect(1, Height - 1, Width - 2, 1, Blend(Bg, clBorder, T));
  end;
  if FIcon <> icNone then DrawIcon(G, FIcon, S(26), Height / 2, S(17), clTextDim);
  Sum := '';
  if Assigned(FSummary) then Sum := FSummary();
  if Sum <> '' then
  begin
    G.Text(FTitle, S(50), S(9), Width - S(100), S(22), UIFont(13.5), clText, 0, 1);
    G.Text(Sum, S(50), S(30), Width - S(100), S(19), UIFont(12), clTextDim, 0, 1);
  end
  else
    G.Text(FTitle, S(50), 0, Width - S(100), Height, UIFont(13.5), clText, 0, 1);
  if FOpen then DrawIcon(G, icChevronUp, Width - S(26), Height / 2, S(15), clTextDim)
  else DrawIcon(G, icChevronDown, Width - S(26), Height / 2, S(15), clTextDim);
  DrawFocusRing(G, 0, 0, Width, Height, R);
end;

procedure TPrefsCardHead.Click;
begin
  inherited Click;
  if Assigned(FOnToggle) then FOnToggle(Self);
end;

procedure TPrefsCardHead.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  if Key = VK_SPACE then
  begin
    Key := 0;
    if Assigned(FOnToggle) then FOnToggle(Self);
  end;
end;

procedure TPrefsCardBody.DoPaint(G: TGfx);
var
  R: Single;
begin
  { the card's colour, round at the bottom; the corners show the page }
  R := S(8);
  G.FillRect(0, 0, Width, Height, ParentBack);
  G.FillRound(0, 0, Width, Height, R, clCard);
  G.StrokeRound(0, 0, Width, Height, R, 1, clBorder);
  if Height > 2 * R then
  begin
    G.FillRect(0, 0, Width, R, clCard);
    G.FillRect(0, 0, 1, R, clBorder);
    G.FillRect(Width - 1, 0, 1, R, clBorder);
  end;
end;
procedure TPrefsForm.Section(const ATitle: string);
var
  L: TAuLabel;
begin
  if FFirstSection then Inc(FY, 6) else Inc(FY, 30);
  FFirstSection := False;
  L := AddLabel(FCur, UpperCase(ATitle), FX, FY, RW, False);
  L.FontSize := 11;
  L.Bold := True;
  L.TextRole := crAccent;
  Inc(FY, 28);
  FFirstRow := True;
end;

{ a thin line between the rows of a section }
procedure TPrefsForm.RowGap;
var
  P: TAuPanel;
begin
  if FFirstRow then
  begin
    FFirstRow := False;
    Exit;
  end;
  P := TAuPanel.Create(Self);
  P.Parent := FCur;
  P.BackRole := crBorder;
  P.BorderSides := 0;
  P.SetBounds(S(FX), S(FY + 11), S(RW), Math.Max(1, S(1)));
  Inc(FY, 23);
end;

{ the name and the description of a setting at (FX, FY), AW wide; the height }
function TPrefsForm.TextBlock(const ACaption, ADesc: string; AW: Integer): Integer;
var
  DH: Integer;
begin
  FLastCap := AddLabel(FCur, ACaption, FX, FY, AW, False);
  FLastDesc := nil;
  DH := 0;
  if ADesc <> '' then
  begin
    DH := Ceil(TextHeightWrapped(ADesc, UIFont(12), S(AW)) / UIScale) + 2;
    FLastDesc := AddLabel(FCur, ADesc, FX, FY + 22, AW);
    FLastDesc.FontSize := 12;
    FLastDesc.WordWrap := True;
    FLastDesc.VAlign := 0;
    FLastDesc.Height := S(DH);
  end;
  Result := 22 + DH;
end;

procedure TPrefsForm.AddRow(ACtrl: TControl);
var
  N: Integer;
begin
  N := Length(FRows);
  SetLength(FRows, N + 1);
  FRows[N].Ctrl := ACtrl;
  FRows[N].Cap := FLastCap;
  FRows[N].Desc := FLastDesc;
end;

function TPrefsForm.ComboRow(const ACaption, ADesc: string; const AOpts: array of TFormatDef): TAuCombo;
var
  H: Integer;
begin
  RowGap;
  H := TextBlock(ACaption, ADesc, RW - CTRL_W - 24);
  Result := AddCombo(FCur, FX + RW - CTRL_W, FY + Math.Max(0, (Math.Min(H, 64) - 32) div 2), CTRL_W, []);
  FillOptions(Result, AOpts);
  Result.OnChange := @AnyChange;
  AddRow(Result);
  Inc(FY, Math.Max(H, 32));
end;

{ a playlist format: the name and description over the whole width, the four
  boxes with their preview line below }
function TPrefsForm.FormatRow(const ACaption, ADesc: string; AKind: TFmtKind): TFormatBoxes;
var
  H: Integer;
begin
  RowGap;
  H := TextBlock(ACaption, ADesc, RW);
  Inc(FY, H + 6);
  Result := TFormatBoxes.CreateBoxes(Self, FCur, AKind, FX, FY, RW);
  Result.OnChange := @AnyChange;
  Inc(FY, FORMAT_BOXES_H);
end;

function TPrefsForm.SpinRow(const ACaption, ADesc: string; AMin, AMax: Integer): TAuEdit;
var
  H: Integer;
begin
  RowGap;
  H := TextBlock(ACaption, ADesc, RW - CTRL_W - 24);
  Result := AddSpin(FCur, FX + RW - 120, FY + Math.Max(0, (Math.Min(H, 64) - 32) div 2), 120, AMin, AMax, AMin);
  AddRow(Result);
  Inc(FY, Math.Max(H, 32));
end;

{ the switch draws its name and description itself (the toggle on the right) }
function TPrefsForm.SwitchRow(const ACaption, ADesc: string): TAuSwitch;
var
  H: Integer;
begin
  RowGap;
  Result := AddSwitch(FCur, ACaption, ADesc, FX, FY - 3, RW, False);
  if ADesc <> '' then
  begin
    H := 28 + Ceil(TextHeightWrapped(ADesc, UIFont(12), S(RW - 54)) / UIScale) + 4;
    Result.Height := S(H);
  end
  else
    H := 28;
  Result.OnChange := @AnyChange;
  FLastCap := nil;
  FLastDesc := nil;
  AddRow(Result);
  Inc(FY, H - 3);
end;

{ name and description, the control below them }
procedure TPrefsForm.StackRow(const ACaption, ADesc: string; ACtrl: TControl; AW, AH: Integer);
var
  H: Integer;
begin
  RowGap;
  H := TextBlock(ACaption, ADesc, RW);
  Inc(FY, H + 10);
  ACtrl.Parent := FCur;
  ACtrl.SetBounds(S(FX), S(FY), S(AW), S(AH));
  AddRow(ACtrl);
  Inc(FY, AH);
end;

{ name and description on the left, the control on the right (as a combo) }
procedure TPrefsForm.SideRow(const ACaption, ADesc: string; ACtrl: TControl; AW, AH: Integer);
var
  H: Integer;
begin
  RowGap;
  H := TextBlock(ACaption, ADesc, RW - AW - 24);
  ACtrl.Parent := FCur;
  ACtrl.SetBounds(S(FX + RW - AW), S(FY + Math.Max(0, (Math.Min(H, 64) - AH) div 2)), S(AW), S(AH));
  AddRow(ACtrl);
  Inc(FY, Math.Max(H, AH));
end;

procedure TPrefsForm.SetRowEnabled(ACtrl: TControl; AEnabled: Boolean);
var
  I: Integer;
begin
  ACtrl.Enabled := AEnabled;
  for I := 0 to High(FRows) do
    if FRows[I].Ctrl = ACtrl then
    begin
      if FRows[I].Cap <> nil then
      begin
        if AEnabled then FRows[I].Cap.TextRole := crText else FRows[I].Cap.TextRole := crTextFaint;
      end;
      if FRows[I].Desc <> nil then
      begin
        if AEnabled then FRows[I].Desc.TextRole := crTextDim else FRows[I].Desc.TextRole := crTextFaint;
      end;
    end;
  ACtrl.Invalidate;
end;

procedure TPrefsForm.BuildLibrary;
var
  H: Integer;
begin
  NewPage('Library', icLibrary);
  Section('Library folders');
  H := TextBlock('Folders',
    'The folders that hold the music, sub folders included.', RW);
  Inc(FY, H + 10);
  FFolderList := TAuListView.Create(Self);
  FFolderList.Parent := FCur;
  FFolderList.SetBounds(S(X0), S(FY), S(RW), S(FOLDER_LIST_H));
  FFolderList.ShowHeader := False;
  FFolderList.MultiSelect := True;
  FFolderList.AutoFit := True;
  FFolderList.RowMenu := False;
  FFolderList.AddColumn('Folder', 300, 0, True);
  FFolderList.EmptyText := 'No library folder yet.' + LineEnding + 'Add the folders that hold the music.';
  FFolderList.BackRole := crCard;
  FFolderList.OnDrawCell := @FolderCell;
  FFolderList.OnTypeText := @FolderRowName;
  FFolderList.OnSelChange := @FolderSel;
  FFolderList.OnKeyDown := @FolderKey;
  FFolderList.OnRowContext := @FolderContext;
  Inc(FY, FOLDER_LIST_H + 12);
  FBtnAdd := AddButton(FCur, 'Add folder...', X0, FY, 140, bkNormal, @AddFolderClick);
  FBtnAdd.Icon := icFolderPlus;
  FBtnAdd.Hint := 'Add a folder to the library (Insert).';
  FBtnAdd.ShowHint := True;
  FBtnRemove := AddButton(FCur, 'Remove', X0 + 150, FY, 120, bkNormal, @RemoveFolderClick);
  FBtnRemove.Icon := icTrash;
  FBtnRemove.Hint := 'Remove the selected folder from the library (Del). The files stay on disk.';
  FBtnRemove.ShowHint := True;
  { the row is full: an icon button between Remove and Scan now }
  FBtnOpenFolder := TAuIconButton.Create(Self);
  FBtnOpenFolder.Parent := FCur;
  FBtnOpenFolder.Icon := icFolder;
  FBtnOpenFolder.Hint := 'Open folder';
  FBtnOpenFolder.ShowHint := True;
  FBtnOpenFolder.OnClick := @OpenFolderClick;
  FBtnOpenFolder.SetBounds(S(X0 + 280), S(FY), S(36), S(32));
  { made from left to right: the Tab key follows that order }
  FBtnScan := AddButton(FCur, 'Scan now', X0 + RW - 120 - 10 - 130, FY, 130, bkNormal, @ScanClick);
  FBtnScan.Icon := icScan;
  FBtnScan.Hint := 'Check the library folders for new, changed or removed files.';
  FBtnScan.ShowHint := True;
  FBtnRepair := AddButton(FCur, 'Repair...', X0 + RW - 120, FY, 120, bkNormal, @RepairClick);
  FBtnRepair.Icon := icRefresh;
  FBtnRepair.Hint := 'Rebuild the library from scratch, thumbnails included. ' +
    'Try this when tracks are missing or the library looks wrong.';
  FBtnRepair.ShowHint := True;
  Inc(FY, 32 + 8);
  FFirstRow := False;
  FWatch := SwitchRow('Watch the library folders',
    'New and changed files show up by themselves. Network folders need Rescan (Ctrl+F5).');
  FRescan := SwitchRow('Auto-scan on startup',
    'Check the library for changes every time Aulumic starts.');
  BeginCard(CARD_CUE, 'Cue files', icDocument, @SumCue);
  FCueFiles := SwitchRow('Read cue files',
    'An album in one file with a cue file beside it shows as the tracks of the cue file.');
  FCuePage := ComboRow('Code page of cue files',
    'For cue files that are not Unicode. Choose one when titles show wrong letters.', CUE_CODE_PAGE_OPTIONS);
  EndCard;
  EndPage;
end;

procedure TPrefsForm.BuildPlaylists;
begin
  NewPage('Playlists', icPlaylist);
  FGrouping := ComboRow('Playlists grouping',
    'The default. Each playlist can override it.', GROUPING_MODE_OPTIONS);
  FHeaderFmt := FormatRow('Album header format',
    'The fields of the album headers (grouped By album). Each playlist can override it.', fkHeader);
  FTrackFmt := FormatRow('Track format',
    'The fields of the track lines. Each playlist can override it.', fkTrack);
  FCursorFollows := SwitchRow('Cursor follows playback',
    'When a track starts, the selection moves to it in the playlist that is playing.');
  FStickyHeaders := SwitchRow('Keep album headers in view',
    'While scrolling through an album, its header stays at the top of the playlist.');
  EndPage;
end;

procedure TPrefsForm.BuildOutput;
begin
  NewPage('Output', icSpeaker);
  FApi := TAuSegmented.Create(Self);
  FApi.SetItems(['WASAPI exclusive', 'ASIO']);
  FApi.SetIcons([icHeadphones, icBolt]);
  FApi.OnChange := @ApiChange;
  StackRow('Output interface',
    'Both bypass the Windows mixer. While Aulumic plays, no other program can use the device.', FApi, 360, 36);
  FDevice := TAuCombo.Create(Self);
  FDevice.OnChange := @DeviceChange;
  StackRow('Output device', 'The DAC or sound card Aulumic plays to.', FDevice, 440, 32);
  FPcmBuffer := ComboRow('PCM buffer size',
    'Stutters or dropouts? Make it larger. Default: 250 ms.', BUFFER_SIZE_OPTIONS);
  FStartSilence := ComboRow(LBL_SET_START_SILENCE,
    'For a DAC that misses the first note after a change.', START_SILENCE_OPTIONS);
  LinkRow(['DSD', 'Audio thread'], [PREFS_DSD, PREFS_SYSTEM], ['', CARD_THREAD]);
  EndPage;
end;

procedure TPrefsForm.BuildDsd;
begin
  NewPage('DSD', icDisc);
  FDoP := SwitchRow('Play DSD natively',
    'Sends DSD to the DAC as DSD (DoP, or native over ASIO) instead of converting it to PCM.');
  FDsdLowPass := SwitchRow('DSD low-pass',
    'A 30 kHz filter for DSD converted to PCM. Off can distort when ReplayGain is used.');
  FDsdGain := ComboRow('DSD gain',
    'For DSD converted to PCM. +6 dB is closer to FLAC and WAV; +0 dB keeps the original.',
    DSD_GAIN_OPTIONS);
  FDsdBuffer := ComboRow('DSD buffer size',
    'For DSD sent as DSD. Default: 500 ms.', BUFFER_SIZE_OPTIONS);
  LinkRow(['Output', 'Resampler'], [PREFS_OUTPUT, PREFS_RESAMPLER], ['', '']);
  EndPage;
end;

procedure TPrefsForm.BuildResampler;
begin
  NewPage('Resampler', icWave);
  FResample := SwitchRow('Enable PCM resampling',
    'Resamples PCM audio. Turn it off for bit-perfect playback.');
  FTarget44 := ComboRow('Target rate for 44.1 kHz', TARGET_NOTE_44, TARGET_RATE_44_OPTIONS);
  FTarget48 := ComboRow('Target rate for 48 kHz', TARGET_NOTE_48, TARGET_RATE_48_OPTIONS);
  FBypass := ComboRow('Exclude',
    'Sample rates that play at their own rate.', BYPASS_THRESH_OPTIONS);
  FNoDsdResample := SwitchRow('Exclude DSD from resampling',
    'DSD converted to PCM is not resampled afterwards.');
  { set once: the quality and the filter's shape }
  BeginCard(CARD_FILTER, 'Quality and filter', icFilter, @SumFilter);
  FQuality := ComboRow('Resample quality',
    'Higher is more precise but uses more CPU.', RESAMPLE_QUAL_OPTIONS);
  FUpPhase := ComboRow('Upsampling phase',
    'Default: Intermediate. See Help > Audio concepts.', PHASE_OPTIONS);
  FDownPhase := ComboRow('Downsampling phase',
    'Default: Minimum. See Help > Audio concepts.', PHASE_OPTIONS);
  FBandwidth := ComboRow('Bandwidth',
    'Where the treble filter starts. 91.3% (default) is smoothest; 99% keeps the most treble.',
    BANDWIDTH_OPTIONS);
  FAntiAlias := ComboRow('Anti-aliasing',
    'Maximum blocks all ultrasonic noise; Standard keeps transients sharper.', ANTI_ALIAS_OPTIONS);
  EndCard;
  EndPage;
end;

procedure TPrefsForm.BuildVolume;
var
  L: TAuLabel;
begin
  NewPage('Volume', icVolume2);
  FLockVolume := SwitchRow('Lock volume to 100%',
    'For bit-perfect playback: the DAC or amplifier controls the volume. ReplayGain is off then.');
  FReplayGain := ComboRow('ReplayGain mode',
    'Track: every song equally loud. Album: every album equally loud.', REPLAYGAIN_OPTIONS);
  { one setting for the automatic headroom and
    the fixed preamp (HEADROOM_OPTIONS). Not disabled by the locked volume:
    Automatic works there too (it only acts where the sound is converted
    anyway); a fixed value is not applied then. }
  FPreamp := ComboRow('Headroom',
    'Automatic lowers an album only as far as its peaks need. Or a fixed amount.',
    HEADROOM_OPTIONS);
  FSoftClip := SwitchRow('Enable soft clipping limiter',
    'Rounds off peaks that would clip. Useful with a fixed headroom.');
  Inc(FY, 20);
  L := AddLabel(FCur, 'Any change of the level (volume below 100%, ReplayGain, headroom, EQ) ' +
    'means the output is no longer bit-perfect; the badge in the banner shows it.', X0, FY, RW);
  L.WordWrap := True;
  L.VAlign := 0;
  L.FontSize := 12;
  L.TextRole := crTextFaint;
  L.Height := S(40);
  Inc(FY, 40);
  Section('ReplayGain scan');
  FRgThreads := ComboRow('Tracks at the same time',
    'More is faster but warmer. The results are the same.', RG_THREADS_OPTIONS);
  EndPage;
end;

procedure TPrefsForm.BuildAppearance;
begin
  NewPage('Appearance', icSun);
  Section('Theme');
  FTheme := TAuSegmented.Create(Self);
  FTheme.SetItems(['Dark', 'Light', 'Follow Windows']);
  FTheme.SetIcons([icMoon, icSun, icSettings]);
  FTheme.OnChange := @ThemePreview;
  StackRow('Theme', 'Dark, light, or the Windows app setting.', FTheme, 420, 36);
  FAccent := TAuSwatches.Create(Self);
  FAccent.OnChange := @ThemePreview;
  SideRow('Accent colour', 'For the selection, sliders and highlights.', FAccent,
    AccentCount * 40, 40);
  FTextSize := TAuSegmented.Create(Self);
  FTextSize.SetItems(['Small', 'Normal', 'Large', 'Larger']);
  SideRow('Text size', 'In all windows. The panes have their own.',
    FTextSize, CTRL_W + 30, 36);
  FCompactRows := SwitchRow('Compact rows',
    'Lower rows in the playlist and the library tree.');
  BeginCard(CARD_MAINWINDOW, 'Main window', icHome, @SumMainWindow);
  Section('Library tree');
  FDblClick := ComboRow('Double click',
    'On a library folder: play it, or only open or close it.', DBLCLICK_OPTIONS);
  FAccordion := SwitchRow('Auto-collapse other nodes (accordion)',
    'Closes the other open folders when one is opened.');
  Section('Show');
  FShowArtist := SwitchRow('Show Artists in library', 'Show the Artists group in the library pane.');
  FShowComposer := SwitchRow('Show Composers in library',
    'Show the Composers group in the library pane.');
  FShowAlbum := SwitchRow('Show Albums in library', 'Show the Albums group in the library pane.');
  FShowGenre := SwitchRow('Show Genres in library', 'Show the Genres group in the library pane.');
  FPeakMeter := SwitchRow('Show peak meter', 'Show the peak meter in the top banner.');
  EndCard;
  BeginCard(CARD_PANETEXT, 'Text and tile size of the panes', icLibrary, @SumPaneText);
  FLibFont := SpinRow('Library text size',
    'Also Ctrl+Plus / Ctrl+Minus in the library.', FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  FPlFont := SpinRow('Playlist text size',
    'Also Ctrl+Plus / Ctrl+Minus in the playlist.', FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  FTileSize := ComboRow('Album tile size',
    'List shows a small cover with the text beside it. Also Ctrl+Plus / Ctrl+Minus.', TILE_SIZE_OPTIONS);
  EndCard;
  EndPage;
end;

procedure TPrefsForm.BuildSystem;
begin
  NewPage('System', icCpu);
  Section('Drives');
  FKeepAwake := SwitchRow('Keep music drives awake during playback',
    'Stops external drives and NAS from falling asleep mid-album.');
  Section('Drawing');
  FAnimations := SwitchRow('Animations',
    'Short fades and gliding movements. Needs "Animation effects" on in the Windows settings.');
  FGpuPaint := SwitchRow('Use the graphics card',
    'Keeps scrolling smooth. Switch it off when areas turn black or flicker.');
  Section('Log');
  FAlwaysLog := SwitchRow('Always save the log',
    'Writes AulumicNSLog.txt into the Data folder at every exit, not only after an error.');
  { set once per PC }
  BeginCard(CARD_THREAD, 'Audio thread', icCpu, @SumThread);
  FAffinity := SwitchRow('Optimize CPU core affinity',
    'Keeps the audio thread off CPU core 0. Turn it off when a tool manages the cores.');
  FMMCSS := SwitchRow('Enable MMCSS (''Pro Audio'' mode)',
    'Gives the audio thread priority in Windows. Turn it off if a DAC driver stutters.');
  FHighRes := SwitchRow('Enable high-resolution kernel timer (1 ms)',
    'Lower latency while playing. Turn it off to save battery on a laptop.');
  EndCard;
  EndPage;
end;

{ what goes over the network: the check for a newer version and Artist Info's key }
procedure TPrefsForm.BuildNetwork;
var
  L: TAuLabel;
  H: Integer;
begin
  NewPage('Network', icGlobe);
  Section('Internet');
  FCheckUpdates := SwitchRow('Check for updates at start',
    'Asks GitHub at every start whether a newer version is available.');
  FLastFmKey := AddEdit(FCur, 0, 0, 300);
  FLastFmKey.OnChange := @AnyChange;
  SideRow('Last.fm API key',
    'Of a Last.fm Pro account (last.fm/api). Artist Info then uses Last.fm instead of Wikipedia.',
    FLastFmKey, 300, 32);

  Section('Remote control');
  FRemoteOn := SwitchRow('Remote control',
    'Control Aulumic from a phone or tablet on the home network, in its browser.');
  { the address and the code on the left, the QR code of the address beside them }
  RowGap;
  FLastCap := AddLabel(FCur, 'Address', FX, FY, 200, False);
  FRemoteAddr := AddLabel(FCur, '', FX, FY + 22, RW - REMOTE_QR - 24 - 110);
  FRemoteAddr.FontSize := 12;
  FBtnCopyAddr := AddButton(FCur, 'Copy', FX + RW - REMOTE_QR - 24 - 100, FY + 4, 100, bkNormal, @RemoteCopyClick);
  FBtnCopyAddr.Hint := 'Copy the address.';
  FBtnCopyAddr.ShowHint := True;
  AddLabel(FCur, 'Code for a new device', FX, FY + 52, 200, False);
  L := AddLabel(FCur, 'Asked once on each phone or tablet.', FX, FY + 74, 230);
  L.FontSize := 12;
  FRemoteCode := AddLabel(FCur, '', FX + RW - REMOTE_QR - 24 - 100 - 10 - 104, FY + 56, 104, False);
  FRemoteCode.FontSize := 18;
  FRemoteCode.Bold := True;
  FRemoteCode.Height := S(32);
  FBtnNewCode := AddButton(FCur, 'New code', FX + RW - REMOTE_QR - 24 - 100, FY + 56, 100, bkNormal, @RemoteNewCodeClick);
  FBtnNewCode.Hint := 'Make a new code. Devices already connected stay connected.';
  FBtnNewCode.ShowHint := True;
  FRemoteStatus := AddLabel(FCur, '', FX, FY + 100, RW - REMOTE_QR - 24);
  FRemoteStatus.FontSize := 12;
  FRemoteQr := TPrefsQr.Create(Self);
  FRemoteQr.Parent := FCur;
  FRemoteQr.SetBounds(S(FX + RW - REMOTE_QR), S(FY), S(REMOTE_QR), S(REMOTE_QR));
  Inc(FY, REMOTE_QR);

  BeginCard(CARD_REMOTE, 'Devices and port', icGlobe, @SumRemote);
  H := TextBlock('Devices', 'Remove ends a device''s access at once.', RW - 2 * CARD_PAD - 130);
  FBtnRemoveDev := AddButton(FCur, 'Remove', FX + RW - 2 * CARD_PAD - 110, FY + 4, 110, bkNormal, @RemoteRemoveClick);
  FBtnRemoveDev.Icon := icTrash;
  Inc(FY, Math.Max(H, 40) + 6);
  FRemoteDevs := TAuListView.Create(Self);
  FRemoteDevs.Parent := FCur;
  FRemoteDevs.ShowHeader := False;
  FRemoteDevs.MultiSelect := False;
  FRemoteDevs.RowMenu := False;
  FRemoteDevs.AutoFit := True;
  FRemoteDevs.AddColumn('Device', 260, 0, True);
  FRemoteDevs.AddColumn('State', 230);
  { the size comes last: the columns are fitted when the list is sized }
  FRemoteDevs.SetBounds(S(FX), S(FY), S(RW - 2 * CARD_PAD), S(REMOTE_LIST_H));
  FRemoteDevs.EmptyText := 'No device yet.';
  FRemoteDevs.BackRole := crPanel;
  FRemoteDevs.OnGetCell := @RemoteCell;
  FRemoteDevs.OnSelChange := @RemoteSel;
  Inc(FY, REMOTE_LIST_H + 12);
  FFirstRow := False;
  FRemotePort := SpinRow('Port', 'Only changed when another program uses this one.',
    REMOTE_MIN_PORT, REMOTE_MAX_PORT);
  FRemotePort.OnChange := @AnyChange;
  EndCard;
  EndPage;

  FRemoteSeen := -1;
  FRemoteTimer := TAuTimer.Create(Self);
  FRemoteTimer.Interval := 1000;
  FRemoteTimer.OnTimer := @RemoteTick;
  FRemoteTimer.Enabled := True;
end;

{ ---- the remote control's part of the Network page ---- }

procedure TPrefsQr.SetText(const V: string);
begin
  if V = FText then Exit;
  FText := V;
  FCode := MakeQrCode(V);
  Invalidate;
end;

procedure TPrefsQr.DoPaint(G: TGfx);
var
  Side, Px, X, Y, Off: Integer;
begin
  G.FillRect(0, 0, Width, Height, ParentBack);
  if (FText = '') or (FCode.Size = 0) then Exit;
  Side := Math.Min(Width, Height);
  G.FillRound(0, 0, Side, Side, S(6), TARGB($FFFFFFFF));
  { four light modules around the code }
  Px := Side div (FCode.Size + 8);
  if Px < 1 then Exit;
  Off := (Side - Px * FCode.Size) div 2;
  for Y := 0 to FCode.Size - 1 do
    for X := 0 to FCode.Size - 1 do
      if QrDark(FCode, X, Y) then
        G.FillRect(Off + X * Px, Off + Y * Px, Px, Px, TARGB($FF000000));
end;

function TPrefsForm.SumRemote: string;
var
  N: Integer;
begin
  N := Length(FRemoteList);
  if N = 0 then Result := 'No device yet'
  else if N = 1 then Result := '1 device'
  else Result := IntToStr(N) + ' devices';
  Result := Result + '  •  Port ' + IntToStr(FRemotePort.Value);
end;

{ the address, the code, the state and the devices as they are now. The
  screenshots show made-up ones. }
procedure TPrefsForm.RemoteRefresh(AForce: Boolean);
var
  Addr, Code, Status: string;
  Port, Ver, I: Integer;
  State: TRemoteState;
begin
  if PrefsDemoDevices then
  begin
    Addr := 'http://192.168.1.20:8080/';
    Code := '482913';
    Status := 'Running. Scan the code with the camera, or type the address.';
    Ver := 0;
    if FRemoteSeen <> Ver then
    begin
      SetLength(FRemoteList, 2);
      FRemoteList[0].Id := '1';
      FRemoteList[0].Name := 'Android phone';
      FRemoteList[0].Connections := 1;
      FRemoteList[0].LastUsed := 0;
      FRemoteList[1].Id := '2';
      FRemoteList[1].Name := 'Android tablet';
      FRemoteList[1].Connections := 0;
      FRemoteList[1].LastUsed := EncodeDate(2026, 11, 28) + EncodeTime(20, 15, 0, 0);
    end;
  end
  else
  begin
    State := RemoteState;
    { the address the running server has; without one, the address it would get }
    Port := RemoteServerPort;
    if (Port = 0) or (State <> rsRunning) then Port := FRemotePort.Value;
    Addr := RemoteAddressText(Port);
    Code := RemoteAccess.Code;
    case State of
      rsRunning:
        if not FRemoteOn.Checked then Status := 'Running. Stops with OK or Apply.'
        else if Addr = '' then Status := 'Running, but this PC has no address in a home network.'
        else Status := 'Running. Scan the code with the camera, or type the address.';
      rsStarting: Status := 'Starting...';
      rsPortInUse, rsFailed:
        if FRemoteOn.Checked then Status := RemoteError + ' Change the port, then OK or Apply.'
        else Status := 'Off.';
    else
      if FRemoteOn.Checked then Status := 'Off. Starts with OK or Apply.' else Status := 'Off.';
    end;
    Ver := RemoteAccess.Version;
    if (Ver <> FRemoteSeen) or AForce then FRemoteList := RemoteAccess.Devices;
  end;
  if Addr = '' then FRemoteAddr.Caption := 'No address' else FRemoteAddr.Caption := Addr;
  FBtnCopyAddr.Enabled := Addr <> '';
  FRemoteQr.Text := Addr;
  if Length(Code) = 6 then FRemoteCode.Caption := Copy(Code, 1, 3) + ' ' + Copy(Code, 4, 3)
  else FRemoteCode.Caption := Code;
  FRemoteStatus.Caption := Status;
  if (Ver <> FRemoteSeen) or AForce then
  begin
    FRemoteSeen := Ver;
    FRemoteDevs.RowCount := Length(FRemoteList);
    FRemoteDevs.Invalidate;
    for I := 0 to High(FCards) do FCards[I].Head.Invalidate;
  end;
  FBtnRemoveDev.Enabled := (FRemoteDevs.FocusedRow >= 0) and (FRemoteDevs.FocusedRow <= High(FRemoteList))
    and FRemoteDevs.Selected[FRemoteDevs.FocusedRow];
end;

procedure TPrefsForm.RemoteTick(Sender: TObject);
begin
  RemoteRefresh(False);
end;

procedure TPrefsForm.RemoteCell(Sender: TObject; Row, Col: Integer; var AText: string);
begin
  if (Row < 0) or (Row > High(FRemoteList)) then Exit;
  if Col = 0 then AText := FRemoteList[Row].Name
  else if FRemoteList[Row].Connections > 0 then AText := 'Connected'
  else if FRemoteList[Row].LastUsed > 0 then
    AText := 'Last used ' + FormatDateTime('d mmm yyyy, hh:nn', FRemoteList[Row].LastUsed)
  else AText := 'Not used yet';
end;

procedure TPrefsForm.RemoteSel(Sender: TObject);
begin
  RemoteRefresh(False);
end;

procedure TPrefsForm.RemoteCopyClick(Sender: TObject);
begin
  if FRemoteQr.Text <> '' then Clipboard.AsText := FRemoteQr.Text;
end;

{ at once, not with OK: a code that was read by someone it was not meant for
  must stop working now }
procedure TPrefsForm.RemoteNewCodeClick(Sender: TObject);
begin
  if PrefsDemoDevices then Exit;
  RemoteAccess.NewCode;
  RemoteRefresh(True);
end;

{ at once as well: the device loses its connection within a moment }
procedure TPrefsForm.RemoteRemoveClick(Sender: TObject);
var
  R: Integer;
begin
  R := FRemoteDevs.FocusedRow;
  if PrefsDemoDevices or (R < 0) or (R > High(FRemoteList)) then Exit;
  RemoteAccess.Remove(FRemoteList[R].Id);
  FRemoteDevs.ClearSelection;
  RemoteRefresh(True);
end;

procedure TPrefsForm.BuildShortcuts;
begin
  NewPage('Shortcuts', icKey);
  FShortcuts := TAuListView.Create(Self);
  FShortcuts.Parent := FCur;
  FShortcuts.SetBounds(S(X0), S(FY + 4), S(RW), S(DLG_H - BOTTOM_H - FY - 28));
  FShortcuts.AddColumn('Keys', 230);
  FShortcuts.AddColumn('Action', 300, 0, True);
  FShortcuts.AutoFit := True;
  FShortcuts.RowMenu := False;
  FShortcuts.MultiSelect := False;
  FShortcuts.BackRole := crCard;
  FShortcuts.OnGetCell := @ShortcutCell;
  FShortcuts.RowCount := Length(SHORTCUTS);
  Inc(FY, DLG_H - BOTTOM_H - FY - 24);
  EndPage;
end;

{ ---- values ---- }

procedure TPrefsForm.LoadValues;
var
  D: TAppSettingsData;
  I: Integer;
begin
  D := FData;
  { library }
  FFolderList.RowCount := FFolders.Count;
  FWatch.Checked := D.WatchFolders;
  FRescan.Checked := D.AutoRescanLibrary;
  FCueFiles.Checked := D.ReadCueFiles;
  SelectOption(FCuePage, CUE_CODE_PAGE_OPTIONS, IntToStr(D.CueCodePage));
  SelectOption(FDblClick, DBLCLICK_OPTIONS, IntToStr(D.DoubleClickAction));
  FAccordion.Checked := D.AccordionEnabled;
  FCursorFollows.Checked := D.CursorFollowsPlayback;
  FStickyHeaders.Checked := D.StickyHeaders;
  FCompactRows.Checked := D.CompactRows;
  { output }
  FWasapiId := D.WasapiDeviceID;
  FAsioId := D.AsioDriverID;
  FApi.ItemIndex := EnsureRange(D.OutputApi, 0, 1);
  FillDevices;
  FDoP.Checked := D.Audio.UseDoP;
  FDsdLowPass.Checked := D.Audio.DsdLowPassFilter;
  SelectOption(FDsdGain, DSD_GAIN_OPTIONS, IntToStr(D.Audio.DsdToPcmGain));
  SelectOption(FPcmBuffer, BUFFER_SIZE_OPTIONS, IntToStr(D.Audio.PCMBufferMs));
  SelectOption(FStartSilence, START_SILENCE_OPTIONS, IntToStr(D.Audio.StartSilenceMs));
  SelectOption(FDsdBuffer, BUFFER_SIZE_OPTIONS, IntToStr(D.Audio.DSDBufferMs));
  { resampler }
  FResample.Checked := D.Audio.ResamplePCM;
  SelectOption(FTarget44, TARGET_RATE_44_OPTIONS, IntToStr(D.Audio.TargetSampleRate44));
  SelectOption(FTarget48, TARGET_RATE_48_OPTIONS, IntToStr(D.Audio.TargetSampleRate48));
  SelectOption(FBypass, BYPASS_THRESH_OPTIONS, IntToStr(D.Audio.BypassThreshold));
  FNoDsdResample.Checked := D.Audio.DisableResampleForDSD;
  SelectOption(FQuality, RESAMPLE_QUAL_OPTIONS, IntToStr(D.Audio.ResampleQuality));
  SelectOption(FUpPhase, PHASE_OPTIONS, IntToStr(D.Audio.UpsamplePhase));
  SelectOption(FDownPhase, PHASE_OPTIONS, IntToStr(D.Audio.DownsamplePhase));
  FBandwidth.ItemIndex := EnsureRange(D.Audio.ResampleBandWidthIndex, 0, FBandwidth.Items.Count - 1);
  FAntiAlias.ItemIndex := EnsureRange(D.Audio.ResampleAntiAliasIndex, 0, FAntiAlias.Items.Count - 1);
  { volume }
  FLockVolume.Checked := D.Audio.VolumeLocked;
  SelectOption(FReplayGain, REPLAYGAIN_OPTIONS, IntToStr(D.Audio.ReplayGainMode));
  if D.Audio.AutoHeadroom then
    SelectOption(FPreamp, HEADROOM_OPTIONS, HEADROOM_AUTO)
  else
    SelectOption(FPreamp, HEADROOM_OPTIONS, IntToStr(Round(D.Audio.PreampDB)));
  FSoftClip.Checked := D.Audio.EnableSoftClipping;
  { appearance }
  FTheme.ItemIndex := Ord(ThemeMode);
  FAccent.ItemIndex := AccentIndex;
  FAnimations.Checked := D.Animations;
  FGpuPaint.Checked := D.GpuPaint;
  FTextSize.ItemIndex := 1;
  for I := 0 to High(TEXT_SIZES) do
    if D.UIFontSize >= TEXT_SIZES[I] - 4 then FTextSize.ItemIndex := I;
  FLibFont.Value := EnsureRange(D.LibraryFontSize, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  FPlFont.Value := EnsureRange(D.PlaylistFontSize, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  SelectOption(FTileSize, TILE_SIZE_OPTIONS, IntToStr(D.LibraryTileSize));
  SelectOption(FGrouping, GROUPING_MODE_OPTIONS, IntToStr(D.DefaultGroupingMode));
  FHeaderFmt.Format := D.DefaultHeaderFormat;
  FTrackFmt.Format := D.DefaultTrackFormat;
  FShowArtist.Checked := D.ShowLibArtist;
  FShowComposer.Checked := D.ShowLibComposer;
  FShowAlbum.Checked := D.ShowLibAlbum;
  FShowGenre.Checked := D.ShowLibGenre;
  FPeakMeter.Checked := D.ShowPeakmeter;
  { system }
  FAffinity.Checked := D.Audio.OptimizeAffinity;
  FMMCSS.Checked := D.Audio.EnableMMCSS;
  FHighRes.Checked := D.Audio.UseHighResTimer;
  FKeepAwake.Checked := D.Audio.KeepDrivesAwake;
  SelectOption(FRgThreads, RG_THREADS_OPTIONS, IntToStr(D.RGScanThreads));
  FAlwaysLog.Checked := D.AlwaysSaveLog;
  FCheckUpdates.Checked := D.CheckUpdatesAtStart;
  FLastFmKey.Text := D.LastFmApiKey;
  FRemoteOn.Checked := D.RemoteEnabled or PrefsDemoDevices;
  FRemotePort.Value := EnsureRange(D.RemotePort, REMOTE_MIN_PORT, REMOTE_MAX_PORT);
  RemoteRefresh(True);
  EnableControls;
  UpdateLibraryButtons;
end;

{ only the settings of the dialog are written into D }
procedure TPrefsForm.StoreValues(var D: TAppSettingsData);
begin
  { library }
  D.WatchFolders := FWatch.Checked;
  D.AutoRescanLibrary := FRescan.Checked;
  D.ReadCueFiles := FCueFiles.Checked;
  D.CueCodePage := OptionInt(FCuePage, CUE_CODE_PAGE_OPTIONS, 0);
  D.DoubleClickAction := OptionInt(FDblClick, DBLCLICK_OPTIONS, 0);
  D.AccordionEnabled := FAccordion.Checked;
  D.CursorFollowsPlayback := FCursorFollows.Checked;
  D.StickyHeaders := FStickyHeaders.Checked;
  D.CompactRows := FCompactRows.Checked;
  { output }
  D.OutputApi := SelectedApi;
  D.WasapiDeviceID := FWasapiId;
  D.AsioDriverID := FAsioId;
  D.Audio.UseDoP := FDoP.Checked;
  D.Audio.DsdLowPassFilter := FDsdLowPass.Checked;
  D.Audio.DsdToPcmGain := OptionInt(FDsdGain, DSD_GAIN_OPTIONS, 6);
  D.Audio.PCMBufferMs := OptionInt(FPcmBuffer, BUFFER_SIZE_OPTIONS, 250);
  D.Audio.StartSilenceMs := OptionInt(FStartSilence, START_SILENCE_OPTIONS, 0);
  D.Audio.DSDBufferMs := OptionInt(FDsdBuffer, BUFFER_SIZE_OPTIONS, 500);
  { resampler }
  D.Audio.ResamplePCM := FResample.Checked;
  D.Audio.TargetSampleRate44 := OptionInt(FTarget44, TARGET_RATE_44_OPTIONS, 176400);
  D.Audio.TargetSampleRate48 := OptionInt(FTarget48, TARGET_RATE_48_OPTIONS, 192000);
  D.Audio.BypassThreshold := OptionInt(FBypass, BYPASS_THRESH_OPTIONS, 0);
  D.Audio.DisableResampleForDSD := FNoDsdResample.Checked;
  D.Audio.ResampleQuality := OptionInt(FQuality, RESAMPLE_QUAL_OPTIONS, 2);
  D.Audio.UpsamplePhase := OptionInt(FUpPhase, PHASE_OPTIONS, 1);
  D.Audio.DownsamplePhase := OptionInt(FDownPhase, PHASE_OPTIONS, 2);
  if FBandwidth.ItemIndex >= 0 then D.Audio.ResampleBandWidthIndex := FBandwidth.ItemIndex;
  if FAntiAlias.ItemIndex >= 0 then D.Audio.ResampleAntiAliasIndex := FAntiAlias.ItemIndex;
  { volume }
  D.Audio.VolumeLocked := FLockVolume.Checked;
  D.Audio.ReplayGainMode := OptionInt(FReplayGain, REPLAYGAIN_OPTIONS, 0);
  { Automatic: no fixed preamp }
  D.Audio.AutoHeadroom := OptionValue(FPreamp, HEADROOM_OPTIONS, HEADROOM_AUTO) = HEADROOM_AUTO;
  if D.Audio.AutoHeadroom then
    D.Audio.PreampDB := 0
  else
    D.Audio.PreampDB := OptionInt(FPreamp, HEADROOM_OPTIONS, 0);
  D.Audio.EnableSoftClipping := FSoftClip.Checked;
  { appearance }
  D.ThemeMode := EnsureRange(FTheme.ItemIndex, 0, 2);
  D.Accent := EnsureRange(FAccent.ItemIndex, 0, AccentCount - 1);
  D.Animations := FAnimations.Checked;
  D.GpuPaint := FGpuPaint.Checked;
  D.DarkMode := ThemeIsDark;
  D.UIFontSize := TEXT_SIZES[EnsureRange(FTextSize.ItemIndex, 0, High(TEXT_SIZES))];
  D.LibraryFontSize := EnsureRange(FLibFont.Value, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  D.PlaylistFontSize := EnsureRange(FPlFont.Value, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  D.LibraryTileSize := OptionInt(FTileSize, TILE_SIZE_OPTIONS, 2);
  D.DefaultGroupingMode := OptionInt(FGrouping, GROUPING_MODE_OPTIONS, 0);
  { with no field chosen: the plain album or title }
  D.DefaultHeaderFormat := FHeaderFmt.Format;
  if D.DefaultHeaderFormat = '' then D.DefaultHeaderFormat := FMT_DEFAULT[fkHeader];
  D.DefaultTrackFormat := FTrackFmt.Format;
  if D.DefaultTrackFormat = '' then D.DefaultTrackFormat := FMT_DEFAULT[fkTrack];
  D.ShowLibArtist := FShowArtist.Checked;
  D.ShowLibComposer := FShowComposer.Checked;
  D.ShowLibAlbum := FShowAlbum.Checked;
  D.ShowLibGenre := FShowGenre.Checked;
  D.ShowPeakmeter := FPeakMeter.Checked;
  { system }
  D.Audio.OptimizeAffinity := FAffinity.Checked;
  D.Audio.EnableMMCSS := FMMCSS.Checked;
  D.Audio.UseHighResTimer := FHighRes.Checked;
  D.Audio.KeepDrivesAwake := FKeepAwake.Checked;
  D.RGScanThreads := OptionInt(FRgThreads, RG_THREADS_OPTIONS, 1);
  D.AlwaysSaveLog := FAlwaysLog.Checked;
  D.CheckUpdatesAtStart := FCheckUpdates.Checked;
  D.LastFmApiKey := Trim(FLastFmKey.Text);
  D.RemoteEnabled := FRemoteOn.Checked;
  D.RemotePort := EnsureRange(FRemotePort.Value, REMOTE_MIN_PORT, REMOTE_MAX_PORT);
end;

{ the settings that depend on another one }
procedure TPrefsForm.EnableControls;
var
  R, V: Boolean;
begin
  R := FResample.Checked;
  SetRowEnabled(FTarget44, R);
  SetRowEnabled(FTarget48, R);
  SetRowEnabled(FBypass, R);
  SetRowEnabled(FNoDsdResample, R);
  SetRowEnabled(FQuality, R);
  SetRowEnabled(FUpPhase, R);
  SetRowEnabled(FDownPhase, R);
  SetRowEnabled(FBandwidth, R);
  SetRowEnabled(FAntiAlias, R);
  V := not FLockVolume.Checked;
  SetRowEnabled(FReplayGain, V);
  SetRowEnabled(FSoftClip, V);
  SetRowEnabled(FDsdGain, not FDoP.Checked);
  SetRowEnabled(FDsdLowPass, not FDoP.Checked);
  ShowTargetNote(FTarget44, TARGET_RATE_44_OPTIONS, TARGET_NOTE_44);
  ShowTargetNote(FTarget48, TARGET_RATE_48_OPTIONS, TARGET_NOTE_48);
end;

procedure TPrefsForm.ShowTargetNote(ABox: TAuCombo; const AOpts: array of TFormatDef; const AText: string);
var
  I: Integer;
  Warn: Boolean;
begin
  { DSD512: the modulator runs at 22 million samples a second for each
    channel, twice the work of DSD256 }
  Warn := ABox.Enabled and (DsdTargetMultiple(OptionInt(ABox, AOpts, 0)) >= 512);
  for I := 0 to High(FRows) do
    if (FRows[I].Ctrl = ABox) and (FRows[I].Desc <> nil) then
    begin
      if Warn then
      begin
        FRows[I].Desc.Caption := TARGET_NOTE_WARNING;
        FRows[I].Desc.TextRole := crWarn;
      end
      else
      begin
        FRows[I].Desc.Caption := AText;
        if ABox.Enabled then FRows[I].Desc.TextRole := crTextDim else FRows[I].Desc.TextRole := crTextFaint;
      end;
      FRows[I].Desc.Invalidate;
    end;
end;

function TPrefsForm.SelectedApi: Integer;
begin
  Result := EnsureRange(FApi.ItemIndex, 0, 1);
end;

{ the devices of the chosen interface; the configured device stays listed
  under its name when it is switched off or unplugged }
procedure TPrefsForm.FillDevices;
var
  L: TStringList;
  I, P, DefIdx, Sel: Integer;
  Id, DevName: string;
begin
  FDevice.Items.Clear;
  FDevIds.Clear;
  L := TStringList.Create;
  try
    DefIdx := -1;
    if PrefsDemoDevices then
    begin
      if SelectedApi = 1 then L.Add('USB Audio ASIO Driver|demo') else L.Add('Speakers (USB Audio DAC)|demo');
      Id := 'demo';
    end
    else if SelectedApi = 1 then
    begin
      TAudioEngine.EnumerateAsioDevices(L);
      Id := FAsioId;
    end
    else
    begin
      TPlaybackManager.EnumerateDevices(L, DefIdx);
      Id := FWasapiId;
    end;
    Sel := -1;
    for I := 0 to L.Count - 1 do
    begin
      P := Pos('|', L[I]);
      if P = 0 then Continue;
      DevName := Copy(L[I], 1, P - 1);
      if SelectedApi = 0 then DevName := CleanDeviceName(DevName);
      FDevice.Items.Add(DevName);
      FDevIds.Add(Trim(Copy(L[I], P + 1, MaxInt)));
      if SameText(FDevIds[FDevIds.Count - 1], Id) then Sel := FDevIds.Count - 1;
    end;
    if (Sel < 0) and (Id <> '') then
    begin
      DevName := DeviceNameForID(SelectedApi, Id);
      FDevice.Items.Add(DevName);
      FDevIds.Add(Id);
      Sel := FDevIds.Count - 1;
    end;
    if Sel < 0 then
    begin
      if (DefIdx >= 0) and (DefIdx < FDevIds.Count) then Sel := DefIdx
      else if FDevIds.Count > 0 then Sel := 0;
    end;
    if FDevice.Items.Count = 0 then
    begin
      if SelectedApi = 1 then FDevice.Items.Add('No ASIO driver installed')
      else FDevice.Items.Add('No audio device found');
      FDevIds.Add('');
      Sel := 0;
    end;
    FDevice.ItemIndex := -1;
    FDevice.ItemIndex := Sel;
    DeviceChange(nil);
  finally
    L.Free;
  end;
end;

{ ---- events ---- }

procedure TPrefsForm.NavCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single; var Handled: Boolean);
var
  C: TARGB;
begin
  Handled := True;
  if (Row < 0) or (Row > High(FNavCaptions)) then Exit;
  if FNav.Selected[Row] then C := clAccentText else C := clTextDim;
  DrawIcon(G, FNavIcons[Row], X + S(20), Y + H / 2, S(17), C);
  if FNav.Selected[Row] then C := clText;
  G.Text(FNavCaptions[Row], X + S(42), Y, W - S(46), H, UIFont(13.5, FNav.Selected[Row]), C, 0, 1);
end;

{ what typing the first letters is matched against: the page's name, and a
  library folder's last part (every path begins with a drive) }
function TPrefsForm.NavRowName(Sender: TObject; Row: Integer): string;
begin
  if (Row >= 0) and (Row <= High(FNavCaptions)) then Result := FNavCaptions[Row] else Result := '';
end;

function TPrefsForm.FolderRowName(Sender: TObject; Row: Integer): string;
begin
  if (Row >= 0) and (Row < FFolders.Count) then Result := ExtractFileName(ExcludeTrailingPathDelimiter(FFolders[Row]))
  else Result := '';
end;

procedure TPrefsForm.NavSel(Sender: TObject);
var
  I, P: Integer;
begin
  P := FNav.FocusedRow;
  if (P < 0) or (P > High(FPages)) or not FNav.Selected[P] then Exit;
  if FPages[P].Visible then Exit;
  for I := 0 to High(FPages) do FPages[I].Visible := I = P;
  FBtnReset.Enabled := PageHasSettings(P);
  { the new page fades in, moving up a little }
  EntranceFade(FPages[P], S(12));
end;

{ Enter on the page list: OK (the list itself has no use for it) }
{ Enter or a double click on a page's name: into the page, on its first
  setting. The window stays open (Enter in a list never runs the default
  button). }
procedure TPrefsForm.NavActivate(Sender: TObject; Row: Integer);
begin
  GoToPage(Row, '', False);
  SelectNext(FNav, True, True);
end;

{ The settings of the page in view back to their defaults, in the dialog
  only: OK or Apply puts them to work, Cancel drops them. }
procedure TPrefsForm.ResetPageClick(Sender: TObject);
var
  P: Integer;
  Def: TAppSettingsData;
begin
  P := CurrentPage;
  if not PageHasSettings(P) then Exit;
  if AuMessage(Format('Set the settings of the page "%s" back to their defaults?', [FNavCaptions[P]]) +
       LineEnding + LineEnding +
       'The output device, the library folders and the Last.fm key are kept. ' +
       'Nothing changes until OK or Apply is clicked.', amQuestion, abYesNo, TITLE_PREFERENCES) <> mrYes then Exit;
  StoreValues(FData);
  Def := AppSettings.DefaultData;
  CopyPageDefaults(P, Def, FData);
  LoadValues;
  { the theme and the accent are shown at once, as when they are picked }
  if P = PREFS_APPEARANCE then
  begin
    FTheme.ItemIndex := EnsureRange(Def.ThemeMode, 0, 2);
    FAccent.ItemIndex := EnsureRange(Def.Accent, 0, AccentCount - 1);
    ThemePreview(nil);
  end;
  AnyChange(nil);
end;

{ The settings are put to work while the dialog stays open. What was applied
  stays when the dialog is then cancelled. }
procedure TPrefsForm.ApplyClick(Sender: TObject);
begin
  StoreValues(AppSettings.Data);
  FData := AppSettings.Data;
  FOrigTheme := Ord(ThemeMode);
  FOrigAccent := AccentIndex;
  if Assigned(FOnApply) then FOnApply(FFolders);
end;

procedure TPrefsForm.AnyChange(Sender: TObject);
var
  I: Integer;
begin
  if (Sender = FResample) or (Sender = FLockVolume) or (Sender = FDoP) or (Sender = FTarget44) or
     (Sender = FTarget48) then EnableControls;
  { the cards' summary lines show the settings }
  for I := 0 to High(FCards) do FCards[I].Head.Invalidate;
end;

procedure TPrefsForm.ApiChange(Sender: TObject);
begin
  FillDevices;
end;

procedure TPrefsForm.DeviceChange(Sender: TObject);
var
  Id: string;
begin
  if (FDevice.ItemIndex < 0) or (FDevice.ItemIndex >= FDevIds.Count) then Exit;
  Id := FDevIds[FDevice.ItemIndex];
  if Id = '' then Exit;
  if SelectedApi = 1 then FAsioId := Id else FWasapiId := Id;
end;

procedure TPrefsForm.ThemePreview(Sender: TObject);
begin
  SetTheme(TAuThemeMode(EnsureRange(FTheme.ItemIndex, 0, 2)), FAccent.ItemIndex);
end;

procedure TPrefsForm.ShortcutCell(Sender: TObject; Row, Col: Integer; var AText: string);
begin
  if (Row >= 0) and (Row <= High(SHORTCUTS)) and (Col >= 0) and (Col <= 1) then AText := SHORTCUTS[Row, Col];
end;

{ the folder with an icon; network folders say that they are not watched }
procedure TPrefsForm.FolderCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single;
  var Handled: Boolean);
var
  F, FS: TGfxFont;
  NoteW: Single;
  Note: string;
  C: TARGB;
begin
  if (Row < 0) or (Row >= FFolders.Count) then Exit;
  Handled := True;
  if FFolderList.Enabled then C := clText else C := clTextFaint;
  DrawIcon(G, icFolder, X + S(14), Y + H / 2, S(16), clTextDim);
  F := UIFont(13);
  NoteW := 0;
  if IsNetworkFolder(FFolders[Row]) then
  begin
    FS := UIFont(11.5);
    Note := 'network - not watched';
    NoteW := TextWidth(Note, FS) + S(8);
    G.Text(Note, X + W - NoteW, Y, NoteW - S(4), H, FS, clTextFaint, 2, 1);
  end;
  G.Text(FFolders[Row], X + S(30), Y, W - S(34) - NoteW, H, F, C, 0, 1);
end;

procedure TPrefsForm.FolderSel(Sender: TObject);
begin
  UpdateLibraryButtons;
end;

{ Explorer at the first selected library folder }
procedure TPrefsForm.OpenFolderClick(Sender: TObject);
var
  Sel: TIntegerArray;
begin
  Sel := FFolderList.SelectedRows;
  if (Length(Sel) = 0) or (Sel[0] < 0) or (Sel[0] >= FFolders.Count) then Exit;
  OpenFolderWithWindow(Self, IncludeTrailingPathDelimiter(FFolders[Sel[0]]));
end;

procedure TPrefsForm.FolderContext(Sender: TObject; Row: Integer; ScreenPt: TPoint);
begin
  if FFolderList.SelCount = 0 then Exit;
  FFolderMenu.Free;
  FFolderMenu := TAuMenu.Create;
  FFolderMenu.Add('Open folder...', @OpenFolderClick, icFolder);
  FFolderMenu.Popup(ScreenPt.X, ScreenPt.Y);
end;

procedure TPrefsForm.FolderKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if FScanning then Exit;
  if (Key = VK_DELETE) and (Shift = []) then
  begin
    Key := 0;
    RemoveFolderClick(nil);
  end
  else if (Key = VK_INSERT) and (Shift = []) then
  begin
    Key := 0;
    AddFolderClick(nil);
  end;
end;

{ Remove works on the selected folders; Scan Now and Repair always on all of
  them, so they only need a folder (not FLibrary <> nil, which
  ShowPreferences sets after the constructor: they would
  stay off until the first selection change) }
procedure TPrefsForm.UpdateLibraryButtons;
begin
  FFolderList.Enabled := not FScanning;
  FBtnAdd.Enabled := not FScanning;
  FBtnRemove.Enabled := (not FScanning) and (FFolderList.SelCount > 0);
  if FBtnOpenFolder <> nil then FBtnOpenFolder.Enabled := FFolderList.SelCount > 0;
  FBtnScan.Enabled := (not FScanning) and (FFolders.Count > 0);
  FBtnRepair.Enabled := (not FScanning) and (FFolders.Count > 0);
  FFolderList.Invalidate;
end;

procedure TPrefsForm.AddFolderClick(Sender: TObject);
var
  Dir, D, Existing: string;
  I: Integer;
begin
  Dir := '';
  if FFolders.Count > 0 then Dir := FFolders[FFolders.Count - 1];
  if not AuPickFolder('Add a library folder', Dir) then Exit;
  D := IncludeTrailingPathDelimiter(Dir);
  { a folder inside a library folder is already part of it }
  for I := 0 to FFolders.Count - 1 do
  begin
    Existing := IncludeTrailingPathDelimiter(FFolders[I]);
    if SameText(Copy(D, 1, Length(Existing)), Existing) then
    begin
      AuMessage('"' + Dir + '" is already in the library: it is inside "' + FFolders[I] + '".',
        amInfo, abOK, TITLE_PREFERENCES);
      Exit;
    end;
  end;
  { folders inside the new one are taken over by it }
  for I := FFolders.Count - 1 downto 0 do
    if SameText(Copy(IncludeTrailingPathDelimiter(FFolders[I]), 1, Length(D)), D) then
      FFolders.Delete(I);
  FFolders.Add(ExcludeTrailingPathDelimiter(Dir));
  FFolderList.RowCount := FFolders.Count;
  FFolderList.SelectOnly(FFolders.Count - 1);
  FFolderList.Changed;
  UpdateLibraryButtons;
end;

procedure TPrefsForm.RemoveFolderClick(Sender: TObject);
var
  Sel: TIntegerArray;
  I: Integer;
begin
  Sel := FFolderList.SelectedRows;
  if Length(Sel) = 0 then Exit;
  for I := High(Sel) downto 0 do
    if (Sel[I] >= 0) and (Sel[I] < FFolders.Count) then FFolders.Delete(Sel[I]);
  FFolderList.ClearSelection;
  FFolderList.RowCount := FFolders.Count;
  FFolderList.Changed;
  UpdateLibraryButtons;
end;

function FoldersTakenOut(AStored, AEdited: TStrings): string;
var
  I, J: Integer;
  Old, Now: string;
  Held: Boolean;
begin
  Result := '';
  for I := 0 to AStored.Count - 1 do
  begin
    Old := IncludeTrailingPathDelimiter(AStored[I]);
    Held := False;
    for J := 0 to AEdited.Count - 1 do
    begin
      Now := IncludeTrailingPathDelimiter(AEdited[J]);
      if SameText(Copy(Old, 1, Length(Now)), Now) then Held := True;
    end;
    if not Held then
    begin
      if Result <> '' then Result := Result + sLineBreak;
      Result := Result + AStored[I];
    end;
  end;
end;

procedure PrefsClickScan(AForm: TAuForm; ALibrary: TLibraryManager; AOnScan: TPrefsScanEvent);
begin
  if not (AForm is TPrefsForm) then Exit;
  TPrefsForm(AForm).FLibrary := ALibrary;
  TPrefsForm(AForm).FOnScan := AOnScan;
  TPrefsForm(AForm).ScanClick(nil);
end;

procedure ChooseResampleRate(ARate: Integer; AForm: TAuForm);
var
  F: TPrefsForm;
begin
  AppSettings.Data.Audio.ResamplePCM := True;
  if SampleRateFamily(ARate) = RATE_FAMILY_44K then AppSettings.Data.Audio.TargetSampleRate44 := ARate
  else AppSettings.Data.Audio.TargetSampleRate48 := ARate;
  if AForm is TPrefsForm then F := TPrefsForm(AForm) else F := GPrefs;
  if F <> nil then F.TakeResampling(ARate);
end;

{ The dialog shows resampling as on and ARate as the target of its family,
  whatever its controls said: a setting decided outside the dialog while it
  is open. The other settings on the page stay as they were edited. }
procedure TPrefsForm.TakeResampling(ARate: Integer);
begin
  FResample.Checked := True;
  FData.Audio.ResamplePCM := True;
  if SampleRateFamily(ARate) = RATE_FAMILY_44K then
  begin
    SelectOption(FTarget44, TARGET_RATE_44_OPTIONS, IntToStr(ARate));
    FData.Audio.TargetSampleRate44 := ARate;
  end
  else
  begin
    SelectOption(FTarget48, TARGET_RATE_48_OPTIONS, IntToStr(ARate));
    FData.Audio.TargetSampleRate48 := ARate;
  end;
  AnyChange(FResample);
end;

procedure PrefsStoreValues(AForm: TAuForm);
begin
  if AForm is TPrefsForm then TPrefsForm(AForm).StoreValues(AppSettings.Data);
end;

{ Scan now and Repair apply the folder list at once, and Cancel does not
  undo that. Adding a folder that way is what the buttons are for; a folder
  that leaves the library takes its tracks with it, so that is asked first. }
function TPrefsForm.MayApplyFolders: Boolean;
var
  Stored: TStringList;
  Gone: string;
begin
  Stored := TStringList.Create;
  try
    FLibrary.GetScanFolders(Stored);
    Gone := FoldersTakenOut(Stored, FFolders);
  finally
    Stored.Free;
  end;
  if Gone = '' then Exit(True);
  if Assigned(PrefsAskTakeOut) then Exit(PrefsAskTakeOut(Gone));
  Result := ALMessageDlg(TITLE_TAKE_OUT_FOLDERS, SafeFormat(FMT_MSG_TAKE_OUT_FOLDERS, [Gone]),
    BTN_REMOVE_AND_SCAN, BTN_DO_NOT_SCAN, False, mbNo, mkWarning) = mrYes;
end;

{ the folder list is applied at once, then the scan starts }
procedure TPrefsForm.ScanClick(Sender: TObject);
begin
  if (FLibrary = nil) or not Assigned(FOnScan) or FScanning then Exit;
  if not MayApplyFolders then Exit;
  ScanStatus(STATUS_SCANNING_FULL);
  FOnScan(FFolders, False);
  if not FLibrary.IsScanning then ScanStatus('');
end;

procedure TPrefsForm.RepairClick(Sender: TObject);
begin
  if (FLibrary = nil) or not Assigned(FOnScan) or FScanning then Exit;
  if not MayApplyFolders then Exit;
  if ALMessageDlg(TITLE_REPAIR_LIBRARY, MSG_REPAIR_LIBRARY_CONFIRM, [mbYes, mbNo], mbNo, mkWarning) <> mrYes then
    Exit;
  ScanStatus(STATUS_SCANNING_FULL);
  FOnScan(FFolders, True);
  if not FLibrary.IsScanning then ScanStatus('');
end;

procedure TPrefsForm.ScanStatus(const AText: string);
begin
  FScanning := AText <> '';
  FStatus.Caption := AText;
  UpdateLibraryButtons;
end;

end.
