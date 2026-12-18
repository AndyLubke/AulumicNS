unit uSettingsManager;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - uSettingsManager
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Loads and saves all application settings to and from the .ini file.
  =============================================================================}

interface

uses
  Classes, SysUtils, IniFiles, Forms, uPlaybackManager, uTonePresets, uEqStore;

type
  TWorkAreas = array of TRect;

{ Puts a window wholly on one monitor. AAreas are the work areas of the
  monitors (the screen without the taskbar). The window goes to the one it
  covers most, or - when it is on none of them, a monitor that is gone - to
  the nearest; it is made as small as that area when it is larger, and moved
  so that all of it is inside. A window that is inside an area already is
  not touched. Without areas nothing happens. }
procedure FitWindowToWorkAreas(const AAreas: array of TRect; var ALeft, ATop, AWidth, AHeight: Integer);
{ the work areas of the monitors as they are now }
function MonitorWorkAreas: TWorkAreas;

function SettingsAdjust(aNum, aMin, aMax : integer) : integer;
{ The size (96-DPI units) a tool window opens with: the
  remembered one (0 = ADefW / ADefH), at most 92 % of the work area at the
  current scaling }
procedure ToolWindowSize(ARememberedW, ARememberedH, ADefW, ADefH: Integer; out W, H: Integer);
{ the same for a work area of AAreaW x AAreaH pixels at the scaling AScale }
procedure ToolWindowSizeFor(AAreaW, AAreaH: Integer; AScale: Double;
  ARememberedW, ARememberedH, ADefW, ADefH: Integer; out W, H: Integer);
{ The main window's remembered rectangle (pixels) for a start at another
  scaling than the one it was stored at: its size follows the scaling, is at
  least AMinW x AMinH, and the whole is put onto a monitor again. Nothing
  changes when the two scalings are the same or one of them is not known. }
procedure RescaleRememberedWindow(const AAreas: array of TRect; AStoredDpi, ANowDpi, AMinW, AMinH: Integer;
  var ALeft, ATop, AWidth, AHeight: Integer);
{ A window's left or top edge as it is stored: the one value that means "no
  place remembered" is stored as the pixel beside it. }
function PlaceToStore(AValue: Integer): Integer;
// Tone settings written with three bands - the Mid
// setting goes to the band that has its frequency among the five (below
// 800 Hz: low mid, from 3 kHz: high mid), and the Mid band is flat at 1 kHz
procedure MoveThreeBandMid(var AMidHz, AMidDB, ALowMidHz, ALowMidDB, AHighMidHz, AHighMidDB: Integer);
// The Last.fm API key in a key file: its first line that is not empty and
// not a comment (# or ;), when that is 16 to 64 letters and digits; else ''.
// A missing, unreadable or oversized file gives '' as well.
function ReadLastFmKeyFile(const AFile: string): string;

// True when the settings file must be replaced by its backup before it is
// read: it is missing or damaged (empty / truncated by a crash) and the backup
// is good. A file that only cannot be opened - another program holds it - is
// not damaged: it is given a second to become free and is never replaced.
function IniNeedsItsBackup(const AIniPath, ABackupPath: string): Boolean;
// Whether a settings file is whole: it reads as an ini file and, when it
// names the build that wrote it, ends with its end marker.
function IniFileLooksValid(const APath: string): Boolean;

// Writes AIni to AIniPath through a temporary file that takes the place of
// the settings file in one step; the file there before is first copied to
// <ini>.bak when it is a good one. False with the reason in AError: the
// settings file is then as it was.
function SaveIniAtomic(AIni: TMemIniFile; const AIniPath: string; out AError: string): Boolean;

type

  { TAppSettingsData }

  TAppSettingsData = record
    // --- UI & WINDOW SETTINGS ---
    WinLeft             : integer;
    WinTop              : integer;
    WinWidth            : integer;
    WinHeight           : integer;
    WinDpi              : integer;   // the scaling the size was stored at (0: not known)
    WinState            : TWindowState;
    TopPanelHeight      : integer;
    LeftPanelWidth      : integer;
    LeftPanelWidthTiles : integer;   // the library pane's width with tiles (0: as with the tree)
    ToneWinLeft         : integer;
    ToneWinTop          : integer;
    MiniLeft            : integer;   // where the mini player was
    MiniTop             : integer;
    FullScreenView      : boolean;   // closed in the full screen view: it starts in it
    // The sizes of the cover viewer and Artist Info, in 96-DPI
    // units (their client area below the title bar; 0 = the default)
    CoverWinW, CoverWinH   : integer;
    ArtistWinW, ArtistWinH : integer;
    PropsWinW, PropsWinH   : integer;   // Properties

    LibrarySelection    : string;    // the library tree's selected node (see TLibraryPane.SaveView)
    LibraryExpanded     : string;    // its opened nodes
    LibraryTopRow       : integer;   // its first row shown
    LibraryTilesAll     : boolean;   // the tiles show all albums, not the selected node
    LibraryTilesScroll  : integer;   // how far the tiles are scrolled (unscaled pixels)
    PlaylistSelection   : string;
    ActivePlayList      : string;

    LibraryFontSize     : integer;
    PlaylistFontSize    : integer;

    ShowLibArtist       : Boolean;
    ShowLibComposer     : Boolean;
    ShowLibAlbum        : Boolean;
    ShowLibGenre        : Boolean;

    // --- GENERAL AUDIO STATE (Not part of the Engine Config) ---
    Volume              : integer;
    ModificationVersion : integer;

    // --- UI & BEHAVIOR PREFERENCES ---
    AccordionEnabled    : boolean;
    DoubleClickAction   : integer;
    LibraryTiles        : boolean;   // the library pane shows tiles, not the tree
    LibraryTileSize     : integer;   // 0 = a list .. 3 = large tiles
    LibraryTileSort     : integer;   // artist, album, year, added, composer, folder
    LibraryTileSortRev  : boolean;   // that order backwards
    AutoRescanLibrary   : boolean;
    DarkMode            : boolean;
    DefaultGroupingMode : integer;
    DefaultHeaderFormat : string;
    DefaultTrackFormat  : string;
    // The selection moves to the track that starts playing
    CursorFollowsPlayback: Boolean;
    // An album header stays at the top of the playlist while its tracks scroll
    StickyHeaders       : Boolean;
    WorkHeadings        : Boolean;   // the playlist: the tracks of a work under a heading of their own
    // Lower rows in the playlist and the library tree
    CompactRows         : Boolean;
    ShowPeakmeter       : boolean;   // a meter in the banner (and the full screen view)
    MeterSpectrum       : boolean;   // that meter is the spectrum, not the peak meter
    WaveformSeekBar     : boolean;   // the seek bar shows the track's loudness shape
    ShowRemainingTime   : boolean;   // the time right of the seek bar counts down
    FullScreenCoverColours : boolean; // the full screen view's background takes the cover's colours
    LastFMApiKey        : string;
    // Artist Info: the language of a text without an English article (ARTIST_LANG_OPTIONS)
    ArtistInfoLanguage  : string;
    // Ask once after the start whether a newer version is available
    CheckUpdatesAtStart : Boolean;
    BackupData          : Boolean;   // a dated copy of the data that cannot be made again, once a day
    // The version the user chose not to be told about at start ('' = none)
    SkippedVersion      : string;
    // The remote control (a web page served on the home network): the switch,
    // the port, the code a new device is asked for, and the devices that
    // were let in - one line each, as TRemoteAccess.DevicesText writes them
    RemoteEnabled       : Boolean;
    RemotePort          : Integer;
    RemoteCode          : string;
    RemoteDevices       : string;

    // --- APPEARANCE, OUTPUT & OTHER STATE ---
    ThemeMode           : integer;   // 0 dark, 1 light, 2 follow Windows (DarkMode follows it)
    Accent              : integer;   // 0 .. AccentCount - 1
    UIFontSize          : integer;   // the whole UI text, percent (90 .. 130)
    Animations          : boolean;   // short fades and gliding movements (AuAnim)
    GpuPaint            : boolean;   // large controls drawn by the graphics card (AuControls.GpuPaintAllowed)
    Muted               : boolean;
    ShuffleMode         : integer;   // 0 off, 1 tracks, 2 albums (TShuffleMode)
    RepeatMode          : integer;   // 0 off, 1 all, 2 one
    OutputApi           : integer;   // 0 WASAPI, 1 ASIO (copied to Audio.OutputApi)
    WasapiDeviceID      : string;    // the device of each interface; Audio.DeviceID
    AsioDriverID        : string;    // is the one of the chosen interface
    WatchFolders        : boolean;
    ReadCueFiles        : boolean;   // a music file with a cue sheet shows as the sheet's tracks
    // a scan has looked into the music files the library knew for a cue sheet
    // in their tags (False: the next scan does)
    CueEmbeddedChecked  : boolean;
    CueCodePage         : integer;   // the code page of cue files that are not UTF-8 (0 = found out per file)
    CueCodePagesChecked : boolean;   // a scan has read the tracks of such cue files with the code page as it is found now
    // Where Preferences was left, until the program closes (not stored): the
    // page, and the cards that are open (ids, comma separated)
    PrefsPage           : integer;
    PrefsTabs           : string;
    TonePresets         : TTonePresets;  // the saved settings of the tone control
    // What plays through each output device somebody chose for: nothing,
    // the tone control, or the equalizer with a profile
    SoundChoices        : TSoundChoices;
    LastAddDir          : string;    // the folder of the last "Add Files / Folder"
    RGScanThreads       : integer;   // ReplayGain scan: tracks measured at once (1 .. RG_MAX_THREADS)
    DetailedLog         : boolean;   // the log's measurements too (AuLog.LogDetailed)

    // =========================================================================
    // Embedded Engine Config
    // =========================================================================
    Audio: TManagerConfig;
  end;

  { TAppSettings }

  TAppSettings = class
  private
    FIniPath: string;
    FIniFile: TMemIniFile;
    FSaveFailed: Boolean;
    FSaveError: string;
    FInUse: Boolean;
    FFileBuild: Integer;        // the highest build that has written the file (0: none says)
    FFromNewer: Boolean;        // that is a later build than this one
    FLoaded: TMemIniFile;       // then: the file as it was read ...
    FBaseline: TMemIniFile;     // ... and its values as this build writes them
    FSavedText: string;         // ValuesText of the settings as read or as saved last
    FSeenText: string;          // ValuesText at the last SaveWhenSettled
    function AtomicSaveIniFile: Boolean;
    procedure SanitizeValues;
    procedure LoadTonePresets;
    procedure ReadValues;
    procedure NoteLoaded;
    procedure WriteValues(AIni: TMemIniFile);
    function ValuesText: string;
    procedure KeepNewerValues;
  public
    Data : TAppSettingsData;

    constructor Create;
    // On another settings file than the program's own
    constructor CreateFor(const AIniPath: string);
    destructor  Destroy; override;
    // Reads the settings file anew (as Create does, its backup taken when the
    // file is missing or damaged); Load then gives what the file holds now.
    // For a start that waited for another copy to save its settings and end.
    procedure   ReadFileAgain;
    procedure   Load;
    // The settings as a first start has them (nothing is read from the
    // settings file, and Data is left as it is)
    function    DefaultData: TAppSettingsData;
    // False when the settings file could not be written (it is then as it
    // was; SaveError says why, and a log line is written)
    function    Save(AForm: TForm): Boolean;
    // The window's state and place into Data, as Save does first
    procedure   TakeWindow(AForm: TForm);
    // Save without looking at a window
    function    SaveValues: Boolean;
    // The settings differ from what the file holds since it was read or saved
    function    ChangedSinceSave: Boolean;
    // To be called at a steady pace (the main window's timer): saves once
    // the settings have changed and were the same at two calls in a row, so
    // a value that is still being dragged is not written at every step.
    // True when it saved. Nothing while the last save has failed (that one
    // is tried again by its own rule) or the file is held.
    function    SaveWhenSettled: Boolean;
    // The last Save could not write the settings file, and why
    property    SaveFailed: Boolean read FSaveFailed;
    property    SaveError: string read FSaveError;
    property    IniPath: string read FIniPath;
    // Another program held the settings file when it was to be read: the
    // settings are the defaults, and no save writes the file until
    // ReadFileAgain has read it
    property    FileInUse: Boolean read FInUse;
    // Audio.OutputApi / DeviceID from OutputApi and the device
    // of that interface (WasapiDeviceID / AsioDriverID)
    procedure   SyncOutputDevice;
  end;

var
  AppSettings: TAppSettings;
  { The build number of this program (the fourth part of its version). A
    settings file says which build wrote it; one of a later build keeps the
    values this build cannot take. }
  SettingsWriterBuild: Integer = 0;

implementation

uses Windows, StrUtils, uAppStrings, uAppConsts, ALAudioTypes, uOSUtils, Math, AuTheme, uPlaylistFormat, uUpdateCheck,
  uVersionHelper, AuLog;

const
  SEC_MAIN              = 'Main';
  { The first key of the file: the highest build that has written it. A file
    that has this key ends with the section [End] and its key Complete=1; one
    that has the key and not that end was cut off. }
  KEY_SETTINGS_BUILD    = 'SettingsOfBuild';
  SEC_END               = 'End';
  KEY_END_COMPLETE      = 'Complete';
  SEC_WINDOW            = 'Window';
  SEC_AUDIO             = 'Audio';
  SEC_LIBRARY           = 'Library';
  SEC_UI                = 'UI';
  SEC_ADVANCED          = 'Advanced';
  SEC_TONE_PRESETS      = 'TonePresets';   // Preset1 .. : one preset per key
  SEC_REMOTE            = 'Remote';
  SEC_REMOTE_DEVICES    = 'RemoteDevices';   // Device1 .. : one device per key
  KEY_TONE_PRESET       = 'Preset';
  SEC_SOUND_CHOICES     = 'SoundChoices';  // Device1 .. : one output device per key
  KEY_SOUND_CHOICE      = 'Device';

  KEY_MOD_VERSION       = 'ModificationVersion';

  KEY_WIN_LEFT          = 'Left';
  KEY_WIN_TOP           = 'Top';
  KEY_WIN_WIDTH         = 'Width';
  KEY_WIN_HEIGHT        = 'Height';
  KEY_WIN_DPI           = 'SizeDpi';
  KEY_WIN_STATE         = 'WindowState';
  KEY_PANEL_TOP         = 'TopPanelHeight';
  KEY_PANEL_LEFT        = 'LeftPanelWidth';
  KEY_PANEL_LEFT_TILES  = 'LeftPanelWidthTiles';

  KEY_LIB_SELECTION     = 'LibrarySelection';
  KEY_LIB_EXPANDED      = 'LibraryExpanded';
  KEY_LIB_TOP_ROW       = 'LibraryTopRow';
  KEY_LIB_TILES_ALL     = 'LibraryTilesAll';
  KEY_LIB_TILES_SCROLL  = 'LibraryTilesScroll';
  KEY_PLAY_SELECTION    = 'PlaylistSelection';
  KEY_ACTIVE_PLAYLIST   = 'ActivePlaylist';

  KEY_LIBRARYFONTSIZE   = 'LibraryFontSize';
  KEY_DARK_MODE         = 'DarkMode';
  KEY_PLAYLISTFONTSIZE  = 'PlayListFontSize';

  KEY_SHOW_LIB_ARTIST   = 'ShowLibArtist';
  KEY_SHOW_LIB_COMPOSER = 'ShowLibComposer';
  KEY_SHOW_LIB_ALBUM    = 'ShowLibAlbum';
  KEY_SHOW_LIB_GENRE    = 'ShowLibGenre';

  KEY_GROUPING_MODE     = 'DefaultGroupingMode';
  KEY_HEADER_FORMAT     = 'DefaultHeaderFormat';
  KEY_TRACK_FORMAT      = 'DefaultTrackFormat';
  KEY_CURSOR_FOLLOWS    = 'CursorFollowsPlayback';
  KEY_STICKY_HEADERS    = 'StickyHeaders';
  KEY_WORK_HEADINGS     = 'WorkHeadings';
  KEY_COMPACT_ROWS      = 'CompactRows';

  KEY_DEVICE_ID         = 'OutputDeviceID';
  KEY_DOP               = 'UseDoP';
  KEY_RESAMPLE          = 'ResamplePCM';
  KEY_VOLUME            = 'MasterVolume';

  KEY_VOLUME_LOCKED     = 'VolumeLocked';
  KEY_PREAMP_DB         = 'PreampDB';
  KEY_ENABLE_SOFTCLIP   = 'EnableSoftClipping';
  KEY_AUTO_HEADROOM     = 'AutoHeadroom';   // automatic headroom (ALHeadroom)
  KEY_HEADROOM_MERGED   = 'HeadroomMerged'; // see TAppSettings.Load

  KEY_RESAMPLE_QUAL       = 'ResampleQuality';
  KEY_UPSAMPLE_PHASE      = 'UpsamplePhase';
  KEY_DOWNSAMPLE_PHASE    = 'DownsamplePhase';
  KEY_RESAMPLE_BANDWIDTH  = 'ResampleBandWidth';
  KEY_RESAMPLE_ANTI_ALIAS = 'ResampleAntiAlias';

  KEY_TARGET_44         = 'TargetRate44Family';
  KEY_TARGET_48         = 'TargetRate48Family';

  KEY_BUFFER_MS         = 'BufferMs';
  KEY_START_SILENCE_MS  = 'StartSilenceMs';
  KEY_BYPASS_THRESHOLD  = 'BypassThreshold';

  KEY_DSD_DISABLE_RESAMPLE = 'DisableResampleForDSD';
  KEY_DSD_BUFFER_MS        = 'DSDBufferMs';
  KEY_DSD_GAIN             = 'DsdToPcmGain';
  KEY_DSD_LOWPASS          = 'DsdLowPassFilter';

  KEY_USE_HIGHRES_TIMER    = 'UseHighResTimer';
  KEY_OPTIMIZE_AFFINITY    = 'OptimizeAffinity';
  KEY_ENABLE_MMCSS         = 'EnableMMCSS';
  KEY_KEEP_DRIVES_AWAKE    = 'KeepDrivesAwake';

  KEY_RG_MODE             = 'ReplayGainMode';

  KEY_ACCORDION           = 'AccordionEnabled';
  KEY_DBL_CLICK           = 'DoubleClickAction';
  KEY_LIB_TILES           = 'LibraryTiles';
  KEY_LIB_TILE_SIZE       = 'LibraryTileSize';
  KEY_LIB_TILE_SORT       = 'LibraryTileSort';
  KEY_LIB_TILE_SORT_REV   = 'LibraryTileSortReverse';
  KEY_AUTO_RESCAN         = 'AutoRescanLibrary';

  KEY_SHOWPEAKMETER       = 'ShowPeakMeter';
  KEY_METERSPECTRUM       = 'MeterSpectrum';
  KEY_WAVEFORMSEEKBAR     = 'WaveformSeekBar';
  KEY_SHOWREMAININGTIME   = 'ShowRemainingTime';
  KEY_FULLSCREENCOVERCOLOURS = 'FullScreenCoverColours';

  KEY_LASTFM_API_KEY      = 'LastFmAPIKey';
  KEY_CHECK_UPDATES       = 'CheckUpdatesAtStart';
  KEY_ARTIST_LANGUAGE     = 'ArtistInfoLanguage';
  KEY_BACKUP_DATA         = 'BackupData';
  KEY_SKIPPED_VERSION     = 'SkippedVersion';
  KEY_REMOTE_ENABLED      = 'Enabled';
  KEY_REMOTE_PORT         = 'Port';
  KEY_REMOTE_CODE         = 'Code';
  KEY_REMOTE_DEVICE       = 'Device';
  REMOTE_PORT_DEFAULT     = 8080;
  REMOTE_PORT_MIN         = 1024;
  REMOTE_PORT_MAX         = 65535;
  REMOTE_DEVICES_MAX      = 16;

  KEY_TONE_DIRECT         = 'ToneDirect';
  KEY_TONE_BASS           = 'ToneBass';
  KEY_TONE_MID            = 'ToneMid';
  KEY_TONE_TREBLE         = 'ToneTreble';
  KEY_TONE_BASSHZ         = 'ToneBassHz';
  KEY_TONE_MIDHZ          = 'ToneMidHz';
  KEY_TONE_TREBLEHZ       = 'ToneTrebleHz';
  // The low mid and high mid bands
  KEY_TONE_LOWMID        = 'ToneLowMid';
  KEY_TONE_HIGHMID        = 'ToneHighMid';
  KEY_TONE_LOWMIDHZ       = 'ToneLowMidHz';
  KEY_TONE_HIGHMIDHZ      = 'ToneHighMidHz';
  KEY_TONE_LOWMIDWIDTH    = 'ToneLowMidWidth';
  KEY_TONE_MIDWIDTH       = 'ToneMidWidth';
  KEY_TONE_HIGHMIDWIDTH   = 'ToneHighMidWidth';
  KEY_TONE_WIN_LEFT       = 'ToneWinLeft';
  KEY_TONE_WIN_TOP        = 'ToneWinTop';
  KEY_MINI_LEFT           = 'MiniPlayerLeft';
  KEY_MINI_TOP            = 'MiniPlayerTop';
  KEY_FULL_SCREEN_VIEW    = 'FullScreenView';
  KEY_COVER_WIN_W         = 'CoverWinWidth';
  KEY_COVER_WIN_H         = 'CoverWinHeight';
  KEY_ARTIST_WIN_W        = 'ArtistWinWidth';
  KEY_ARTIST_WIN_H        = 'ArtistWinHeight';
  KEY_PROPS_WIN_W         = 'PropertiesWinWidth';
  KEY_PROPS_WIN_H         = 'PropertiesWinHeight';

  KEY_THEME_MODE         = 'ThemeMode';
  KEY_ACCENT              = 'Accent';
  KEY_UI_FONT_SIZE        = 'UIFontSize';
  KEY_ANIMATIONS          = 'Animations';
  KEY_GPU_PAINT           = 'GpuPaint';
  KEY_MUTED               = 'Muted';
  KEY_SHUFFLE             = 'Shuffle';
  KEY_REPEAT              = 'RepeatMode';
  KEY_OUTPUT_API          = 'OutputApi';
  KEY_ASIO_DRIVER         = 'AsioDriverID';
  KEY_WATCH_FOLDERS       = 'WatchFolders';
  KEY_READ_CUE_FILES      = 'ReadCueFiles';
  KEY_CUE_EMBEDDED_CHECKED = 'CueEmbeddedChecked';
  KEY_CUE_CODE_PAGE        = 'CueCodePage';
  KEY_CUE_CODE_PAGES_CHECKED = 'CueCodePagesChecked';
  KEY_RG_SCAN_THREADS     = 'ReplayGainScanThreads';
  KEY_ALWAYS_SAVE_LOG     = 'AlwaysSaveLog';
  KEY_DETAILED_LOG        = 'DetailedLog';
  KEY_PREFS_PAGE          = 'PrefsPage';
  KEY_PREFS_CARDS         = 'PrefsCards';
  KEY_LAST_ADD_DIR        = 'LastAddDir';

  VAL_DEF_WIN_STATE       = Ord(wsMaximized);
  VAL_DEF_GROUPING_MODE   = 0; // gmAlbum
  VAL_DEF_DBL_CLICK       = 0; // Play Immediately

procedure FitWindowToWorkAreas(const AAreas: array of TRect; var ALeft, ATop, AWidth, AHeight: Integer);
var
  I, Best: Integer;
  BestCover, Cover, BestDist, Dist: Int64;
  IW, IH, CX, CY, DX, DY: Int64;
  A: TRect;
begin
  if Length(AAreas) = 0 then Exit;
  if AWidth < 1 then AWidth := 1;
  if AHeight < 1 then AHeight := 1;
  { the area the window covers most ... }
  Best := -1;
  BestCover := 0;
  for I := 0 to High(AAreas) do
  begin
    IW := Int64(Min(ALeft + AWidth, AAreas[I].Right)) - Max(ALeft, AAreas[I].Left);
    IH := Int64(Min(ATop + AHeight, AAreas[I].Bottom)) - Max(ATop, AAreas[I].Top);
    if (IW <= 0) or (IH <= 0) then Continue;
    Cover := IW * IH;
    if Cover > BestCover then
    begin
      BestCover := Cover;
      Best := I;
    end;
  end;
  { ... or the one nearest to its middle }
  if Best < 0 then
  begin
    CX := Int64(ALeft) + AWidth div 2;
    CY := Int64(ATop) + AHeight div 2;
    BestDist := High(Int64);
    for I := 0 to High(AAreas) do
    begin
      DX := 0;
      if CX < AAreas[I].Left then DX := AAreas[I].Left - CX
      else if CX > AAreas[I].Right then DX := CX - AAreas[I].Right;
      DY := 0;
      if CY < AAreas[I].Top then DY := AAreas[I].Top - CY
      else if CY > AAreas[I].Bottom then DY := CY - AAreas[I].Bottom;
      Dist := DX * DX + DY * DY;
      if Dist < BestDist then
      begin
        BestDist := Dist;
        Best := I;
      end;
    end;
  end;
  if Best < 0 then Exit;
  A := AAreas[Best];
  if (A.Right <= A.Left) or (A.Bottom <= A.Top) then Exit;
  if AWidth > A.Right - A.Left then AWidth := A.Right - A.Left;
  if AHeight > A.Bottom - A.Top then AHeight := A.Bottom - A.Top;
  if ALeft < A.Left then ALeft := A.Left;
  if ALeft + AWidth > A.Right then ALeft := A.Right - AWidth;
  if ATop < A.Top then ATop := A.Top;
  if ATop + AHeight > A.Bottom then ATop := A.Bottom - AHeight;
end;

function MonitorWorkAreas: TWorkAreas;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Screen.MonitorCount);
  for I := 0 to Screen.MonitorCount - 1 do Result[I] := Screen.Monitors[I].WorkareaRect;
end;

function SettingsAdjust(aNum, aMin, aMax : integer) : integer;
begin
  Result := aNum;
  if Result < aMin then
    Result := aMin;
  if (aMax > 0) and (Result > aMax) then
    Result := aMax;
end;

procedure MoveThreeBandMid(var AMidHz, AMidDB, ALowMidHz, ALowMidDB, AHighMidHz, AHighMidDB: Integer);
begin
  if AMidHz < 800 then
  begin
    ALowMidHz := AMidHz;
    ALowMidDB := AMidDB;
  end
  else if AMidHz >= 3000 then
  begin
    AHighMidHz := AMidHz;
    AHighMidDB := AMidDB;
  end
  else
    Exit;
  AMidHz := VAL_DEF_MIDHZ;
  AMidDB := 0;
end;

function ReadLastFmKeyFile(const AFile: string): string;
const
  MAX_KEY_FILE_BYTES = 4096;
var
  FS: TFileStream;
  Raw, Line: string;
  SL: TStringList;
  I, K: Integer;
  Good: Boolean;
begin
  Result := '';
  if not FileExists(AFile) then Exit;
  try
    FS := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
    try
      if (FS.Size <= 0) or (FS.Size > MAX_KEY_FILE_BYTES) then Exit;
      SetLength(Raw, FS.Size);
      FS.ReadBuffer(Raw[1], FS.Size);
    finally
      FS.Free;
    end;
    // a UTF-8 byte order mark, as Notepad may write one
    if Copy(Raw, 1, 3) = #$EF#$BB#$BF then Delete(Raw, 1, 3);
    SL := TStringList.Create;
    try
      SL.Text := Raw;
      for I := 0 to SL.Count - 1 do
      begin
        Line := Trim(SL[I]);
        if (Line = '') or (Line[1] = '#') or (Line[1] = ';') then Continue;
        Good := (Length(Line) >= 16) and (Length(Line) <= 64);
        if Good then
          for K := 1 to Length(Line) do
            if not (Line[K] in ['0'..'9', 'A'..'Z', 'a'..'z']) then
            begin
              Good := False;
              Break;
            end;
        if Good then Result := Line;
        Break;
      end;
    finally
      SL.Free;
    end;
  except
    Result := '';
  end;
end;

procedure RescaleRememberedWindow(const AAreas: array of TRect; AStoredDpi, ANowDpi, AMinW, AMinH: Integer;
  var ALeft, ATop, AWidth, AHeight: Integer);
begin
  if (AStoredDpi < 48) or (ANowDpi < 48) or (AStoredDpi = ANowDpi) then Exit;
  AWidth := MulDiv(AWidth, ANowDpi, AStoredDpi);
  AHeight := MulDiv(AHeight, ANowDpi, AStoredDpi);
  if AWidth < AMinW then AWidth := AMinW;
  if AHeight < AMinH then AHeight := AMinH;
  FitWindowToWorkAreas(AAreas, ALeft, ATop, AWidth, AHeight);
end;

function PlaceToStore(AValue: Integer): Integer;
begin
  Result := AValue;
  if Result = VAL_UNINITIALIZED_POS then Dec(Result);
end;

procedure ToolWindowSize(ARememberedW, ARememberedH, ADefW, ADefH: Integer; out W, H: Integer);
var
  AreaW, AreaH: Integer;
  Scale: Single;
begin
  OpeningWorkArea(AreaW, AreaH, Scale);
  ToolWindowSizeFor(AreaW, AreaH, Scale, ARememberedW, ARememberedH, ADefW, ADefH, W, H);
end;

procedure ToolWindowSizeFor(AAreaW, AAreaH: Integer; AScale: Double;
  ARememberedW, ARememberedH, ADefW, ADefH: Integer; out W, H: Integer);
var
  K: Double;
begin
  if (ARememberedW >= 200) and (ARememberedH >= 200) then
  begin
    W := ARememberedW;
    H := ARememberedH;
  end
  else
  begin
    W := ADefW;
    H := ADefH;
  end;
  K := AScale;
  if K <= 0 then K := 1;
  { (the title bar of about 40 px is outside H) }
  W := Min(W, Round(AAreaW * 0.92 / K));
  H := Min(H, Round(AAreaH * 0.92 / K) - 40);
end;

// True when the file exists and holds settings to its end: at least one
// [Section] header, and - when its build key says that it has an end marker -
// that marker as its last lines. A file emptied, zero-filled or cut off by a
// crash / power loss fails this check, so it is never copied over the backup
// and loses to a good backup when it is read.
function IniFileLooksValid(const APath: string): Boolean;
var
  SL          : TStringList;
  I           : Integer;
  S           : string;
  LastSection : string;
  LastLine    : string;
  HasBuildKey : Boolean;
begin
  Result := False;
  if not FileExists(APath) then
    Exit;

  SL := TStringList.Create;
  try
    try
      SL.LoadFromFile(APath);
    except
      Exit;
    end;
    LastSection := '';
    LastLine    := '';
    HasBuildKey := False;
    for I := 0 to SL.Count - 1 do
    begin
      S := Trim(SL[I]);
      if S = '' then
        Continue;
      LastLine := S;
      if (Length(S) > 2) and (S[1] = '[') and (S[Length(S)] = ']') then
        LastSection := S
      else if SameText(Copy(S, 1, Length(KEY_SETTINGS_BUILD) + 1), KEY_SETTINGS_BUILD + '=') then
        HasBuildKey := True;
    end;
    if LastSection = '' then
      Exit;
    Result := (not HasBuildKey) or
      (SameText(LastSection, '[' + SEC_END + ']') and SameText(LastLine, KEY_END_COMPLETE + '=1'));
  finally
    SL.Free;
  end;
end;

function IniNeedsItsBackup(const AIniPath, ABackupPath: string): Boolean;
var
  FS    : TFileStream;
  Tries : Integer;
  Free_ : Boolean;
begin
  if FileExists(AIniPath) then
  begin
    Free_ := False;
    for Tries := 1 to 20 do
    begin
      if Tries > 1 then
        Sleep(50);
      try
        FS := TFileStream.Create(AIniPath, fmOpenRead or fmShareDenyWrite);
        FS.Free;
        Free_ := True;
      except
        Free_ := False;
      end;
      if Free_ then
        Break;
    end;
    if not Free_ then
      Exit(False);
  end;
  Result := (not IniFileLooksValid(AIniPath)) and IniFileLooksValid(ABackupPath);
end;

// Copies ASource to ATarget through a flushed temp file plus an
// atomic rename, so ATarget is always either the old or the complete new copy.
function CopyFileAtomic(const ASource, ATarget: string): Boolean;
var
  MS: TMemoryStream;
begin
  Result := False;
  MS := TMemoryStream.Create;
  try
    try
      MS.LoadFromFile(ASource);
      Result := SaveStreamAtomic(MS, ATarget, True);
    except
      Result := False;
    end;
  finally
    MS.Free;
  end;
end;

// Durable write-through flush of an already written file
function FlushFileToDisk(const APath: string; out AError: string): Boolean;
var
  FS: TFileStream;
begin
  Result := False;
  AError := '';
  try
    FS := TFileStream.Create(APath, fmOpenReadWrite or fmShareExclusive);
    try
      Result := FileFlush(FS.Handle);
      if not Result then
        AError := OSErrorText(GetLastOSError);
    finally
      FS.Free;
    end;
  except
    on E: Exception do
    begin
      Result := False;
      AError := E.Message;
    end;
  end;
end;

// Crash-safe settings save.
//  1. TMemIniFile writes to <ini>.tmp (same encoding; clears Dirty).
//  2. The temp file is flushed to disk; on failure nothing is replaced.
//  3. The current ini is COPIED (not moved) to <ini>.bak, and only when it is
//     valid, so a damaged ini can never overwrite a good backup.
//  4. The temp file atomically replaces the ini (MoveFileEx write-through).
// At every moment a complete ini and/or a complete backup exists on disk.
// A step that fails ends the save with its reason; the ini is then untouched.
function SaveIniAtomic(AIni: TMemIniFile; const AIniPath: string; out AError: string): Boolean;
var
  BackupPath : string;
  TempPath   : string;
begin
  Result     := False;
  AError     := '';
  BackupPath := AIniPath + '.bak';
  TempPath   := AIniPath + '.tmp';

  try
    if FileExists(TempPath) then
      SysUtils.DeleteFile(TempPath);

    AIni.Rename(TempPath, False);
    try
      AIni.UpdateFile;
    finally
      AIni.Rename(AIniPath, False);
    end;

    if not FlushFileToDisk(TempPath, AError) then
    begin
      SysUtils.DeleteFile(TempPath);
      Exit;
    end;

    if IniFileLooksValid(AIniPath) then
      CopyFileAtomic(AIniPath, BackupPath);

    // (takes the temp file away itself when the ini cannot be replaced)
    Result := CommitAtomicFile(TempPath, AIniPath, AError, True);
  except
    on E: Exception do
    begin
      // The original ini (or its backup) is still intact; just drop the temp file
      AError := E.Message;
      try
        if FileExists(TempPath) then
          SysUtils.DeleteFile(TempPath);
      except
        // Silent
      end;
    end;
  end;
end;

{ TAppSettings }

function TAppSettings.AtomicSaveIniFile: Boolean;
begin
  Result      := SaveIniAtomic(FIniFile, FIniPath, FSaveError);
  FSaveFailed := not Result;
  if Result then
    FSaveError := ''
  else
    AddLog(SafeFormat(FMT_LOG_SETTINGS_SAVE_FAILED, [FSaveError]), False, True);
end;

constructor TAppSettings.Create;
begin
  CreateFor(AppIniPath);
end;

// The settings file as it is on the disk now. The backup takes its place first
// when the file is missing OR damaged (empty / truncated by a crash); the
// backup itself is kept (copied, not moved).
// A file that cannot be read - another program holds it - gives empty
// settings that belong to no file, and AInUse.
function OpenIniFile(const AIniPath: string; out AInUse: Boolean): TMemIniFile;
begin
  AInUse := False;
  if IniNeedsItsBackup(AIniPath, AIniPath + '.bak') then
  try
    CopyFileAtomic(AIniPath + '.bak', AIniPath);
  except
    // silent fail
  end;
  try
    Result := TMemIniFile.Create(AIniPath);
  except
    Result := TMemIniFile.Create('');
    AInUse := True;
  end;
end;

// Frees AIni without letting it write: its own destructor writes changes
// that were not saved straight into its file, without a temporary file - a
// save that failed would then end in a file cut off by the next crash.
procedure FreeUnwritten(var AIni: TMemIniFile);
begin
  if AIni = nil then
    Exit;
  AIni.Rename('', False);
  FreeAndNil(AIni);
end;

procedure TAppSettings.ReadFileAgain;
var
  Fresh : TMemIniFile;
  InUse : Boolean;
begin
  Fresh := OpenIniFile(FIniPath, InUse);
  if InUse and not FInUse then
  begin
    // a file that cannot be read now: what was read before stays
    FreeUnwritten(Fresh);
    Exit;
  end;
  FreeUnwritten(FIniFile);
  FIniFile := Fresh;
  FInUse   := InUse;
end;

constructor TAppSettings.CreateFor(const AIniPath: string);
begin
  FIniPath              := AIniPath;
  FIniFile              := OpenIniFile(FIniPath, FInUse);
  Data.LibraryFontSize  := FONT_LISTDEFAULTSIZE;
  Data.PlayListFontSize := FONT_LISTDEFAULTSIZE;
end;

destructor TAppSettings.Destroy;
begin
  FreeUnwritten(FIniFile);
  FLoaded.Free;
  FBaseline.Free;
  inherited Destroy;
end;

{ The system DPI from Windows itself; Screen.PixelsPerInch
  is still 96 when Load runs (before Application.Initialize) }
function SystemDpi: Integer;
var
  DC: HDC;
begin
  Result := 0;
  DC := GetDC(0);
  if DC <> 0 then
  begin
    Result := GetDeviceCaps(DC, LOGPIXELSX);
    ReleaseDC(0, DC);
  end;
  if Result < 48 then Result := 96;
end;

function TAppSettings.DefaultData: TAppSettingsData;
var
  KeptIni  : TMemIniFile;
  KeptData : TAppSettingsData;
begin
  KeptIni  := FIniFile;
  KeptData := Data;
  // an empty settings file: every key gives its default
  FIniFile := TMemIniFile.Create('');
  try
    ReadValues;
    Result := Data;
  finally
    FIniFile.Free;
    FIniFile := KeptIni;
    Data     := KeptData;
  end;
end;

procedure TAppSettings.Load;
begin
  ReadValues;
  NoteLoaded;
end;

procedure TAppSettings.ReadValues;
var
  LPanelW : integer;
  WorkW   : integer;
  I       : Integer;
  S       : string;
begin
  { The panel widths are logical pixels (S() scales them),
    the work area is physical: at 225 % a quarter of it would be 960 "logical"
    pixels (the library pane would take a narrow window's whole width) }
  WorkW := Round(Screen.WorkAreaWidth * 96 / SystemDpi);
  Data.WinState := TWindowState(FIniFile.ReadInteger(SEC_WINDOW, KEY_WIN_STATE, VAL_DEF_WIN_STATE));

  Data.WinLeft  := FIniFile.ReadInteger(SEC_WINDOW, KEY_WIN_LEFT, VAL_UNINITIALIZED_POS);
  Data.WinTop   := FIniFile.ReadInteger(SEC_WINDOW, KEY_WIN_TOP,  VAL_UNINITIALIZED_POS);

  Data.WinWidth := SettingsAdjust(FIniFile.ReadInteger(SEC_WINDOW, KEY_WIN_WIDTH,
                DEFAULT_FORM_WIDTH), MIN_FORM_WIDTH, 0);
  Data.WinHeight := SettingsAdjust(FIniFile.ReadInteger(SEC_WINDOW, KEY_WIN_HEIGHT,
                DEFAULT_FORM_HEIGHT), MIN_FORM_HEIGHT, 0);
  Data.WinDpi := FIniFile.ReadInteger(SEC_WINDOW, KEY_WIN_DPI, 0);

  if Data.WinState = wsMaximized then
    LPanelW := Round(WorkW * 0.25)
  else
    LPanelW := DEFAULT_LPANEL_WIDTH;

  Data.TopPanelHeight := FIniFile.ReadInteger(SEC_WINDOW, KEY_PANEL_TOP,  UI_TOP_PANEL_DEFAULTHEIGHT);
  Data.LeftPanelWidth := FIniFile.ReadInteger(SEC_WINDOW, KEY_PANEL_LEFT, LPanelW);

  if Data.WinState = wsMaximized then
    Data.LeftPanelWidth := SettingsAdjust(Data.LeftPanelWidth, MIN_LPANEL_WIDTH,
                        WorkW - MIN_RPANEL_WIDTH)
  else
    Data.LeftPanelWidth := SettingsAdjust(Data.LeftPanelWidth, MIN_LPANEL_WIDTH,
                      Data.WinWidth - MIN_RPANEL_WIDTH);

  Data.ToneWinLeft       := FIniFile.ReadInteger(SEC_WINDOW, KEY_TONE_WIN_LEFT, VAL_UNINITIALIZED_POS);
  Data.ToneWinTop        := FIniFile.ReadInteger(SEC_WINDOW, KEY_TONE_WIN_TOP,  VAL_UNINITIALIZED_POS);
  Data.MiniLeft          := FIniFile.ReadInteger(SEC_WINDOW, KEY_MINI_LEFT, VAL_UNINITIALIZED_POS);
  Data.MiniTop           := FIniFile.ReadInteger(SEC_WINDOW, KEY_MINI_TOP,  VAL_UNINITIALIZED_POS);
  Data.FullScreenView    := FIniFile.ReadBool(SEC_WINDOW, KEY_FULL_SCREEN_VIEW, False);
  Data.CoverWinW         := FIniFile.ReadInteger(SEC_WINDOW, KEY_COVER_WIN_W, 0);
  Data.CoverWinH         := FIniFile.ReadInteger(SEC_WINDOW, KEY_COVER_WIN_H, 0);
  Data.ArtistWinW        := FIniFile.ReadInteger(SEC_WINDOW, KEY_ARTIST_WIN_W, 0);
  Data.ArtistWinH        := FIniFile.ReadInteger(SEC_WINDOW, KEY_ARTIST_WIN_H, 0);
  Data.PropsWinW         := FIniFile.ReadInteger(SEC_WINDOW, KEY_PROPS_WIN_W, 0);
  Data.PropsWinH         := FIniFile.ReadInteger(SEC_WINDOW, KEY_PROPS_WIN_H, 0);
  Data.LibrarySelection  := FIniFile.ReadString(SEC_WINDOW, KEY_LIB_SELECTION, '');
  Data.LibraryExpanded   := FIniFile.ReadString(SEC_WINDOW, KEY_LIB_EXPANDED, '');
  Data.LibraryTopRow     := FIniFile.ReadInteger(SEC_WINDOW, KEY_LIB_TOP_ROW, 0);
  Data.LibraryTilesAll   := FIniFile.ReadBool(SEC_WINDOW, KEY_LIB_TILES_ALL, False);
  Data.LibraryTilesScroll := FIniFile.ReadInteger(SEC_WINDOW, KEY_LIB_TILES_SCROLL, 0);
  Data.PlaylistSelection := FIniFile.ReadString(SEC_WINDOW, KEY_PLAY_SELECTION, '');
  Data.ActivePlaylist    := FIniFile.ReadString(SEC_UI, KEY_ACTIVE_PLAYLIST, LBL_DEFAULT_PLAYLIST);

  Data.LibraryFontSize   := FIniFile.ReadInteger(SEC_UI, KEY_LIBRARYFONTSIZE,  FONT_LISTDEFAULTSIZE);
  Data.PlayListFontSize  := FIniFile.ReadInteger(SEC_UI, KEY_PLAYLISTFONTSIZE, FONT_LISTDEFAULTSIZE);

  Data.LibraryFontSize   := SettingsAdjust(Data.LibraryFontSize,  FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  Data.PlayListFontSize  := SettingsAdjust(Data.PlayListFontSize, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);

  Data.Audio.DeviceID    := FIniFile.ReadString(SEC_AUDIO, KEY_DEVICE_ID, '');
  // DoP on by default (as the help describes the first start)
  Data.Audio.UseDoP      := FIniFile.ReadBool(SEC_AUDIO, KEY_DOP, True);
  Data.Audio.ResamplePCM := FIniFile.ReadBool(SEC_AUDIO, KEY_RESAMPLE, False);
  Data.Volume            := FIniFile.ReadInteger(SEC_AUDIO, KEY_VOLUME, VAL_DEF_VOLUME);

  Data.ModificationVersion := FIniFile.ReadInteger(SEC_MAIN, KEY_MOD_VERSION, 1);

  if Data.ModificationVersion < 2 then
  begin
    if Data.Volume <= 100 then
      Data.Volume := Data.Volume * 10;

    Data.ModificationVersion := 2;
  end;

  Data.Audio.VolumeLocked       := FIniFile.ReadBool(SEC_AUDIO, KEY_VOLUME_LOCKED, False);
  Data.Audio.PreampDB           := FIniFile.ReadInteger(SEC_AUDIO, KEY_PREAMP_DB, VAL_DEF_PREAMP_DB);
  Data.Audio.EnableSoftClipping := FIniFile.ReadBool(SEC_AUDIO, KEY_ENABLE_SOFTCLIP, False);
  // On unless switched off
  Data.Audio.AutoHeadroom       := FIniFile.ReadBool(SEC_AUDIO, KEY_AUTO_HEADROOM, True);
  // The automatic headroom and the preamp are one setting (Automatic, or a
  // fixed value). A settings file without the HeadroomMerged key goes to
  // Automatic once.
  if not FIniFile.ReadBool(SEC_AUDIO, KEY_HEADROOM_MERGED, False) then
  begin
    Data.Audio.AutoHeadroom := True;
    Data.Audio.PreampDB     := 0;
  end;
  // Automatic has no fixed preamp
  if Data.Audio.AutoHeadroom then
    Data.Audio.PreampDB := 0;

  Data.Audio.ResampleQuality    := FIniFile.ReadInteger(SEC_AUDIO, KEY_RESAMPLE_QUAL,    VAL_DEF_RESAMPLE_QUAL);
  Data.Audio.UpsamplePhase      := FIniFile.ReadInteger(SEC_AUDIO, KEY_UPSAMPLE_PHASE,   VAL_DEF_UPSAMPLE_PHASE);
  Data.Audio.DownsamplePhase    := FIniFile.ReadInteger(SEC_AUDIO, KEY_DOWNSAMPLE_PHASE, VAL_DEF_DOWNSAMPLE_PHASE);

  Data.Audio.ResampleBandWidthIndex := FIniFile.ReadInteger(SEC_AUDIO, KEY_RESAMPLE_BANDWIDTH,  VAL_DEF_BANDWIDTH_IDX);
  Data.Audio.ResampleAntiAliasIndex := FIniFile.ReadInteger(SEC_AUDIO, KEY_RESAMPLE_ANTI_ALIAS, VAL_DEF_ANTI_ALIAS_IDX);

  Data.Audio.BypassThreshold    := FIniFile.ReadInteger(SEC_AUDIO, KEY_BYPASS_THRESHOLD, VAL_DEF_BYPASS_THRESH);

  Data.Audio.TargetSampleRate44 := FIniFile.ReadInteger(SEC_AUDIO, KEY_TARGET_44, VAL_DEF_SAMPLERATE44);
  Data.Audio.TargetSampleRate48 := FIniFile.ReadInteger(SEC_AUDIO, KEY_TARGET_48, VAL_DEF_SAMPLERATE48);

  Data.Audio.PCMBufferMs            := FIniFile.ReadInteger(SEC_AUDIO, KEY_BUFFER_MS, VAL_DEF_PCMBUFFER);
  Data.Audio.StartSilenceMs         := FIniFile.ReadInteger(SEC_AUDIO, KEY_START_SILENCE_MS, 0);
  Data.Audio.DisableResampleForDSD  := FIniFile.ReadBool(SEC_AUDIO, KEY_DSD_DISABLE_RESAMPLE, True);
  Data.Audio.DSDBufferMs            := FIniFile.ReadInteger(SEC_AUDIO, KEY_DSD_BUFFER_MS, VAL_DEF_DSDBUFFER);
  Data.Audio.DsdToPcmGain           := FIniFile.ReadInteger(SEC_AUDIO, KEY_DSD_GAIN, VAL_DEF_DSDGAIN);
  Data.Audio.DsdLowPassFilter       := FIniFile.ReadBool(SEC_AUDIO, KEY_DSD_LOWPASS, True);
  Data.Audio.ReplayGainMode         := FIniFile.ReadInteger(SEC_AUDIO, KEY_RG_MODE, VAL_DEF_RG_MODE);

  Data.Audio.ToneDirect   := FIniFile.ReadBool(SEC_AUDIO, KEY_TONE_DIRECT, True);
  Data.Audio.ToneBassDB   := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_BASS,   0);
  Data.Audio.ToneMidDB    := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_MID,    0);
  Data.Audio.ToneTrebleDB := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_TREBLE, 0);

  Data.Audio.ToneBassHz   := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_BASSHZ,   VAL_DEF_BASSHZ);
  Data.Audio.ToneMidHz    := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_MIDHZ,    VAL_DEF_MIDHZ);
  Data.Audio.ToneTrebleHz := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_TREBLEHZ, VAL_DEF_TREBLEHZ);

  // The low mid and high mid bands
  Data.Audio.ToneLowMidDB := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_LOWMID,    0);
  Data.Audio.ToneHighMidDB := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_HIGHMID,   0);
  Data.Audio.ToneLowMidHz  := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_LOWMIDHZ,  VAL_DEF_LOWMIDHZ);
  Data.Audio.ToneHighMidHz := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_HIGHMIDHZ, VAL_DEF_HIGHMIDHZ);
  Data.Audio.ToneLowMidWidth  := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_LOWMIDWIDTH,  TONE_WIDTH_NORMAL);
  Data.Audio.ToneMidWidth     := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_MIDWIDTH,     TONE_WIDTH_NORMAL);
  Data.Audio.ToneHighMidWidth := FIniFile.ReadInteger(SEC_AUDIO, KEY_TONE_HIGHMIDWIDTH, TONE_WIDTH_NORMAL);
  // Settings written with three bands: the Mid band could be at 220 Hz ..
  // 3 kHz. Its setting moves to the band that has that frequency now, so it
  // sounds as it did (the filters are the same; a band at 0 dB is skipped).
  if not FIniFile.ValueExists(SEC_AUDIO, KEY_TONE_LOWMIDHZ) then
    MoveThreeBandMid(Data.Audio.ToneMidHz, Data.Audio.ToneMidDB,
      Data.Audio.ToneLowMidHz, Data.Audio.ToneLowMidDB,
      Data.Audio.ToneHighMidHz, Data.Audio.ToneHighMidDB);

  Data.AccordionEnabled  := FIniFile.ReadBool(SEC_LIBRARY, KEY_ACCORDION, False);
  Data.DoubleClickAction := FIniFile.ReadInteger(SEC_LIBRARY, KEY_DBL_CLICK, VAL_DEF_DBL_CLICK);
  Data.LibraryTiles      := FIniFile.ReadBool(SEC_LIBRARY, KEY_LIB_TILES, False);
  Data.LeftPanelWidthTiles := FIniFile.ReadInteger(SEC_WINDOW, KEY_PANEL_LEFT_TILES, 0);
  Data.LibraryTileSize   := FIniFile.ReadInteger(SEC_LIBRARY, KEY_LIB_TILE_SIZE, 2);
  Data.LibraryTileSort   := FIniFile.ReadInteger(SEC_LIBRARY, KEY_LIB_TILE_SORT, 0);
  Data.LibraryTileSortRev := FIniFile.ReadBool(SEC_LIBRARY, KEY_LIB_TILE_SORT_REV, False);
  Data.AutoRescanLibrary := FIniFile.ReadBool(SEC_LIBRARY, KEY_AUTO_RESCAN, False);

  Data.DarkMode          := FIniFile.ReadBool(SEC_UI, KEY_DARK_MODE, True);
  Data.ShowLibArtist     := FIniFile.ReadBool(SEC_UI, KEY_SHOW_LIB_ARTIST, True);
  Data.ShowLibComposer   := FIniFile.ReadBool(SEC_UI, KEY_SHOW_LIB_COMPOSER, False);
  Data.ShowLibAlbum      := FIniFile.ReadBool(SEC_UI, KEY_SHOW_LIB_ALBUM,  True);
  Data.ShowLibGenre      := FIniFile.ReadBool(SEC_UI, KEY_SHOW_LIB_GENRE,  True);

  Data.DefaultGroupingMode := FIniFile.ReadInteger(SEC_UI, KEY_GROUPING_MODE, VAL_DEF_GROUPING_MODE);
  Data.DefaultHeaderFormat := FIniFile.ReadString(SEC_UI, KEY_HEADER_FORMAT, FMT_DEFAULT[fkHeader]);
  Data.DefaultTrackFormat  := FIniFile.ReadString(SEC_UI, KEY_TRACK_FORMAT,  FMT_DEFAULT[fkTrack]);
  Data.CursorFollowsPlayback := FIniFile.ReadBool(SEC_UI, KEY_CURSOR_FOLLOWS, True);
  Data.StickyHeaders := FIniFile.ReadBool(SEC_UI, KEY_STICKY_HEADERS, True);
  Data.WorkHeadings  := FIniFile.ReadBool(SEC_UI, KEY_WORK_HEADINGS, True);
  Data.CompactRows   := FIniFile.ReadBool(SEC_UI, KEY_COMPACT_ROWS, False);

  Data.ShowPeakMeter := FIniFile.ReadBool(SEC_UI, KEY_SHOWPEAKMETER, True);
  Data.MeterSpectrum := FIniFile.ReadBool(SEC_UI, KEY_METERSPECTRUM, False);
  Data.WaveformSeekBar := FIniFile.ReadBool(SEC_UI, KEY_WAVEFORMSEEKBAR, True);
  Data.ShowRemainingTime := FIniFile.ReadBool(SEC_UI, KEY_SHOWREMAININGTIME, False);
  Data.FullScreenCoverColours := FIniFile.ReadBool(SEC_UI, KEY_FULLSCREENCOVERCOLOURS, True);
  // No key is built in (the source is public): the user's own
  // key, entered in Preferences > Network. While none is
  // set, a key file next to the program file is taken over; Save then keeps
  // it in the settings, so the file is only needed once.
  Data.LastFmApiKey  := Trim(FIniFile.ReadString(SEC_ADVANCED, KEY_LASTFM_API_KEY, ''));
  if Data.LastFmApiKey = '' then
    Data.LastFmApiKey := ReadLastFmKeyFile(ExtractFilePath(ParamStr(0)) + FILE_LASTFM_KEY);
  Data.CheckUpdatesAtStart := FIniFile.ReadBool(SEC_ADVANCED, KEY_CHECK_UPDATES, False);
  Data.ArtistInfoLanguage := Trim(FIniFile.ReadString(SEC_ADVANCED, KEY_ARTIST_LANGUAGE, ARTIST_LANG_AUTO));
  Data.BackupData := FIniFile.ReadBool(SEC_ADVANCED, KEY_BACKUP_DATA, True);
  Data.SkippedVersion := Trim(FIniFile.ReadString(SEC_ADVANCED, KEY_SKIPPED_VERSION, ''));
  Data.RemoteEnabled := FIniFile.ReadBool(SEC_REMOTE, KEY_REMOTE_ENABLED, False);
  Data.RemotePort := FIniFile.ReadInteger(SEC_REMOTE, KEY_REMOTE_PORT, REMOTE_PORT_DEFAULT);
  Data.RemoteCode := Trim(FIniFile.ReadString(SEC_REMOTE, KEY_REMOTE_CODE, ''));
  Data.RemoteDevices := '';
  for I := 1 to REMOTE_DEVICES_MAX do
  begin
    S := FIniFile.ReadString(SEC_REMOTE_DEVICES, KEY_REMOTE_DEVICE + IntToStr(I), '');
    if S <> '' then Data.RemoteDevices := Data.RemoteDevices + S + LineEnding;
  end;

  Data.Audio.UseHighResTimer  := FIniFile.ReadBool(SEC_AUDIO, KEY_USE_HIGHRES_TIMER, True);
  Data.Audio.OptimizeAffinity := FIniFile.ReadBool(SEC_AUDIO, KEY_OPTIMIZE_AFFINITY, True);
  Data.Audio.EnableMMCSS      := FIniFile.ReadBool(SEC_AUDIO, KEY_ENABLE_MMCSS, True);
  Data.Audio.KeepDrivesAwake  := FIniFile.ReadBool(SEC_AUDIO, KEY_KEEP_DRIVES_AWAKE, False);

  Data.ThemeMode   := SettingsAdjust(FIniFile.ReadInteger(SEC_UI, KEY_THEME_MODE, 0), 0, 2);
  Data.DarkMode     := Data.ThemeMode <> 1;
  Data.Accent       := SettingsAdjust(FIniFile.ReadInteger(SEC_UI, KEY_ACCENT, 0), 0, 5);
  Data.UIFontSize   := SettingsAdjust(FIniFile.ReadInteger(SEC_UI, KEY_UI_FONT_SIZE, 100), 80, 130);
  Data.Animations   := FIniFile.ReadBool(SEC_UI, KEY_ANIMATIONS, True);
  Data.GpuPaint     := FIniFile.ReadBool(SEC_UI, KEY_GPU_PAINT, True);
  Data.Muted        := FIniFile.ReadBool(SEC_AUDIO, KEY_MUTED, False);
  Data.ShuffleMode  := SettingsAdjust(FIniFile.ReadInteger(SEC_AUDIO, KEY_SHUFFLE, 0), 0, 2);
  Data.RepeatMode   := SettingsAdjust(FIniFile.ReadInteger(SEC_AUDIO, KEY_REPEAT, 0), 0, 2);
  Data.OutputApi    := SettingsAdjust(FIniFile.ReadInteger(SEC_AUDIO, KEY_OUTPUT_API, 0), 0, 1);
  Data.WasapiDeviceID := Data.Audio.DeviceID;
  Data.AsioDriverID := FIniFile.ReadString(SEC_AUDIO, KEY_ASIO_DRIVER, '');
  // on by default (network folders are never watched)
  Data.WatchFolders := FIniFile.ReadBool(SEC_LIBRARY, KEY_WATCH_FOLDERS, True);
  Data.ReadCueFiles := FIniFile.ReadBool(SEC_LIBRARY, KEY_READ_CUE_FILES, True);
  Data.CueEmbeddedChecked := FIniFile.ReadBool(SEC_LIBRARY, KEY_CUE_EMBEDDED_CHECKED, False);
  Data.CueCodePage := FIniFile.ReadInteger(SEC_LIBRARY, KEY_CUE_CODE_PAGE, 0);
  Data.CueCodePagesChecked := FIniFile.ReadBool(SEC_LIBRARY, KEY_CUE_CODE_PAGES_CHECKED, False);
  Data.RGScanThreads := FIniFile.ReadInteger(SEC_ADVANCED, KEY_RG_SCAN_THREADS, 1);
  Data.DetailedLog := FIniFile.ReadBool(SEC_ADVANCED, KEY_DETAILED_LOG, False);
  { Preferences opens on its first page with every card closed }
  Data.PrefsPage    := 0;
  Data.PrefsTabs    := '';
  LoadTonePresets;
  Data.LastAddDir   := FIniFile.ReadString(SEC_UI, KEY_LAST_ADD_DIR, '');
  SyncOutputDevice;

  SanitizeValues;
end;

procedure TAppSettings.SyncOutputDevice;
begin
  Data.Audio.OutputApi     := Data.OutputApi;
  // "Play DSD natively": DoP over WASAPI, native DSD over ASIO where possible
  Data.Audio.AsioNativeDsd := Data.Audio.UseDoP;
  if Data.OutputApi = 1 then
    Data.Audio.DeviceID := Data.AsioDriverID
  else
    Data.Audio.DeviceID := Data.WasapiDeviceID;
end;

{ Preset1, Preset2 ... until a number is missing; a line that is no preset is
  passed over }
procedure TAppSettings.LoadTonePresets;
var
  I: Integer;
  P: TTonePreset;
  Key: string;
  Choice: TSoundChoice;
begin
  Data.SoundChoices := nil;
  for I := 1 to SOUND_CHOICE_MAX do
  begin
    Key := KEY_SOUND_CHOICE + IntToStr(I);
    if not FIniFile.ValueExists(SEC_SOUND_CHOICES, Key) then Break;
    if SoundChoiceFromText(FIniFile.ReadString(SEC_SOUND_CHOICES, Key, ''), Choice) then
    begin
      SetLength(Data.SoundChoices, Length(Data.SoundChoices) + 1);
      Data.SoundChoices[High(Data.SoundChoices)] := Choice;
    end;
  end;
  Data.TonePresets := nil;
  for I := 1 to TONE_PRESET_MAX do
  begin
    Key := KEY_TONE_PRESET + IntToStr(I);
    if not FIniFile.ValueExists(SEC_TONE_PRESETS, Key) then Break;
    if TonePresetFromText(FIniFile.ReadString(SEC_TONE_PRESETS, Key, ''), P) then
    begin
      SetLength(Data.TonePresets, Length(Data.TonePresets) + 1);
      Data.TonePresets[High(Data.TonePresets)] := P;
    end;
  end;
end;

procedure TAppSettings.SanitizeValues;

  function IsValidIntOption(Value: Integer; const Options: array of TFormatDef): Boolean;
  var
    I: Integer;
  begin
    Result := False;
    for I := Low(Options) to High(Options) do
    begin
      if (Options[I].DataStr <> '') and
         (Value = StrToIntDef(Options[I].DataStr, VAL_SAFE_FALLBACK)) then
        Exit(True);
    end;
  end;


const
  MIN_TOOL_SIZE = 200;          // a tool window is never remembered smaller ...
  MAX_STORED_PIXELS = 20000;    // ... and no stored size is larger than this
  PREFS_PAGE_LAST = 11;         // the last page of Preferences (the dialog checks the number again)

  { a preset's frequencies are choices of their bands, and the low mid stays
    above the bass - as the tone control's own }
  procedure CheckPresetFreqs(var P: TTonePreset);
  begin
    if not IsValidIntOption(P.Hz[0], TONE_BASS_HZ_OPTIONS) then P.Hz[0] := VAL_DEF_BASSHZ;
    if not IsValidIntOption(P.Hz[1], TONE_LOWMID_HZ_OPTIONS) then P.Hz[1] := VAL_DEF_LOWMIDHZ;
    if not IsValidIntOption(P.Hz[2], TONE_MID_HZ_OPTIONS) then P.Hz[2] := VAL_DEF_MIDHZ;
    if not IsValidIntOption(P.Hz[3], TONE_HIGHMID_HZ_OPTIONS) then P.Hz[3] := VAL_DEF_HIGHMIDHZ;
    if not IsValidIntOption(P.Hz[4], TONE_TREBLE_HZ_OPTIONS) then P.Hz[4] := VAL_DEF_TREBLEHZ;
    if P.Hz[1] <= P.Hz[0] then P.Hz[1] := 300;
  end;

var
  ToneW, ToneH, I: Integer;
  SkipV: TVersionNumbers;

  procedure SaneToolSize(var W, H: Integer);
  begin
    if (W = 0) and (H = 0) then Exit;
    if (W < MIN_TOOL_SIZE) or (H < MIN_TOOL_SIZE) or (W > MAX_STORED_PIXELS) or (H > MAX_STORED_PIXELS) then
    begin
      W := 0;
      H := 0;
    end;
  end;

begin
  { one of the choices, else the automatic one }
  if FormatOptionByData(ARTIST_LANG_OPTIONS, Data.ArtistInfoLanguage) < 0 then
    Data.ArtistInfoLanguage := ARTIST_LANG_AUTO;
  if (Ord(Data.WinState) < Ord(Low(TWindowState))) or
     (Ord(Data.WinState) > Ord(High(TWindowState))) then
    Data.WinState := TWindowState(VAL_DEF_WIN_STATE)
  else if Data.WinState = wsMinimized then
    Data.WinState := wsNormal;

  // The main window: wholly on a monitor that is there now, above the
  // taskbar. (The rectangle around all monitors would not do: with monitors
  // of different sizes it has corners that no monitor shows.)
  if Data.WinWidth < MIN_FORM_WIDTH then Data.WinWidth := MIN_FORM_WIDTH;
  if Data.WinHeight < MIN_FORM_HEIGHT then Data.WinHeight := MIN_FORM_HEIGHT;
  if (Data.WinDpi < 48) or (Data.WinDpi > 960) then Data.WinDpi := 0;
  if (Data.WinLeft <> VAL_UNINITIALIZED_POS) and (Data.WinTop <> VAL_UNINITIALIZED_POS) then
    FitWindowToWorkAreas(MonitorWorkAreas, Data.WinLeft, Data.WinTop, Data.WinWidth, Data.WinHeight)
  else
  begin
    Data.WinLeft := VAL_UNINITIALIZED_POS;
    Data.WinTop := VAL_UNINITIALIZED_POS;
  end;

  // The Tone Control window: onto a monitor with its nominal size; the main
  // window fits it again with its real size when it is shown
  if (Data.ToneWinLeft = VAL_UNINITIALIZED_POS) or (Data.ToneWinTop = VAL_UNINITIALIZED_POS) then
  begin
    Data.ToneWinLeft := VAL_UNINITIALIZED_POS;
    Data.ToneWinTop := VAL_UNINITIALIZED_POS;
  end
  else
  begin
    ToneW := FORM_TONE_POPUP_WIDTH;
    ToneH := FORM_TONE_POPUP_HEIGHT;
    FitWindowToWorkAreas(MonitorWorkAreas, Data.ToneWinLeft, Data.ToneWinTop, ToneW, ToneH);
  end;

  // The mini player: both or none; the main window fits it onto a monitor
  // with its real size when it is shown
  if (Data.MiniLeft = VAL_UNINITIALIZED_POS) or (Data.MiniTop = VAL_UNINITIALIZED_POS) then
  begin
    Data.MiniLeft := VAL_UNINITIALIZED_POS;
    Data.MiniTop := VAL_UNINITIALIZED_POS;
  end;

  // The remembered sizes of the tool windows (96-DPI units; 0 = none): a
  // size that cannot be right is forgotten, the window opens at its default
  SaneToolSize(Data.CoverWinW, Data.CoverWinH);
  SaneToolSize(Data.ArtistWinW, Data.ArtistWinH);
  SaneToolSize(Data.PropsWinW, Data.PropsWinH);

  // The panes (unscaled; the main window fits them to its own size)
  Data.TopPanelHeight := SettingsAdjust(Data.TopPanelHeight, 0, MAX_STORED_PIXELS);
  Data.LeftPanelWidth := SettingsAdjust(Data.LeftPanelWidth, 0, MAX_STORED_PIXELS);
  Data.LeftPanelWidthTiles := SettingsAdjust(Data.LeftPanelWidthTiles, 0, MAX_STORED_PIXELS);
  if Data.LibraryTopRow < 0 then Data.LibraryTopRow := 0;
  if Data.LibraryTilesScroll < 0 then Data.LibraryTilesScroll := 0;
  Data.LibraryFontSize  := SettingsAdjust(Data.LibraryFontSize,  FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  Data.PlayListFontSize := SettingsAdjust(Data.PlayListFontSize, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  Data.ThemeMode  := SettingsAdjust(Data.ThemeMode, 0, 2);
  Data.Accent     := SettingsAdjust(Data.Accent, 0, 5);
  Data.UIFontSize := SettingsAdjust(Data.UIFontSize, 80, 130);
  Data.PrefsPage := SettingsAdjust(Data.PrefsPage, 0, PREFS_PAGE_LAST);

  if Trim(Data.ActivePlaylist) = '' then
    Data.ActivePlaylist := LBL_DEFAULT_PLAYLIST;

  { a skipped version is a version number or nothing }
  if not ParseVersion(Data.SkippedVersion, SkipV) then Data.SkippedVersion := '';
  if (Data.RemotePort < REMOTE_PORT_MIN) or (Data.RemotePort > REMOTE_PORT_MAX) then
    Data.RemotePort := REMOTE_PORT_DEFAULT;

  if not IsFieldFormat(fkHeader, Data.DefaultHeaderFormat) then
    Data.DefaultHeaderFormat := FMT_DEFAULT[fkHeader];

  if not IsFieldFormat(fkTrack, Data.DefaultTrackFormat) then
    Data.DefaultTrackFormat := FMT_DEFAULT[fkTrack];

  Data.Volume := SettingsAdjust(Data.Volume, VAL_MIN_VOLUME, VAL_MAX_VOLUME);

  if not IsValidIntOption(Data.RGScanThreads, RG_THREADS_OPTIONS) then
    Data.RGScanThreads := 1;
  if not IsValidIntOption(Data.CueCodePage, CUE_CODE_PAGE_OPTIONS) then
    Data.CueCodePage := 0;

  Data.Audio.PreampDB := Round(Data.Audio.PreampDB);
  if not IsValidIntOption(Round(Data.Audio.PreampDB), PREAMP_DB_OPTIONS) then
    Data.Audio.PreampDB := VAL_DEF_PREAMP_DB;

  if not IsValidIntOption(Data.Audio.DsdToPcmGain, DSD_GAIN_OPTIONS) then
    Data.Audio.DsdToPcmGain := VAL_DEF_DSDGAIN;

  Data.Audio.ToneBassDB   := SettingsAdjust(Data.Audio.ToneBassDB,   VAL_MIN_TONE_GAIN, VAL_MAX_TONE_GAIN);
  Data.Audio.ToneMidDB    := SettingsAdjust(Data.Audio.ToneMidDB,    VAL_MIN_TONE_GAIN, VAL_MAX_TONE_GAIN);
  Data.Audio.ToneTrebleDB := SettingsAdjust(Data.Audio.ToneTrebleDB, VAL_MIN_TONE_GAIN, VAL_MAX_TONE_GAIN);
  Data.Audio.ToneLowMidDB  := SettingsAdjust(Data.Audio.ToneLowMidDB,  VAL_MIN_TONE_GAIN, VAL_MAX_TONE_GAIN);
  Data.Audio.ToneHighMidDB := SettingsAdjust(Data.Audio.ToneHighMidDB, VAL_MIN_TONE_GAIN, VAL_MAX_TONE_GAIN);

  if not IsValidIntOption(Data.Audio.ToneBassHz, TONE_BASS_HZ_OPTIONS) then
    Data.Audio.ToneBassHz := VAL_DEF_BASSHZ;

  if not IsValidIntOption(Data.Audio.ToneMidHz, TONE_MID_HZ_OPTIONS) then
    Data.Audio.ToneMidHz := VAL_DEF_MIDHZ;

  if not IsValidIntOption(Data.Audio.ToneTrebleHz, TONE_TREBLE_HZ_OPTIONS) then
    Data.Audio.ToneTrebleHz := VAL_DEF_TREBLEHZ;

  if not IsValidIntOption(Data.Audio.ToneLowMidHz, TONE_LOWMID_HZ_OPTIONS) then
    Data.Audio.ToneLowMidHz := VAL_DEF_LOWMIDHZ;

  if not IsValidIntOption(Data.Audio.ToneHighMidHz, TONE_HIGHMID_HZ_OPTIONS) then
    Data.Audio.ToneHighMidHz := VAL_DEF_HIGHMIDHZ;

  // The only two bands whose choices meet are bass (up to
  // 250 Hz) and low mid (from 220 Hz): the low mid stays above the bass
  if Data.Audio.ToneLowMidHz <= Data.Audio.ToneBassHz then
    Data.Audio.ToneLowMidHz := 300;

  // (a width that is no choice is the normal one, not the nearest)
  if (Data.Audio.ToneLowMidWidth < 0) or (Data.Audio.ToneLowMidWidth > TONE_WIDTH_MAX) then Data.Audio.ToneLowMidWidth := TONE_WIDTH_NORMAL;
  if (Data.Audio.ToneMidWidth < 0) or (Data.Audio.ToneMidWidth > TONE_WIDTH_MAX) then Data.Audio.ToneMidWidth := TONE_WIDTH_NORMAL;
  if (Data.Audio.ToneHighMidWidth < 0) or (Data.Audio.ToneHighMidWidth > TONE_WIDTH_MAX) then Data.Audio.ToneHighMidWidth := TONE_WIDTH_NORMAL;

  SanitizeTonePresets(Data.TonePresets);
  SanitizeSoundChoices(Data.SoundChoices);
  for I := 0 to High(Data.TonePresets) do
    CheckPresetFreqs(Data.TonePresets[I]);

  if not IsValidIntOption(Data.Audio.PCMBufferMs, BUFFER_SIZE_OPTIONS) then
    Data.Audio.PCMBufferMs := VAL_DEF_PCMBUFFER;

  if not IsValidIntOption(Data.Audio.StartSilenceMs, START_SILENCE_OPTIONS) then
    Data.Audio.StartSilenceMs := 0;

  if not IsValidIntOption(Data.Audio.DSDBufferMs, BUFFER_SIZE_OPTIONS) then
    Data.Audio.DSDBufferMs := VAL_DEF_DSDBUFFER;

  if not IsValidIntOption(Data.Audio.TargetSampleRate44, TARGET_RATE_44_OPTIONS) then
    Data.Audio.TargetSampleRate44 := VAL_DEF_SAMPLERATE44;

  if not IsValidIntOption(Data.Audio.TargetSampleRate48, TARGET_RATE_48_OPTIONS) then
    Data.Audio.TargetSampleRate48 := VAL_DEF_SAMPLERATE48;

  if not IsValidIntOption(Data.Audio.BypassThreshold, BYPASS_THRESH_OPTIONS) then
    Data.Audio.BypassThreshold := VAL_DEF_BYPASS_THRESH;

  Data.Audio.ReplayGainMode         := SettingsAdjust(Data.Audio.ReplayGainMode,         0, High(REPLAYGAIN_OPTIONS));
  Data.Audio.ResampleQuality        := SettingsAdjust(Data.Audio.ResampleQuality,        0, High(RESAMPLE_QUAL_OPTIONS));
  Data.Audio.UpsamplePhase          := SettingsAdjust(Data.Audio.UpsamplePhase,          0, High(PHASE_OPTIONS));
  Data.Audio.DownsamplePhase        := SettingsAdjust(Data.Audio.DownsamplePhase,        0, High(PHASE_OPTIONS));
  Data.Audio.ResampleBandWidthIndex := SettingsAdjust(Data.Audio.ResampleBandWidthIndex, 0, High(BANDWIDTH_OPTIONS));
  Data.Audio.ResampleAntiAliasIndex := SettingsAdjust(Data.Audio.ResampleAntiAliasIndex, 0, High(ANTI_ALIAS_OPTIONS));
  Data.DefaultGroupingMode          := SettingsAdjust(Data.DefaultGroupingMode,          0, High(GROUPING_MODE_OPTIONS));
  Data.DoubleClickAction            := SettingsAdjust(Data.DoubleClickAction,            0, High(DBLCLICK_OPTIONS));
  Data.LibraryTileSize              := SettingsAdjust(Data.LibraryTileSize,              0, 3);
  Data.LibraryTileSort              := SettingsAdjust(Data.LibraryTileSort,              0, 5);
end;

procedure TAppSettings.TakeWindow(AForm: TForm);
var
  State: TWindowState;
  Placement: TWindowPlacement;
begin
  { a window closed while it is minimized comes back as it was before it was
    minimized: maximized when Windows would restore it to that }
  State := AForm.WindowState;
  if (State = wsMinimized) and AForm.HandleAllocated then
  begin
    Placement := Default(TWindowPlacement);
    Placement.length := SizeOf(Placement);
    if GetWindowPlacement(AForm.Handle, @Placement) and
       ((Placement.flags and 2 { WPF_RESTORETOMAXIMIZED }) <> 0) then
      State := wsMaximized
    else
      State := wsNormal;
  end;
  Data.WinState := State;

  // Always persist normal/restored window bounds even when closing Maximized!
  if AForm.WindowState = wsNormal then
  begin
    Data.WinLeft   := PlaceToStore(AForm.Left);
    Data.WinTop    := PlaceToStore(AForm.Top);
    Data.WinWidth  := AForm.Width;
    Data.WinHeight := AForm.Height;
    Data.WinDpi    := AForm.PixelsPerInch;
  end
  else if (AForm.RestoredWidth > 0) and (AForm.RestoredHeight > 0) then
  begin
    Data.WinLeft   := PlaceToStore(AForm.RestoredLeft);
    Data.WinTop    := PlaceToStore(AForm.RestoredTop);
    Data.WinWidth  := AForm.RestoredWidth;
    Data.WinHeight := AForm.RestoredHeight;
    Data.WinDpi    := AForm.PixelsPerInch;
  end;
end;

function TAppSettings.Save(AForm: TForm): Boolean;
begin
  TakeWindow(AForm);
  Result := SaveValues;
end;

{ Every setting as its key in AIni. Keys and sections that are in AIni and
  not written here stay as they are - a later version's, which an earlier
  one must not drop - except the presets, whose section is written as a
  whole, and the keys that are no longer stored. }
procedure TAppSettings.WriteValues(AIni: TMemIniFile);
var
  I: Integer;
  Devs: TStringList;
begin
  AIni.WriteInteger(SEC_MAIN, KEY_MOD_VERSION, Data.ModificationVersion);
  AIni.WriteInteger(SEC_WINDOW, KEY_WIN_STATE, Ord(Data.WinState));
  AIni.WriteInteger(SEC_WINDOW, KEY_WIN_LEFT,   Data.WinLeft);
  AIni.WriteInteger(SEC_WINDOW, KEY_WIN_TOP,    Data.WinTop);
  AIni.WriteInteger(SEC_WINDOW, KEY_WIN_WIDTH,  Data.WinWidth);
  AIni.WriteInteger(SEC_WINDOW, KEY_WIN_HEIGHT, Data.WinHeight);
  AIni.WriteInteger(SEC_WINDOW, KEY_WIN_DPI,    Data.WinDpi);

  AIni.WriteInteger(SEC_WINDOW, KEY_PANEL_TOP,  Data.TopPanelHeight);
  AIni.WriteInteger(SEC_WINDOW, KEY_PANEL_LEFT, Data.LeftPanelWidth);
  AIni.WriteInteger(SEC_WINDOW, KEY_PANEL_LEFT_TILES, Data.LeftPanelWidthTiles);

  AIni.WriteString(SEC_WINDOW, KEY_LIB_SELECTION,  Data.LibrarySelection);
  AIni.WriteString(SEC_WINDOW, KEY_LIB_EXPANDED,   Data.LibraryExpanded);
  AIni.WriteInteger(SEC_WINDOW, KEY_LIB_TOP_ROW,   Data.LibraryTopRow);
  AIni.WriteBool(SEC_WINDOW, KEY_LIB_TILES_ALL,    Data.LibraryTilesAll);
  AIni.WriteInteger(SEC_WINDOW, KEY_LIB_TILES_SCROLL, Data.LibraryTilesScroll);
  AIni.WriteString(SEC_WINDOW, KEY_PLAY_SELECTION, Data.PlaylistSelection);
  AIni.WriteString(SEC_UI, KEY_ACTIVE_PLAYLIST,    Data.ActivePlaylist);

  AIni.WriteInteger(SEC_WINDOW, KEY_TONE_WIN_LEFT, Data.ToneWinLeft);
  AIni.WriteInteger(SEC_WINDOW, KEY_TONE_WIN_TOP,  Data.ToneWinTop);
  AIni.WriteInteger(SEC_WINDOW, KEY_MINI_LEFT,     Data.MiniLeft);
  AIni.WriteInteger(SEC_WINDOW, KEY_MINI_TOP,      Data.MiniTop);
  AIni.WriteBool(SEC_WINDOW, KEY_FULL_SCREEN_VIEW, Data.FullScreenView);
  AIni.WriteInteger(SEC_WINDOW, KEY_COVER_WIN_W,   Data.CoverWinW);
  AIni.WriteInteger(SEC_WINDOW, KEY_COVER_WIN_H,   Data.CoverWinH);
  AIni.WriteInteger(SEC_WINDOW, KEY_ARTIST_WIN_W,  Data.ArtistWinW);
  AIni.WriteInteger(SEC_WINDOW, KEY_ARTIST_WIN_H,  Data.ArtistWinH);
  AIni.WriteInteger(SEC_WINDOW, KEY_PROPS_WIN_W,   Data.PropsWinW);
  AIni.WriteInteger(SEC_WINDOW, KEY_PROPS_WIN_H,   Data.PropsWinH);

  Data.LibraryFontSize  := SettingsAdjust(Data.LibraryFontSize,  FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  Data.PlayListFontSize := SettingsAdjust(Data.PlayListFontSize, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);

  AIni.WriteInteger(SEC_UI, KEY_LIBRARYFONTSIZE,  Data.LibraryFontSize);
  AIni.WriteInteger(SEC_UI, KEY_PLAYLISTFONTSIZE, Data.PlayListFontSize);

  // The WASAPI device (the ASIO driver has its own key)
  AIni.WriteString(SEC_AUDIO, KEY_DEVICE_ID,     Data.WasapiDeviceID);
  AIni.WriteBool(SEC_AUDIO, KEY_DOP,             Data.Audio.UseDoP);
  AIni.WriteBool(SEC_AUDIO, KEY_RESAMPLE,        Data.Audio.ResamplePCM);
  AIni.WriteInteger(SEC_AUDIO, KEY_VOLUME,       Data.Volume);
  AIni.WriteBool(SEC_AUDIO, KEY_VOLUME_LOCKED,   Data.Audio.VolumeLocked);

  AIni.WriteInteger(SEC_AUDIO, KEY_PREAMP_DB,       Round(Data.Audio.PreampDB));
  AIni.WriteBool(SEC_AUDIO, KEY_ENABLE_SOFTCLIP,    Data.Audio.EnableSoftClipping);
  AIni.WriteBool(SEC_AUDIO, KEY_AUTO_HEADROOM,      Data.Audio.AutoHeadroom);
  AIni.WriteBool(SEC_AUDIO, KEY_HEADROOM_MERGED,    True);

  AIni.WriteInteger(SEC_AUDIO, KEY_RESAMPLE_QUAL,       Data.Audio.ResampleQuality);
  AIni.WriteInteger(SEC_AUDIO, KEY_UPSAMPLE_PHASE,      Data.Audio.UpsamplePhase);
  AIni.WriteInteger(SEC_AUDIO, KEY_DOWNSAMPLE_PHASE,    Data.Audio.DownsamplePhase);
  AIni.WriteInteger(SEC_AUDIO, KEY_BYPASS_THRESHOLD,    Data.Audio.BypassThreshold);
  AIni.WriteInteger(SEC_AUDIO, KEY_RESAMPLE_BANDWIDTH,  Data.Audio.ResampleBandWidthIndex);
  AIni.WriteInteger(SEC_AUDIO, KEY_RESAMPLE_ANTI_ALIAS, Data.Audio.ResampleAntiAliasIndex);

  AIni.WriteInteger(SEC_AUDIO, KEY_TARGET_44, Data.Audio.TargetSampleRate44);
  AIni.WriteInteger(SEC_AUDIO, KEY_TARGET_48, Data.Audio.TargetSampleRate48);
  AIni.WriteInteger(SEC_AUDIO, KEY_BUFFER_MS, Data.Audio.PCMBufferMs);
  AIni.WriteInteger(SEC_AUDIO, KEY_START_SILENCE_MS, Data.Audio.StartSilenceMs);

  AIni.WriteBool(SEC_AUDIO, KEY_DSD_DISABLE_RESAMPLE, Data.Audio.DisableResampleForDSD);
  AIni.WriteInteger(SEC_AUDIO, KEY_DSD_BUFFER_MS,     Data.Audio.DSDBufferMs);
  AIni.WriteInteger(SEC_AUDIO, KEY_DSD_GAIN,          Data.Audio.DsdToPcmGain);
  AIni.WriteBool(SEC_AUDIO, KEY_DSD_LOWPASS,          Data.Audio.DsdLowPassFilter);
  AIni.WriteInteger(SEC_AUDIO, KEY_RG_MODE,           Data.Audio.ReplayGainMode);

  AIni.WriteBool(SEC_AUDIO, KEY_TONE_DIRECT,     Data.Audio.ToneDirect);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_BASS,    Data.Audio.ToneBassDB);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_MID,     Data.Audio.ToneMidDB);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_TREBLE,  Data.Audio.ToneTrebleDB);

  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_BASSHZ,   Data.Audio.ToneBassHz);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_MIDHZ,    Data.Audio.ToneMidHz);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_TREBLEHZ, Data.Audio.ToneTrebleHz);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_LOWMID,     Data.Audio.ToneLowMidDB);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_HIGHMID,    Data.Audio.ToneHighMidDB);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_LOWMIDHZ,   Data.Audio.ToneLowMidHz);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_HIGHMIDHZ,  Data.Audio.ToneHighMidHz);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_LOWMIDWIDTH,  Data.Audio.ToneLowMidWidth);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_MIDWIDTH,     Data.Audio.ToneMidWidth);
  AIni.WriteInteger(SEC_AUDIO, KEY_TONE_HIGHMIDWIDTH, Data.Audio.ToneHighMidWidth);
  AIni.EraseSection(SEC_TONE_PRESETS);
  for I := 0 to High(Data.TonePresets) do
    AIni.WriteString(SEC_TONE_PRESETS, KEY_TONE_PRESET + IntToStr(I + 1), TonePresetToText(Data.TonePresets[I]));
  AIni.EraseSection(SEC_SOUND_CHOICES);
  for I := 0 to High(Data.SoundChoices) do
    AIni.WriteString(SEC_SOUND_CHOICES, KEY_SOUND_CHOICE + IntToStr(I + 1), SoundChoiceToText(Data.SoundChoices[I]));

  AIni.WriteBool(SEC_LIBRARY, KEY_ACCORDION,       Data.AccordionEnabled);
  AIni.WriteInteger(SEC_LIBRARY, KEY_DBL_CLICK,    Data.DoubleClickAction);
  AIni.WriteBool(SEC_LIBRARY, KEY_LIB_TILES,       Data.LibraryTiles);
  AIni.WriteInteger(SEC_LIBRARY, KEY_LIB_TILE_SIZE, Data.LibraryTileSize);
  AIni.WriteInteger(SEC_LIBRARY, KEY_LIB_TILE_SORT, Data.LibraryTileSort);
  AIni.WriteBool(SEC_LIBRARY, KEY_LIB_TILE_SORT_REV, Data.LibraryTileSortRev);
  AIni.WriteBool(SEC_LIBRARY, KEY_AUTO_RESCAN,     Data.AutoRescanLibrary);
  AIni.WriteBool(SEC_UI, KEY_DARK_MODE,            Data.DarkMode);

  AIni.WriteBool(SEC_UI, KEY_SHOW_LIB_ARTIST,      Data.ShowLibArtist);
  AIni.WriteBool(SEC_UI, KEY_SHOW_LIB_COMPOSER,    Data.ShowLibComposer);
  AIni.WriteBool(SEC_UI, KEY_SHOW_LIB_ALBUM,       Data.ShowLibAlbum);
  AIni.WriteBool(SEC_UI, KEY_SHOW_LIB_GENRE,       Data.ShowLibGenre);

  AIni.WriteInteger(SEC_UI, KEY_GROUPING_MODE,     Data.DefaultGroupingMode);
  AIni.WriteString(SEC_UI, KEY_HEADER_FORMAT,      Data.DefaultHeaderFormat);
  AIni.WriteString(SEC_UI, KEY_TRACK_FORMAT,       Data.DefaultTrackFormat);
  AIni.WriteBool(SEC_UI, KEY_CURSOR_FOLLOWS,       Data.CursorFollowsPlayback);
  AIni.WriteBool(SEC_UI, KEY_STICKY_HEADERS,       Data.StickyHeaders);
  AIni.WriteBool(SEC_UI, KEY_WORK_HEADINGS,        Data.WorkHeadings);
  AIni.WriteBool(SEC_UI, KEY_COMPACT_ROWS,         Data.CompactRows);

  AIni.WriteBool(SEC_UI, KEY_SHOWPEAKMETER,        Data.ShowPeakMeter);
  AIni.WriteBool(SEC_UI, KEY_METERSPECTRUM,        Data.MeterSpectrum);
  AIni.WriteBool(SEC_UI, KEY_WAVEFORMSEEKBAR,      Data.WaveformSeekBar);
  AIni.WriteBool(SEC_UI, KEY_SHOWREMAININGTIME,    Data.ShowRemainingTime);
  AIni.WriteBool(SEC_UI, KEY_FULLSCREENCOVERCOLOURS, Data.FullScreenCoverColours);
  // The key the user entered (empty = none, see Load)
  AIni.WriteString(SEC_ADVANCED, KEY_LASTFM_API_KEY, Data.LastFmApiKey);
  AIni.WriteBool(SEC_ADVANCED, KEY_CHECK_UPDATES, Data.CheckUpdatesAtStart);
  AIni.WriteString(SEC_ADVANCED, KEY_ARTIST_LANGUAGE, Data.ArtistInfoLanguage);
  AIni.WriteBool(SEC_ADVANCED, KEY_BACKUP_DATA, Data.BackupData);
  AIni.WriteString(SEC_ADVANCED, KEY_SKIPPED_VERSION, Data.SkippedVersion);
  AIni.WriteBool(SEC_REMOTE, KEY_REMOTE_ENABLED, Data.RemoteEnabled);
  AIni.WriteInteger(SEC_REMOTE, KEY_REMOTE_PORT, Data.RemotePort);
  AIni.WriteString(SEC_REMOTE, KEY_REMOTE_CODE, Data.RemoteCode);
  { the devices as a whole: a device that was removed leaves no key behind }
  AIni.EraseSection(SEC_REMOTE_DEVICES);
  Devs := TStringList.Create;
  try
    Devs.Text := Data.RemoteDevices;
    for I := 0 to Devs.Count - 1 do
      if (I < REMOTE_DEVICES_MAX) and (Devs[I] <> '') then
        AIni.WriteString(SEC_REMOTE_DEVICES, KEY_REMOTE_DEVICE + IntToStr(I + 1), Devs[I]);
  finally
    Devs.Free;
  end;

  AIni.WriteBool(SEC_AUDIO, KEY_USE_HIGHRES_TIMER, Data.Audio.UseHighResTimer);
  AIni.WriteBool(SEC_AUDIO, KEY_OPTIMIZE_AFFINITY, Data.Audio.OptimizeAffinity);
  AIni.WriteBool(SEC_AUDIO, KEY_ENABLE_MMCSS,      Data.Audio.EnableMMCSS);
  AIni.WriteBool(SEC_AUDIO, KEY_KEEP_DRIVES_AWAKE, Data.Audio.KeepDrivesAwake);

  AIni.WriteInteger(SEC_UI, KEY_THEME_MODE,    Data.ThemeMode);
  AIni.WriteInteger(SEC_UI, KEY_ACCENT,         Data.Accent);
  AIni.WriteInteger(SEC_UI, KEY_UI_FONT_SIZE,   Data.UIFontSize);
  AIni.WriteBool(SEC_UI, KEY_ANIMATIONS,        Data.Animations);
  AIni.WriteBool(SEC_UI, KEY_GPU_PAINT,         Data.GpuPaint);
  AIni.WriteBool(SEC_AUDIO, KEY_MUTED,          Data.Muted);
  AIni.WriteInteger(SEC_AUDIO, KEY_SHUFFLE,     Data.ShuffleMode);
  AIni.WriteInteger(SEC_AUDIO, KEY_REPEAT,      Data.RepeatMode);
  AIni.WriteInteger(SEC_AUDIO, KEY_OUTPUT_API,  Data.OutputApi);
  AIni.WriteString(SEC_AUDIO, KEY_ASIO_DRIVER,  Data.AsioDriverID);
  AIni.WriteBool(SEC_LIBRARY, KEY_WATCH_FOLDERS, Data.WatchFolders);
  AIni.WriteBool(SEC_LIBRARY, KEY_READ_CUE_FILES, Data.ReadCueFiles);
  AIni.WriteBool(SEC_LIBRARY, KEY_CUE_EMBEDDED_CHECKED, Data.CueEmbeddedChecked);
  AIni.WriteInteger(SEC_LIBRARY, KEY_CUE_CODE_PAGE, Data.CueCodePage);
  AIni.WriteBool(SEC_LIBRARY, KEY_CUE_CODE_PAGES_CHECKED, Data.CueCodePagesChecked);
  AIni.WriteInteger(SEC_ADVANCED, KEY_RG_SCAN_THREADS, Data.RGScanThreads);
  AIni.WriteBool(SEC_ADVANCED, KEY_DETAILED_LOG, Data.DetailedLog);
  { no longer stored: the keys of a settings file that has them are taken out }
  AIni.DeleteKey(SEC_UI, KEY_PREFS_PAGE);
  AIni.DeleteKey(SEC_UI, KEY_PREFS_CARDS);
  AIni.DeleteKey(SEC_ADVANCED, KEY_ALWAYS_SAVE_LOG);   // the log is saved at every exit
  AIni.WriteString(SEC_UI, KEY_LAST_ADD_DIR,    Data.LastAddDir);
end;

{ The values as WriteValues writes them, as one text: what a save would put
  into the file for the settings as they are now. Data is left as it is. }
function TAppSettings.ValuesText: string;
var
  Scratch : TMemIniFile;
  Lines   : TStringList;
  Kept    : TAppSettingsData;
begin
  Kept    := Data;
  Scratch := TMemIniFile.Create('');
  Lines   := TStringList.Create;
  try
    SanitizeValues;
    WriteValues(Scratch);
    Scratch.GetStrings(Lines);
    Result := Lines.Text;
  finally
    Data := Kept;
    Lines.Free;
    Scratch.Free;
  end;
end;

{ What was read is remembered: the text to compare later settings with, and -
  for a file that a later build has written - the file's own values and the
  values this build makes of them (KeepNewerValues). }
procedure TAppSettings.NoteLoaded;
var
  Lines: TStringList;
begin
  FreeAndNil(FLoaded);
  FreeAndNil(FBaseline);
  FFileBuild := FIniFile.ReadInteger(SEC_MAIN, KEY_SETTINGS_BUILD, 0);
  FFromNewer := FFileBuild > SettingsWriterBuild;
  if FFromNewer then
  begin
    FLoaded := TMemIniFile.Create('');
    Lines := TStringList.Create;
    try
      FIniFile.GetStrings(Lines);
      FLoaded.SetStrings(Lines);
    finally
      Lines.Free;
    end;
    FBaseline := TMemIniFile.Create('');
    WriteValues(FBaseline);
  end;
  FSavedText := ValuesText;
  FSeenText  := FSavedText;
end;

{ A file of a later build can hold values this build does not take - a choice
  it does not have yet - and reading has put them to a default. Such a value
  goes back into the file as it was read, unless it was changed since. }
procedure TAppSettings.KeepNewerValues;
var
  Secs, Keys : TStringList;
  I, J       : Integer;
  WasRead, Made : string;
begin
  Secs := TStringList.Create;
  Keys := TStringList.Create;
  try
    FLoaded.ReadSections(Secs);
    for I := 0 to Secs.Count - 1 do
    begin
      FLoaded.ReadSection(Secs[I], Keys);
      for J := 0 to Keys.Count - 1 do
      begin
        WasRead := FLoaded.ReadString(Secs[I], Keys[J], '');
        Made    := FBaseline.ReadString(Secs[I], Keys[J], '');
        if (WasRead <> Made) and (FIniFile.ReadString(Secs[I], Keys[J], '') = Made) then
          FIniFile.WriteString(Secs[I], Keys[J], WasRead);
      end;
    end;
  finally
    Keys.Free;
    Secs.Free;
  end;
end;

{ AKey = AValue as the first key of the file: every section and key is taken
  out and put back behind it, in the order they had }
procedure PutKeyFirst(AIni: TMemIniFile; const ASection, AKey, AValue: string);
var
  Secs, Keys, All : TStringList;
  I, J, P1, P2    : Integer;
  S               : string;
begin
  Secs := TStringList.Create;
  Keys := TStringList.Create;
  All  := TStringList.Create;
  try
    AIni.ReadSections(Secs);
    for I := 0 to Secs.Count - 1 do
    begin
      AIni.ReadSection(Secs[I], Keys);
      for J := 0 to Keys.Count - 1 do
        if Keys[J] <> '' then
          All.Add(Secs[I] + #1 + Keys[J] + #1 + AIni.ReadString(Secs[I], Keys[J], ''));
    end;
    AIni.Clear;
    AIni.WriteString(ASection, AKey, AValue);
    for I := 0 to All.Count - 1 do
    begin
      S  := All[I];
      P1 := Pos(#1, S);
      P2 := PosEx(#1, S, P1 + 1);
      AIni.WriteString(Copy(S, 1, P1 - 1), Copy(S, P1 + 1, P2 - P1 - 1), Copy(S, P2 + 1, MaxInt));
    end;
  finally
    All.Free;
    Keys.Free;
    Secs.Free;
  end;
end;

function TAppSettings.SaveValues: Boolean;
var
  Text: string;
begin
  { a file another program held at the start was not read: nothing is
    written over it }
  if FInUse then
    Exit(True);

  { nothing out of range is ever written (the same checks as after loading) }
  SanitizeValues;
  Text := ValuesText;

  { the key that says "this file ends with its end marker" comes first, so
    that a file cut off anywhere behind it is known as cut off }
  if not FIniFile.ValueExists(SEC_MAIN, KEY_SETTINGS_BUILD) then
    PutKeyFirst(FIniFile, SEC_MAIN, KEY_SETTINGS_BUILD, '0');
  FIniFile.WriteInteger(SEC_MAIN, KEY_SETTINGS_BUILD, Max(FFileBuild, SettingsWriterBuild));
  WriteValues(FIniFile);
  if FFromNewer then
    KeepNewerValues;
  { the end marker is the last section of the file }
  FIniFile.EraseSection(SEC_END);
  FIniFile.WriteInteger(SEC_END, KEY_END_COMPLETE, 1);

  Result := AtomicSaveIniFile;
  if Result then
  begin
    FSavedText := Text;
    FSeenText  := Text;
  end;
end;

function TAppSettings.ChangedSinceSave: Boolean;
begin
  Result := (not FInUse) and (ValuesText <> FSavedText);
end;

function TAppSettings.SaveWhenSettled: Boolean;
var
  Text: string;
begin
  Result := False;
  if FInUse or FSaveFailed then
    Exit;
  Text := ValuesText;
  if Text = FSavedText then
  begin
    FSeenText := Text;
    Exit;
  end;
  if Text <> FSeenText then
  begin
    // still changing: the next call sees whether it has come to rest
    FSeenText := Text;
    Exit;
  end;
  Result := SaveValues;
end;

function OwnBuildNumber: Integer;
var
  V: TVersionNumbers;
begin
  if ParseVersion(GetAppVersion, V) then
    Result := V[3]
  else
    Result := 0;
end;

initialization
  SettingsWriterBuild := OwnBuildNumber;
  AppSettings := TAppSettings.Create;

end.
