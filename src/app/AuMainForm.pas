unit AuMainForm;

{ ==============================================================================
  AulumicNS - AuMainForm
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The main window of AulumicNS, built with the AulumicNS GUI library
  (no .lfm, vector icons, own title bar):

    +------------------------------------------------------------------+
    | title bar (main menu, caption, Preferences)                       |
    | Now Playing banner (cover, texts, source info, peak meter)        |
    +------------------------- splitter -------------------------------+
    | search  [rescan] | playlist selector  [View] [Edit]               |
    | library tree     | playlist (grouped by album)                    |
    +------------------------------------------------------------------+
    | position bar / transport buttons / device, tone, volume           |
    | status line                                                       |
    +------------------------------------------------------------------+

  Split into include files: this unit builds the window, the menus,
  the theme and the keys; AuMainForm_playback.inc drives the engine (the UI
  timer, the banner, the transport, device / rate / volume / tone);
  AuMainForm_files.inc adds files and keeps the play list in sync with the
  play queue; AuMainForm_library.inc is the library's side (scans, the
  tree's actions, the folder watcher, play counts); AuMainForm_playlist.inc
  the playlists (the selector, the View menu, drag and drop, M3U);
  AuMainForm_dialogs.inc Properties, the tag writer and the ReplayGain scan;
  AuMainForm_nowview.inc the full screen view and the mini player;
  AuMainForm_remote.inc the remote control (the server, the commands of the
  devices and what they are shown).

  The engine has built-in decoders and a built-in resampler and plays over
  WASAPI and ASIO; the library is the library manager, stored by uDbStore;
  the playlists are in uPlaylistStore.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, ExtCtrls, LCLType, LMessages, Dialogs,
  AuGfx, AuAnim, AuTheme, AuIcons, AuControls, AuMenus, AuForms, AuExtra, AuTree, AuGroupList,
  AuAppIcon, AuTitleBar, AuSingle, AuSettings, AuBanner, AuTransport, AuLibraryPane, AuLibraryTiles, AuLibraryCheck, AuTileGrid, AuPlaylistPane,
  AuToneForm, AuVolumePopup, AuNowView, AuRemoteLink, AuRemoteLists, AuLog, AuDialogs, AuPrefs, AuPlaylistManager, AuPlaylistEditor, uPlaylistFormat,
  ALAudioTypes, ALMetadata, uAppConsts, uAppStrings, uSettingsManager, uPlaybackManager,
  uAudioUtils, uMetaUtils, uOSUtils, uLibraryTypes, uLibraryManager, uUserStatsManager,
  uLibraryWatcher, uEngineStateManager, uPlaylistStore, uPlaylistFile, uPlaylistRows,
  uPlaylistImport, uAutoPlaylist, uMetadataCustodian, AuTagLoader, AuPropertiesForm, AuReplayGainForm, AuVirtualFolderForm,
  AuSignalPath, uSignalText, uCrashTracer, AuResample, uTonePresets, AuParamEq, AuWaveform, AuSpectrum, uEqStore, uDataBackup, uAppBackup, uUpdateCheck, uConverterLink{$IFDEF DEBUG}, AuTouchProbe{$ENDIF};

type
  { a library list a device of the remote control has open: the place in the
    library tree (the names from the top down, joined by #1; '' the top) or
    what was searched for }
  TRemoteLibList = record
    Id: Integer;
    Place, Query: string;
  end;

  { the rows of a playlist and the tracks of a search as the remote control
    made them last: a few of each are kept, so two devices that look at
    different ones do not make each other's again and again }
  TRemoteRowsKept = record
    Name: string;
    Ver, Sec: Integer;
    Rows: TRemoteRows;
    Groups: TRemoteGroups;
    Used: QWord;
  end;
  TRemoteFoundKept = record
    Key: string;
    Rows: TRemoteLibRows;
    Paths: array of string;
    Groups: TRemoteGroups;
    Used: QWord;
  end;

  { what the program saves by itself, as CheckSaves looks at it }
  TSaveKind = (skLibrary, skStats, skPlaylists, skSettings);

  { TMainForm }

  TMainForm = class(TAuForm)
  private
    FBanner: TNowPlayingBanner;
    FTopSplit, FMainSplit: TAuSplitter;
    FLibWanted: Integer;              // the library pane's width as the user set it (unscaled)
    FMid: TAuPanel;
    FLib: TLibraryPane;
    FPl: TPlaylistPane;
    FTransport: TTransportBar;
    { the seek bar's waveform: the shapes of the playing and the following
      track (made when the setting is on and something plays), the two
      tracks last asked for, and a made-up shape for screenshots }
    FWaveSvc: TWaveformService;
    FWaveCur, FWaveNext: string;
    FDemoWave: TWaveform;
    FStatus: TStatusStrip;
    FToast: TAuToast;
    FMainMenu, FPlaylistMenu, FViewMenu, FDeviceMenu, FRateMenu, FArtistMenu, FThemeMenu: TAuMenu;
    FMeterMenu: TAuMenu;              // Main menu > View > Meter
    FShuffleMenu, FRepeatMenu, FMainViewMenu: TAuMenu;   // sub menus of the main menu (ticked in MainMenuPopup)
    FCtxMenu: TAuMenu;           // the last context menu (kept until its item ran)
    FIconBig, FIconSmall: HICON;
    FTone: TAuToneForm;
    FToneMenu: TAuMenu;               // the menu of the Tone Control button (kept until its item ran)
    FSeekMenu: TAuMenu;               // the right-click menu of the seek bars (kept until its item ran)
    FSoundMenu: TAuMenu;              // the same list in Main menu > Playback
    FSoundNames: TStringList;         // the profiles those menus list
    FCompareMode: Integer;            // >= 0: what played before Compare with off switched it off
    FCompareProfile: string;
    FEqStore: TEqStore;               // the equalizer's profiles
    FSoundKey: string;                // the output device whose choice of sound is applied
    FVolPopup: TVolumePopup;
    FRateMenu44: Boolean;             // the rate menu was opened for a track of the 44.1 kHz family
    FDsdCapSeen: Integer;             // TSignalInfo.PcmToDsdCap as the status line last saw it
    FDsdCapTick: QWord;               // ... and when it changed
    FFull: TFullScreenForm;           // Now Playing over the whole monitor (nil: not shown)
    FMini: TMiniPlayerForm;           // the mini player; the main window is hidden meanwhile
    FShuttingDown: Boolean;
    FSessionEnding: Boolean;          // the close runs because Windows ends the session: no window
    { saves that failed (CheckSaves) }
    FSaveFailedSeen: array[TSaveKind] of Boolean;   // as the last look found them
    FSaveNoteText: string;            // the note in the status line ...
    FSaveNoteTick: QWord;             // ... and since when it is shown (0 = none)
    FSaveRetryTick: QWord;            // when a failed save was last tried again
    FSettingsLookTick: QWord;         // when the settings were last looked at for a change
    FCloseSavesAsked: Boolean;        // SaveBeforeClose has run for this close
    {$IFDEF DEBUG}
    FNotSavedAnswers: Integer;        // --test-not-saved: the answers given so far
    {$ENDIF}
    { playback }
    FPlayback: TPlaybackManager;
    FUiTimer: TTimer;
    FPlayingPath: string;
    FPlayingId: Integer;
    FCurrentMeta: TAudioMetadata;
    FMenuPeople: TPersonArray;        // the banner's "+n more" menu
    FCoverEntry: TPlEntry;            // the playlist header whose cover was clicked
    FSigDevice: string;               // the device name of the open signal path
    FIsCurrentDsd, FIsCurrentDoP, FIsCurrentDsdToPcm: Boolean;
    FTrackTick: QWord;           // when the playing track changed (UpdateRateLine: a stale signal path)
    FKeyTick: QWord;             // the last look at the signal path between the status updates
    FOpeningSince: QWord;
    FOpeningFile: string;
    FStallSince: QWord;
    FStallProgress: Double;
    FStallShown: Boolean;
    FLastStatusTick: QWord;
    FDropTick: QWord;            // when the last interruption of the sound was seen
    FDropsSeen: Integer;         // the stream's interruptions at the last look
    FPlStatusDirty: Boolean;     // the status line's playlist text is due
    FPlStatusCount, FPlStatusSel: Integer;   // what that text was made for
    FLastPlaySec: Integer;
    FLastBitPerfect: Boolean;
    FRateShown: Boolean;
    FRateKey: string;             // what the rate line shows (SignalKey)
    FMeterSlices: array[0..METER_RING_SIZE - 1] of TMeterSlice;
    FMeterFifo: array of TMeterSlice;
    FMeterFifoLen: Integer;
    FMeterEpochSeen: Integer;
    { the slices shown at the pace of real time }
    FMeterLastTick: QWord;
    FMeterAccMs: Double;
    FMeterNoDataMs: Integer;
    FMeterLastL, FMeterLastR: Single;
    { the spectrum: its analysis, the samples of one picture, the bands
      handed to the bars, and the gate that says which windows of the tap
      count (reset when the tap comes on and at a new stream or a seek) }
    FSpecAn, FSpecAnFine: TSpectrumAnalyser;   // thirds (banner), sixths (full screen)
    FSpecBuf: array of Single;
    FSpecLv, FSpecPk: array of Single;
    FSpecGate: TSpectrumGate;
    FCpuText: string;
    FCpuTick: QWord;
    { library }
    FLibrary: TLibraryManager;
    FWatcher: TLibraryWatcher;
    FCtxPlEntry: Integer;        // the entry the playlist's menu was opened on (-1: none)
    FCheckPaths: TStringList;    // Tag consistency: the files of the checked part (nil: the whole library)
    FWatchMuteUntil: QWord;      // the watcher's changes are the program's own writes until then
    FOwnWrites: Integer;         // > 0: the program is writing a file of its own into a library folder
    { the node of the library context menu, by its path: the tree may be
      built again while the menu or a dialog of its entries is open }
    FCtxPath: string;
    FCtxNode: TAuTreeNode;       // the node itself, good while FCtxRemovals is the tree's count
    FCtxRemovals: Integer;
    FCtxTile: Integer;           // the tile of the library context menu
    FStartupScanDone: Boolean;
    FPlSelNames: array of string;    // the playlists shown in this run ...
    FPlSels: array of TPlSelection;  // ... and the selection each had when it was left
    FStartLogged: Boolean;           // the log has its start-up line
    FStartShown: Boolean;            // ... and the mark of the window being shown is set
    FNowMenu: TAuMenu;               // Main menu > Now playing
    FNowFavItem: TAuMenuItem;        // ... > Favourite (its tick)
    FStopAfterItem: TAuMenuItem;     // Main menu > Playback > Stop after current track (its tick)
    FPrefsOld: TAppSettingsData;     // the settings before Preferences changed them (ApplyPrefs)
    FPrefsOldDevName: string;
    FUpdateCheck: TUpdateCheck;      // the check for a newer version at start, nil when done
    FUpdateCheckTick: QWord;         // when it began
    FBackup: TAppBackupThread;       // the daily backup of the data, while it runs
    FBackupNextTick: QWord;          // when the day's backup is looked for next (0: not yet set)
    FBackupFailTick: QWord;          // when a backup failed last (0: none since the last good one)
    FBackupNoted: set of TBackupOutcome;   // the failures the status line has said this session
    FRemoteLoaded: Boolean;          // the remote control's code and devices were taken from the settings
    FRemoteSeen: Integer;            // the server's state (TRemoteState) as the log has it
    FRemoteBusy: Boolean;            // a command of a device is being carried out
    FRemotePushTick: QWord;          // when the devices last got the player's state
    FRemoteCoverKey: string;         // the cover the devices have: its length and checksum
    FRemoteCoverBytes: TBytes;       // ... and the bytes that key was made from (held, so their place is not given to another cover)
    FRemotePending: TRemoteCommands; // commands taken from the devices and not carried out yet
    FRemoteRowsKept: array[0..3] of TRemoteRowsKept;
    FRemoteFoundKept: array[0..3] of TRemoteFoundKept;
    { the remote's lists (AuMainForm_remote.inc): each made again when what it
      was made from changed (the signature), its version counted up then }
    FRemoteQSig: string;
    FRemoteQRest: string;            // its part that is not the play queue itself
    FRemoteQVer, FRemoteQSec: Integer;
    FRemoteQRows: TRemoteRows;       // the queue in its play order
    FRemoteQGroups: TRemoteGroups;   // ... and its albums (none: a plain list)
    FRemoteLSig: string;
    FRemoteLVer: Integer;            // the list of playlists and their rows
    FRemoteLItems: TRemoteListItems;
    FRemoteLItemsVer: Integer;       // the version FRemoteLItems was made for (0: none)
    FRemoteRows: TRemoteRows;        // the rows of one playlist ...
    FRemoteRowsName: string;         // ... this one
    FRemoteRowsVer, FRemoteRowsSec: Integer;
    FRemoteRowsGroups: TRemoteGroups;    // the albums of that playlist's rows (none: a plain list)
    FRemotePlEdits: Integer;         // counts the changes of the shown playlist
    FRemoteHeld: TRemoteCommands;    // commands that wait for an open window to close
    { the remote's library: a library pane that is never shown gives the
      tree's levels and the tiles as the program makes them }
    FRemoteLibHost: TForm;
    FRemoteLibPane: TLibraryPane;
    FRemoteLibSig: string;
    FRemoteLibVer: Integer;
    FRemoteLibs: array of TRemoteLibList;
    FRemoteLibNext: Integer;         // the number of the list made last
    FRemoteTilesKey: string;         // what the hidden pane's tiles were made for
    FRemoteFound: TRemoteLibRows;    // the tracks a search found ...
    FRemoteFoundPaths: array of string;
    FRemoteFoundGroups: TRemoteGroups;   // ... and their albums (none: a plain list)
    FRemoteFoundKey: string;         // ... this search
    FRemotePresetSig: string;        // the names of the tone presets the devices have ...
    FRemotePresetVer: Integer;       // ... and their version
    FRemoteEqNames: array of string; // the parametric EQ's profiles the devices have ...
    FRemoteEqSig: string;
    FRemoteEqVer: Integer;           // ... their version ...
    FRemoteEqLooked: QWord;          // ... and when the folder was looked at
    FUpdateFound: string;            // the version the New version box is shown for
    FActivePlaySeconds: Double;  // play counting
    FIsScrobbled: Boolean;
    FScrobblePath: string;
    FScrobbleMeta: TAudioMetadata;
    FPlayCountTick: QWord;
    { playlists }
    FPlaylists: TPlaylistStore;
    FShownPl: string;            // the playlist on screen
    FPlayingPl: string;          // the playlist the play queue was made from
    FBusyDepth: Integer;         // BeginBusy / EndBusy
    // ShowPlaylist is filling the pane (PlChanged leaves the queue alone:
    // an auto-playlist is cleared first, and syncing the queue of the
    // playing playlist with that empty list would stop the playback)
    FLoadingPl: Boolean;
    FInExceptionDialog: Boolean; // AppException shows one dialog at a time
    FPlSaveDue: QWord;           // when the shown playlist's changes are stored
    FDropAt: Integer;            // an Explorer drop over the playlist: insert here (-1 none)
    FMenuPlNames, FAddToNames: TStringList;   // the playlists of the open menus (Tag = index)
    FDeviceIds: TStringList;     // "api|id" of the device menu items (Tag = index)
    { tools }
    FCustodian: TMetadataCustodian;   // writes tags and ReplayGain in the background
    {$IF DEFINED(DEBUG) or DEFINED(MEMTEST)}
    FMemTest: string;            // --test-repair=<report>: memory around a repair
    FMemStep: Integer;
    FMemStart: QWord;
    {$ENDIF}
    {$IFDEF DEBUG}
    FShotDir: string;
    FShotStep: Integer;
    FShotWorks: Boolean;         // the screenshot of the work headings can be made
    FShotTimer: TTimer;
    FDebugScan: Boolean;         // --add-folder: scan at start
    FRemoteDemo: Boolean;        // --remote-demo: the remote control shows a made-up track
    FRemoteDemoNow: TRemoteNow;  // ... as it stands
    FRemoteDemoTrack: Integer;
    FRemoteDemoPos: Double;      // its position in seconds at FRemoteDemoAt
    FRemoteDemoAt: QWord;
    FRemoteDemoQ: TRemoteRows;   // ... its queue
    FRemoteDemoQList, FRemoteDemoQVer, FRemoteDemoLVer: Integer;
    FRemoteDemoMarks: array of record Key: string; Rating: Integer; Fav: Boolean; end;
    FRemoteDemoRows: TRemoteRows;   // the rows of the made-up playlist asked for last
    FRemoteDemoRowsN: Integer;
    FShotWait: Integer;
    FShotForm: TAuForm;          // the dialog of a dialog screenshot
    FShotName: string;
    FShotStore: TPlaylistStore;  // playlists for the Playlist Manager screenshot
    FTouchReport: string;        // --touch-probe=<report> (AuTouchProbe, Tools\ProbeTouch.ps1)
    { --ui-bench=<report> [--ui-bench-nometer]: the screen of 15 s of playback
      (seek bar, time, meter at the 50 ms pace), the process CPU measured }
    FUiBenchFile: string;
    FUiBenchTimer: TTimer;
    FUiBenchTick, FUiBenchT0, FUiBenchCpu0, FUiBenchUi0, FUiBenchOther0, FUiBenchKernel0: QWord;
    FUiBenchN: Integer;
    { --test-drive-wait=<report>: waits for a made-up slow drive, see
      DriveWaitTestAsync }
    FWaitTestFile: string;
    { --test-views=<report>: through the full screen view and the mini player,
      see ViewTestTick }
    FViewTestFile: string;
    FViewTestTimer: TTimer;
    FViewTestStep, FViewTestFails: Integer;
    FViewTestLog: TStringList;
    FWaitTestTimer: TTimer;
    FWaitTestStep, FWaitTestTicks: Integer;
    FWaitTestBusy, FWaitTestPopup: Boolean;
    procedure DriveWaitTestAsync(Data: PtrInt);
    procedure DriveWaitTestTick(Sender: TObject);
    procedure TouchProbeAsync(Data: PtrInt);
    procedure UiBenchAsync(Data: PtrInt);
    procedure UiBenchTimer(Sender: TObject);
    procedure ShotTick(Sender: TObject);
    function ShotDialog(AIndex: Integer; out AName: string): TAuForm;
    procedure ViewTestTick(Sender: TObject);
    procedure CaptureWindow(const AName: string);
    {$ENDIF}
    procedure BuildUI;
    procedure BuildMenus;
    procedure SetAppIcon;
    procedure ApplyWindowSettings;
    procedure SaveWindowSettings;
    procedure GatherSettings;
    procedure CheckSettingsSave;
    procedure StartRemote;
    procedure CheckRemote;
    procedure CheckRemotePauses;
    { ---- AuMainForm_remote.inc ---- }
    procedure RemoteTick;
    procedure RunRemoteCommand(const ACmd: TRemoteCommand);
    procedure PushRemoteState;
    function RemoteLibChange: Integer;
    procedure RemoteCheckLists;
    procedure RemoteMakeQueue;
    function RemotePlayingEntries(out AKnown: TRemoteRows): TObject;
    procedure RemoteMakeLists;
    function RemoteMakeListRows(AList: Integer): Boolean;
    procedure RemoteAnswer(const ACmd: TRemoteCommand);
    procedure RemoteQueuePlay(AId: Integer);
    procedure RemoteQueueDrop(const ADrop: array of Boolean);
    procedure RemoteQueueRemove(const AIds: array of Integer);
    procedure RemoteQueueRemoveAllBut(AVer: Integer; const AKeep: array of Integer);
    procedure RemoteListPlay(AVer, AList, AIndex: Integer);
    procedure RemoteLibCheck;
    function RemoteLibPane: TLibraryPane;
    function RemoteLibListId(const APlace, AQuery: string): Integer;
    function RemoteLibListOf(ALid: Integer; out APlace, AQuery: string): Boolean;
    function RemoteLibNode(const APlace: string): TAuTreeNode;
    procedure RemoteLibTiles(const APlace, AQuery: string; AView: Integer);
    procedure RemoteLibSearch(const AQuery: string);
    procedure RemoteLibReply(AConn, ALid, AView, AFrom: Integer);
    procedure RemoteLibAnswer(const ACmd: TRemoteCommand);
    function RemoteLibCollect(ALid, AView: Integer; const ARows: array of Integer; AAllBut: Boolean;
      AList: TTrackList; out AName: string): Boolean;
    procedure RemoteLibAction(const ACmd: TRemoteCommand);
    procedure RemoteListAction(const ACmd: TRemoteCommand);
    function RemoteLibFolderPlace(const ADir: string): string;
    function RemoteLibArtistPlace(const AAlbumArtist, AArtist: string): string;
    procedure RemoteLibGo(const ACmd: TRemoteCommand; const APath: string);
    procedure RemoteTrack(const ACmd: TRemoteCommand);
    procedure RemoteAlbumOfTrackRated(const ACmd: TRemoteCommand; const ATrack: TTrackInfo);
    procedure RemoteToList(const ACmd: TRemoteCommand);
    function RemoteTracksAction(AKind: TRemoteCmdKind; AList: TTrackList; const AWhat: string): string;
    function RemoteCanAdd(out ACanNext: Boolean): Boolean;
    procedure RemoteAddTracks(AList: TTrackList; ANext: Boolean);
    function RemotePlayingCount: Integer;
    procedure RemoteSetting(const ACmd: TRemoteCommand);
    procedure RemoteFillSettings(var N: TRemoteNow);
    procedure RemoteMakeEqList(ANow: Boolean);
    procedure RemotePickSound(AMode: Integer; const AProfileName: string);
    {$IFDEF DEBUG}
    procedure RemoteDemoShow(ATrack: Integer);
    procedure RemoteDemoCommand(const ACmd: TRemoteCommand);
    procedure RemoteDemoPush;
    function RemoteDemoListItems: TRemoteListItems;
    function RemoteDemoListRows(AList: Integer): TRemoteRows;
    {$ENDIF}
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    function ConfirmCloseWhileBusy: Boolean;
    // A save that failed: noted in the status line when it happens, tried
    // again every few minutes, and asked about when the program closes
    function SaveHasFailed(AKind: TSaveKind): Boolean;
    function FailedSavesText: string;
    procedure TrySavesAgain;
    procedure CheckSaves;
    procedure CheckDataBackup;
    procedure StopDataBackup;
    function SaveNote: string;
    function AskNotSaved(const AItems: string): Boolean;
    procedure SaveBeforeClose;
    // Windows is shutting down, restarting or logging off: everything is
    // saved when Windows asks; when the session really ends, the close runs
    procedure AppQueryEndSession(var Cancel: Boolean);
    procedure AppEndSession(Sender: TObject);
    procedure TerminateAfterEndSession(Data: PtrInt);
    procedure SaveForSessionEnd;
    // the hang watchdog (uHangWatch), once the message loop runs
    procedure StartWatchAsync(Data: PtrInt);
    // the handler for exceptions that escape an event handler (without it
    // an access violation shows the plain LCL message and leaves no trace)
    procedure AppException(Sender: TObject; E: Exception);
    procedure ShowPrefsPage(APage: Integer);
    procedure ApplyPrefs(ANewFolders: TStrings);
    { theme }
    procedure SetThemeMode(M: TAuThemeMode);
    procedure SetAccent(A: Integer);
    { ---- AuMainForm_playback.inc ---- }
    procedure InitPlayback;
    procedure UpdateManagerConfig;
    procedure UiTimerTick(Sender: TObject);
    procedure UpdateTimerPace;
    procedure UpdatePosition;
    procedure UpdateWaveform;
    procedure ShowDemoWave;
    procedure UpdateMeter;
    procedure UpdateEngineStatus;
    procedure UpdatePlaylistStatus;
    procedure PlSelChange(Sender: TObject);
    procedure CheckOpeningUI;
    procedure CheckStallUI;
    procedure EndOpeningUI(ADone: Boolean);
    procedure EndStallUI(ALog: Boolean);
    procedure UpdateBannerNotice;
    procedure UpdateBanner;
    procedure UpdateRateLine;
    procedure UpdateDeviceButton;
    procedure UpdateVolumeUI;
    procedure UpdateToneButton;
    procedure UpdateToneHeadroom;
    procedure UpdateModeButtons;
    function IsVolumeLocked: Boolean;
    function CurrentDeviceName: string;
    procedure ManagerTrackChange(const Item: TQueueItem; const Meta: TAudioMetadata);
    procedure ManagerTrackInfoRefreshed(const Item: TQueueItem; const Meta: TAudioMetadata);
    procedure ManagerStateChange(NewState: TPlaybackState);
    procedure ManagerModeChange(RepeatMode: TRepeatMode; ShuffleMode: TShuffleMode);
    procedure ManagerSampleRateError(AttemptedRate: Integer; AIsDSD: Boolean);
    procedure ManagerBackgroundRequest(Sender: TObject);
    { the full screen view and the mini player }
    function NowInfo: TNowInfo;
    procedure UpdateNowViews;
    procedure PushNowPosition;
    procedure EnterFullScreen;
    procedure LeaveFullScreen;
    procedure EnterMini;
    procedure LeaveMini;
    procedure SetupNowView(AView: TNowForm);
    procedure NowViewAction(Sender: TObject; AAction: TNowAction);
    procedure NowViewSeek(Sender: TObject; APos: Double; AFinal: Boolean);
    function NowViewKey(var Key: Word; Shift: TShiftState): Boolean;
    procedure NowViewAsync(Data: PtrInt);
    procedure MnFullScreen(Sender: TObject);
    procedure MnMiniPlayer(Sender: TObject);
    procedure PlayPause;
    procedure StopPlayback;
    procedure NextTrack;
    procedure PrevTrack;
    procedure SeekBy(Seconds: Double);
    procedure ChangeVolume(Delta: Integer);
    procedure ToggleMute;
    procedure ShowTone;
    procedure ToneChanged(Sender: TObject);
    { what plays through the output device in use: nothing, the tone control
      or the equalizer with a profile (remembered per device) }
    function CurrentSoundKey: string;
    function CurrentSoundChoice: TSoundChoice;
    procedure ApplySound(AMode: Integer; const AProfileName: string; const AProfile: TEqProfile; ARecord: Boolean);
    procedure ApplySoundForDevice;
    procedure ToneSoundChanged(Sender: TObject);
    procedure ToneProfileRenamed(Sender: TObject; const AOld, ANew: string);
    { the quick choice: the menu of the Tone Control button (its arrow, a
      right-click) and Main menu > Playback; Compare with off (Ctrl+Shift+T) }
    function ShownSoundChoice: TSoundChoice;
    procedure FillSoundMenu(M: TAuMenu; AWithWindow: Boolean);
    procedure ToneMenuClick(Sender: TObject);
    procedure ToneContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
    procedure SeekContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
    procedure MnSeekRemaining(Sender: TObject);
    function TotalTimeText(AProg, ADur: Double): string;
    procedure SoundPickOff(Sender: TObject);
    procedure SoundPickTone(Sender: TObject);
    procedure SoundPickProfile(Sender: TObject);
    procedure SoundPicked(AMode: Integer; const AProfileName: string);
    procedure MnCompare(Sender: TObject);
    procedure TonePresetsChanged(Sender: TObject);
    procedure VolumeChanged(Sender: TObject; AVolume: Double);
    procedure VolumeMuted(Sender: TObject);
    procedure VolumePopupClosed(Sender: TObject);
    procedure DevicePick(Sender: TObject);
    procedure RatePick(Sender: TObject);
    { ---- AuMainForm_files.inc ---- }
    procedure CollectMusicFiles(const APath: string; AList: TStrings);
    procedure AddPaths(const Paths: array of string; PlayNow, Replace: Boolean);
    procedure PlayEntry(E: Integer);
    procedure StartQueueAt(AIndex: Integer);
    function ToneStateFromSettings: TToneState;
    procedure ApplyToneState(const T: TToneState; AFromOutside: Boolean = False);
    procedure SyncQueueWithList(AKeepPlaying: Boolean = False);
    procedure RemoveSelected;
    procedure FormDropFiles(Sender: TObject; const FileNames: array of string);
    procedure CheckIncoming;
    procedure JumpToNowPlaying;
    { ---- AuMainForm_playlist.inc ---- }
    procedure InitPlaylists;
    procedure FreePlaylists;
    function ShownPlaylist: PStoredPlaylist;
    procedure ShowPlaylist(const AName: string; AForce: Boolean = False);
    procedure RememberPlSelection(const AName: string; const ASel: TPlSelection);
    function RecallPlSelection(const AName: string; out ASel: TPlSelection): Boolean;
    procedure ApplyView(APane: TPlaylistPane; P: PStoredPlaylist; const ADateSuffix: string);
    procedure FillPlaylistPane(APane: TPlaylistPane; P: PStoredPlaylist);
    function PlGroupMode(P: PStoredPlaylist): TGroupingMode;
    procedure SaveShownPlaylist(ANow: Boolean);
    procedure CheckPlaylistSave;
    procedure PlChanged(Sender: TObject);
    procedure PlCollapseChanged(Sender: TObject);
    procedure PlRatingChanged(Sender: TObject);
    function AskPlaylistName(const ATitle: string; var AName: string): Boolean;
    procedure ViewChanged;
    procedure BeginBusy;
    procedure EndBusy;
    procedure MnViewGroup(Sender: TObject);
    procedure MnViewHeader(Sender: TObject);
    procedure MnViewTrack(Sender: TObject);
    procedure AddFormatItems(ASub: TAuMenu; AKind: TFmtKind; const AOwn: string; AClick: TNotifyEvent);
    procedure ChoosePlaylistFormats;
    procedure AddToPlaylistMenu(AMenu: TAuMenu; AClick: TNotifyEvent);
    function AddToTarget(Sender: TObject): string;
    procedure AddTracksToPlaylist(const AName: string; ATracks: TTrackList);
    procedure SelectedPlTracks(AList: TTrackList);
    procedure MnPlAddTo(Sender: TObject);
    procedure MnLibAddTo(Sender: TObject);
    procedure MnPlRate(Sender: TObject);
    procedure RateSelection(ARating: Integer);
    procedure MnPlExpandAll(Sender: TObject);
    procedure MnPlCollapseAll(Sender: TObject);
    procedure MnRemoveDead(Sender: TObject);
    procedure PlDragOver(Sender, Source: TObject; X, Y: Integer; State: TDragState; var Accept: Boolean);
    procedure PlDragDrop(Sender, Source: TObject; X, Y: Integer);
    procedure PlEndDrag(Sender, Target: TObject; X, Y: Integer);
    function PlaylistDropIndex(const AScreenPt: TPoint; out AIndex: Integer): Boolean;
    procedure MnImportM3U(Sender: TObject);
    procedure MnExportM3U(Sender: TObject);
    function ImportM3UFile(const AFile: string; out AError: string): string;
    function ExportPlaylistM3U(const AName, AFile: string; out AError: string): Boolean;
    { ---- AuMainForm_library.inc ---- }
    procedure InitLibrary;
    function AskFileInUse(const AWhat, AFile: string): Boolean;
    procedure FreeLibrary;
    function LibLookup(const APath: string; out ATrack: TTrackInfo): Boolean;
    procedure RequestLibraryScan(FullRebuild, SilentQueue: Boolean);
    procedure AskLibraryRebuild(Data: PtrInt);
    procedure MnStopAfter(Sender: TObject);
    procedure ManagerStopAfterChange(Sender: TObject);
    procedure ManagerStoppedAfter(ANextTrackId: Integer);
    function UpdateOwnVersion: string;
    procedure CheckUpdateAtStart;
    procedure ShowUpdateAtStart(Data: PtrInt);
    procedure LibraryScanProgress(Sender: TObject; const ScanMsg: string;
      const CurrentFolder: string; TrackCount, TotalTracks: Integer);
    procedure LibraryScanDone(Sender: TObject; HasChanges: Boolean);
    procedure LogCueCodePages;
    {$IF DEFINED(DEBUG) or DEFINED(MEMTEST)}
    procedure MemTestNote(const AWhat: string);
    procedure MemTestLater(Data: PtrInt);
    {$ENDIF}
    procedure StateStatus(const AMsg: string; ProgressPct: Double);
    procedure StateClearThumbs;
    procedure RestartWatcher;
    procedure CheckWatcher;
    procedure LibPlay(const ANodes: TAuTreeNodeArray);
    procedure LibPlayTracks(AList: TTrackList);
    procedure LibAdd(const ANodes: TAuTreeNodeArray; AReplace: Boolean);
    procedure MnLibPlay(Sender: TObject);
    procedure MnLibAdd(Sender: TObject);
    procedure MnLibSend(Sender: TObject);
    procedure MnLibToggle(Sender: TObject);
    procedure MnLibExpandAll(Sender: TObject);
    procedure MnLibCollapseAll(Sender: TObject);
    procedure MnLibOpenFolder(Sender: TObject);
    procedure MnVirtualFolder(Sender: TObject);
    procedure MnLibShowGroup(Sender: TObject);
    procedure MnLibConvert(Sender: TObject);
    procedure MnPlConvert(Sender: TObject);
    procedure MnConverter(Sender: TObject);
    procedure ConvertPaths(APaths: TStrings);
    procedure MnCheckTags(Sender: TObject);
    procedure MnCheckTagsAll(Sender: TObject);
    procedure MnPlCheckTags(Sender: TObject);
    procedure CheckTagsOf(APaths: TStringList; const AScope: string);
    procedure CheckCollect(ATracks: TTrackList);
    procedure MnRemoveVirtualFolder(Sender: TObject);
    procedure MnLibraryFolders(Sender: TObject);
    { ---- AuMainForm_dialogs.inc ---- }
    procedure InitCustodian;
    procedure FreeCustodian;
    procedure BackgroundIOBatchFinished;
    procedure EditFileProperties(APaths: TStrings);
    procedure LibraryPaths(const ANodes: TAuTreeNodeArray; APaths: TStrings);
    procedure PlaylistPaths(APaths: TStrings);
    procedure MnLibProperties(Sender: TObject);
    procedure MnPlProperties(Sender: TObject);
    procedure PlCoverClick(Sender: TObject; AEntry: Integer);
    procedure ShowGroupCover(Data: PtrInt);
    procedure MnLibReplayGain(Sender: TObject);
    procedure MnPlReplayGain(Sender: TObject);
    procedure RgLabel(AValue: Boolean);
    procedure RgProgress(ACurrent, ATotal: Integer);
    function ApplyLibraryFolders(AFolders: TStrings): Boolean;
    procedure PrefsScan(AFolders: TStrings; FullRebuild: Boolean);
    procedure CountPlay(DeltaSec: Double);
    procedure CommitPlay;
    procedure SaveHeadroom;
    function TrackStats(const APath: string; const AMeta: TAudioMetadata): PUserTrackStats;
    { events }
    procedure TitleBack(Sender: TObject; G: TGfx);
    procedure TitleMenuClick(Sender: TObject);
    procedure OpenMainMenuByKey;
    procedure TitlePrefsClick(Sender: TObject);
    procedure BannerCover(Sender: TObject);
    procedure BannerAlbum(Sender: TObject);
    procedure BannerArtist(Sender: TObject; const AName: string);
    procedure BannerMoreArtists(Sender: TObject; ScreenPt: TPoint);
    procedure BannerRate(Sender: TObject; ScreenPt: TPoint);
    procedure BannerBadge(Sender: TObject; ScreenPt: TPoint);
    procedure FillSignalPath(P: TAuSignalPath);
    procedure BannerHeart(Sender: TObject);
    procedure BannerBooklet(Sender: TObject);
    procedure MnNowArtist(Sender: TObject);
    procedure MnNowSignalPath(Sender: TObject);
    procedure UpdateNowMenu;
    procedure TopSplitMoved(Sender: TObject);
    procedure MainSplitMoved(Sender: TObject);
    procedure MidResize(Sender: TObject);
    // the size of what a pane shows, in steps (ADelta 0: the standard size):
    // the library's text - in tile view the tiles -, the playlist's text
    procedure StepLibSize(ADelta: Integer);
    procedure StepPlSize(ADelta: Integer);
    procedure FillLibSizeItem(AItem: TAuMenuItem);
    procedure FillPlSizeItem(AItem: TAuMenuItem);
    procedure MnLibSizeStep(Sender: TObject; ADelta: Integer);
    procedure MnPlSizeStep(Sender: TObject; ADelta: Integer);
    procedure BuildViewMenu(P: PStoredPlaylist);
    procedure AddSizeLine(AMenu: TAuMenu; APlaylist: Boolean);
    procedure TreeActivate(Sender: TObject; Node: TAuTreeNode; var Handled: Boolean);
    procedure TreeContext(Sender: TObject; Node: TAuTreeNode; ScreenPt: TPoint);
    function CtxNode: TAuTreeNode;
    procedure TilesActivate(Sender: TObject; Index: Integer);
    procedure TilesPlay(Sender: TObject; Index: Integer);
    procedure TilesContext(Sender: TObject; Index: Integer; ScreenPt: TPoint);
    procedure MnTileShowInTree(Sender: TObject);
    procedure MnTileOpenFolder(Sender: TObject);
    procedure PlActivate(Sender: TObject; Row: Integer);
    procedure PlContext(Sender: TObject; Row: Integer; ScreenPt: TPoint);
    procedure PlKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure PlaylistDrop(Sender: TObject);
    procedure PlaylistPick(Sender: TObject);
    procedure ViewClick(Sender: TObject);
    procedure EditClick(Sender: TObject);
    procedure RescanClick(Sender: TObject);
    procedure PlayClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure PrevClick(Sender: TObject);
    procedure NextClick(Sender: TObject);
    procedure JumpClick(Sender: TObject);
    procedure ShuffleClick(Sender: TObject);
    procedure RepeatClick(Sender: TObject);
    procedure DeviceClick(Sender: TObject);
    procedure ToneClick(Sender: TObject);
    procedure VolumeClick(Sender: TObject);
    procedure SeekChange(Sender: TObject);
    procedure SeekEnd(Sender: TObject);
    procedure RgClick(Sender: TObject);
    { menu items }
    procedure MnAddFiles(Sender: TObject);
    procedure MnAddFolder(Sender: TObject);
    procedure MnSearch(Sender: TObject);
    procedure MnRefresh(Sender: TObject);
    procedure MnRescan(Sender: TObject);
    procedure MnPlaylistManager(Sender: TObject);
    procedure MnProperties(Sender: TObject);
    procedure MnReplayGain(Sender: TObject);
    procedure MnLog(Sender: TObject);
    procedure MnDebugQueue(Sender: TObject);
    procedure MnPrefs(Sender: TObject);
    procedure MnHelp(Sender: TObject);
    procedure MnAbout(Sender: TObject);
    procedure MnQuit(Sender: TObject);
    procedure MnThemeDark(Sender: TObject);
    procedure MnThemeLight(Sender: TObject);
    procedure MnThemeSystem(Sender: TObject);
    procedure MnAccent(Sender: TObject);
    procedure MnPlaySelected(Sender: TObject);
    procedure MnRemoveSelected(Sender: TObject);
    procedure MnClearList(Sender: TObject);
    procedure MnShowInExplorer(Sender: TObject);
    procedure BannerContext(Sender: TObject; ScreenPt: TPoint);
    procedure MnBannerOpenFolder(Sender: TObject);
    procedure RevealPath(const APath: string);
    function DriveAwakeFor(const APath: string): Boolean;
    function IdleCaption: string;
    procedure MuteWatcherForOwnWrites;
    procedure MnOverflowArtist(Sender: TObject);
    procedure MnPlSticky(Sender: TObject);
    procedure MnViewWorks(Sender: TObject);
    procedure MnPlSelectWork(Sender: TObject);
    procedure MnPlShowCover(Sender: TObject);
    procedure SortClick(Sender: TObject);
    procedure MnSort(Sender: TObject);
    procedure MnSortReverse(Sender: TObject);
    procedure PlViewChanged(Sender: TObject);
    procedure MnShuffleMode(Sender: TObject);
    procedure MnRepeatMode(Sender: TObject);
    procedure MnNewPlaylist(Sender: TObject);
    procedure MnViewCompact(Sender: TObject);
    procedure MnViewTiles(Sender: TObject);
    procedure LibTileMode(Sender: TObject);
    procedure MnViewMeter(Sender: TObject);
    procedure ApplyMeterKind;
    procedure UpdateSpectrum(AHave: Boolean; ATap: LongInt; AElapsedMs: Double; ABanner: Boolean; AFull: TAuSpectrumBars);
    procedure ShowDemoSpectrum(ABars: TAuSpectrumBars; T: Double);
    procedure PassBands(An: TSpectrumAnalyser; ABars: TAuSpectrumBars);
    procedure AddMeterChoices(AMenu: TAuMenu);
    procedure MeterContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
    procedure FullContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
    procedure MnFullCoverColours(Sender: TObject);
    procedure MnViewWaveform(Sender: TObject);
    procedure MnViewCursorFollows(Sender: TObject);
    procedure MnPlFavourite(Sender: TObject);
    function SelectionIsFavourite: Boolean;
    procedure MnLibAccordion(Sender: TObject);
    procedure MainMenuPopup(Sender: TObject);
  protected
    procedure CreateWnd; override;
    procedure WndProc(var Message: TLMessage); override;
    procedure NowOnScreen; override;
    procedure AboutToShow; override;
    procedure AboutToPaint; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure ThemeUpdated; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  MainForm: TMainForm;

implementation

uses
  AuAudioTypes, ALCueSheet, ALCueCodePage, ALAudioEngine, ALPcmToDsdSource, ALOutputWasapi, AuFolderPicker, AuLogForm, AuDebugQueue, uSettingsLog,
  AuCoverViewer, AuArtistInfo, AuBooklet, AuHelp, uHangWatch, uDriveKeepAlive, ALHeadroom,
  AuAbout, uVersionHelper, uFileLockRegistry, uInputBlock, uShutdownBlock, AuFormatBoxes, uStartTimes, AuRemoteServer, AuRemoteAccess, contnrs
  {$IFDEF DEBUG}, AuDemoLibrary{$ENDIF};

const
  { what NowViewAsync does once the click or key that asked for it is over }
  NOW_ENTER_FULL = 1;
  NOW_LEAVE_FULL = 2;
  NOW_ENTER_MINI = 3;
  NOW_LEAVE_MINI = 4;
  NOW_QUIT       = 5;

{ the menus' name of the spectrum: it says when the window is too narrow for
  it (the peak meter is in its place then) }
function SpectrumMenuCaption(ASqueezed: Boolean): string;
begin
  if ASqueezed then Result := LBL_SPECTRUM_SQUEEZED else Result := 'Spectrum';
end;

{ the list font sizes of the settings are 6 .. 20; the panes use pixels }
function PaneTextPx(FontSize: Integer): Single;
begin
  Result := FontSize + 2;
end;

{ the hang report's last log lines. Runs on the watchdog
  thread while the UI thread hangs (the log is only changed by the UI thread,
  which is stuck then); no lock that the UI thread might hold. }
function HangLogTail: string;
var
  L: TStringList;
  I, First: Integer;
begin
  Result := '';
  L := AppLog.Lines;
  First := L.Count - 40;
  if First < 0 then First := 0;
  for I := First to L.Count - 1 do
    Result := Result + '  ' + L[I] + LineEnding;
end;

{ Every exception that escapes an
  event handler goes to the log with its place and callers (module+$offset:
  look them up in the .dbg of the same build), the log is saved at once (the
  program may not get to close normally), and a themed message is shown -
  never during the close and never stacked (an error on every repaint). }
procedure TMainForm.AppException(Sender: TObject; E: Exception);
var
  Msg, ErrText: string;
begin
  try
    if Assigned(E) then
      Msg := SafeFormat(FMT_LOG_UNHANDLED_EXCEPTION, [E.ClassName, E.Message])
    else
      Msg := LOG_UNHANDLED_NO_OBJECT;
    Msg := Msg + SafeFormat(FMT_LOG_EXCEPTION_PLACE, [DescribeExceptionPlace(16)]);
    if Assigned(Sender) then
      Msg := Msg + SafeFormat(FMT_LOG_EXCEPTION_SENDER, [Sender.ClassName]);
    AddLog(Msg, True, True);
    SaveLog(True);
  except
    // logging must never raise from inside the exception handler
  end;
  if FShuttingDown or FInExceptionDialog or (not Assigned(E)) then Exit;
  ErrText := E.Message;
  if Trim(ErrText) = '' then ErrText := E.ClassName;
  FInExceptionDialog := True;
  try
    ShowErrorBox(E);
  finally
    FInExceptionDialog := False;
  end;
end;

procedure TMainForm.StartWatchAsync(Data: PtrInt);
{$IFDEF DEBUG}
var
  BusyUntil: QWord;
{$ENDIF}
begin
  if FShuttingDown then Exit;
  NameThisThread('UI');
  HangReportExtra := @HangLogTail;
  StartHangWatch(Handle);
  {$IFDEF DEBUG}
  { --test-hang=<s>: the window stops taking messages for <s> seconds (the
    hang report must be written, then "answered again") }
  if Application.HasOption('test-hang') then
    Sleep(1000 * EnsureRange(StrToIntDef(Application.GetOptionValue('test-hang'), 8), 1, 60));
  { --help-probe=<report>: drives the help window and checks it (AuHelp.RunHelpProbe);
    the exit code is the number of failed checks }
  if Application.HasOption('help-probe') then
  begin
    ExitCode := RunHelpProbe(Application.GetOptionValue('help-probe'));
    Close;
    Exit;
  end;
  { --test-busy=<s>: the window's thread works for <s> seconds without
    handling messages, as a long action does, and calls KeepWindowAlive:
    Windows must not call the window hung and no hang report is written }
  if Application.HasOption('test-busy') then
  begin
    BusyUntil := GetTickCount64 + 1000 * QWord(EnsureRange(StrToIntDef(Application.GetOptionValue('test-busy'), 12), 1, 60));
    while GetTickCount64 < BusyUntil do
    begin
      Sleep(20);
      KeepWindowAlive;
    end;
  end;
  {$ENDIF}
end;

{$I AuMainForm_playback.inc}
{$I AuMainForm_files.inc}
{$I AuMainForm_library.inc}
{$I AuMainForm_playlist.inc}
{$I AuMainForm_dialogs.inc}
{$I AuMainForm_nowview.inc}
{$I AuMainForm_remote.inc}

{ ---- creation ---- }

constructor TMainForm.Create(AOwner: TComponent);
var
  D: Integer;
begin
  { build the window for the DPI of the monitor it will open on (screenshot
    mode: the forced DPI of --shot-dpi) }
  if ForcedDpi > 0 then
    D := ForcedDpi
  else if (AppSettings.Data.WinLeft <> VAL_UNINITIALIZED_POS) and (AppSettings.Data.WinWidth > 0) then
    D := MonitorDpiAt(AppSettings.Data.WinLeft + AppSettings.Data.WinWidth div 2,
      AppSettings.Data.WinTop + AppSettings.Data.WinHeight div 2)
  else
    D := MonitorDpiAt(Screen.WorkAreaLeft + Screen.WorkAreaWidth div 2, Screen.WorkAreaTop + Screen.WorkAreaHeight div 2);
  CurDpi := D;
  FDeviceIds := TStringList.Create;
  FSoundNames := TStringList.Create;
  FCompareMode := -1;
  FMenuPlNames := TStringList.Create;
  FDropAt := -1;
  FAddToNames := TStringList.Create;
  FLastPlaySec := -1;
  CreateNew(AOwner, 0);
  PixelsPerInch := D;
  Caption := IdleCaption;
  { the library before the panes that show it }
  { before the first scan: whether cue sheets split their music files }
  CueFilesEnabled := AppSettings.Data.ReadCueFiles;
  CueRecheckEmbedded := not AppSettings.Data.CueEmbeddedChecked;
  CueCodePage := AppSettings.Data.CueCodePage;
  CueRecheckCodePages := not AppSettings.Data.CueCodePagesChecked;
  InitLibrary;
  StartMark('library');
  { our own title bar, drawn in the theme (first: it is the topmost control);
    the debug build's --ui-bench-noframe leaves it out (a measurement) }
  {$IFDEF DEBUG}
  if not Application.HasOption('ui-bench-noframe') then
  {$ENDIF}
  begin
    EnableCustomFrame;
    TitleBar.OnPaintBack := @TitleBack;
    { the main menu at the left, next to the icon (where a
      program's menu is looked for; the icon itself opens Windows' window menu) }
    TitleBar.AddButton(icMenu, 'Main menu', @TitleMenuClick, True);
    TitleBar.AddButton(icMiniPlayer, 'Mini player (F12)', @MnMiniPlayer);
    TitleBar.AddButton(icFit, 'Full screen (F11)', @MnFullScreen);
    TitleBar.AddButton(icSettings, 'Preferences (Ctrl+P)', @TitlePrefsClick);
  end;
  BuildUI;
  BuildMenus;
  { the folder dialog wakes a drive before it lists a folder of it }
  FolderPickerWake := @WakeFolderForPicker;
  StartMark('building the window');
  FPl.OnLookup := @LibLookup;
  FPl.OnChange := @PlChanged;
  FPl.OnCollapseChange := @PlCollapseChanged;
  FPl.OnRatingChange := @PlRatingChanged;
  FPl.OnCoverClick := @PlCoverClick;
  FPl.List.OnDragOver := @PlDragOver;
  FPl.List.OnDragDrop := @PlDragDrop;
  FPl.List.OnEndDrag := @PlEndDrag;
  ApplyView(FPl, nil, '');      // the default grouping and formats (also for the screenshots)
  ApplyWindowSettings;
  { the keyboard starts in the playlist: Space, Enter and the arrow keys do
    what they say at once (in the search box, the first tab stop, Space and
    Ctrl+Left / Right would belong to the text) }
  ActiveControl := FPl.List;
  OnCloseQuery := @FormCloseQuery;
  Application.OnException := @AppException;
  Application.AddOnQueryEndSessionHandler(@AppQueryEndSession);
  Application.AddOnEndSessionHandler(@AppEndSession);
  AllowDropFiles := True;
  OnDropFiles := @FormDropFiles;
  {$IFDEF DEBUG}
  { --add-folder=<folder>: adds a library folder and scans it at start (tests;
    with --shots the screenshots show that library instead of the demo) }
  if Application.HasOption('add-folder') then
  begin
    FLibrary.AddScanFolder(ExpandFileName(Application.GetOptionValue('add-folder')));
    FLibrary.IsDirty := True;
    FLibrary.SaveDatabase;
    FDebugScan := True;
  end;
  {$ENDIF}
  { --test-repair=<report>: repairs the library twice (after the scan of
    --add-folder, or the library there is), writes the memory before / after
    into the report and closes. Also in a release build made with
    --opt=-dMEMTEST: the debug build's heaptrc changes what is measured. }
  {$IF DEFINED(DEBUG) or DEFINED(MEMTEST)}
  if Application.HasOption('test-repair') then
  begin
    FMemTest := Application.GetOptionValue('test-repair');
    {$IFNDEF DEBUG}
    if Application.HasOption('add-folder') then
    begin
      FLibrary.AddScanFolder(ExpandFileName(Application.GetOptionValue('add-folder')));
      FLibrary.IsDirty := True;
      FLibrary.SaveDatabase;
    end;
    {$ENDIF}
    {$IFDEF DEBUG}if not FDebugScan then{$ENDIF} Application.QueueAsyncCall(@MemTestLater, 0);
  end;
  {$ENDIF}
  {$IFDEF DEBUG}
  { --shots=<folder>: renders the window in both themes as PNG files, then closes }
  if Application.HasOption('shots') then
  begin
    FShotDir := IncludeTrailingPathDelimiter(Application.GetOptionValue('shots'));
    ForceDirectories(FShotDir);
    PrefsDemoDevices := True;
    FShotTimer := TAuTimer.Create(Self);
    FShotTimer.Interval := 700;
    FShotTimer.OnTimer := @ShotTick;
    if FDebugScan then FLib.Init(FLibrary) else FLib.FillDemo;
    { with a library the playlist is filled from it (ShotTick) }
    if not FDebugScan then FPl.FillDemo;
  end
  else
  {$ENDIF}
  begin
    FLib.Init(FLibrary, True);
    StartMark('library tree');
    InitPlaylists;
    StartMark('playlist');
    RestartWatcher;
    Application.QueueAsyncCall(@StartWatchAsync, 0);
    {$IFDEF DEBUG}
    { --touch-probe=<report> [--touch-pdf=<booklet>]: the demo tree and
      playlist; AuTouchProbe swipes over them, Preferences, the help and the
      booklet with simulated touch input, writes the report and closes
      (exit code = failures; Tools\ProbeTouch.ps1) }
    if Application.HasOption('touch-probe') then
    begin
      FTouchReport := Application.GetOptionValue('touch-probe');
      FLib.FillDemo;
      FPl.FillDemo;
      Application.QueueAsyncCall(@TouchProbeAsync, 0);
    end;
    if Application.HasOption('test-views') then
    begin
      FViewTestFile := Application.GetOptionValue('test-views');
      FViewTestLog := TStringList.Create;
      FViewTestTimer := TAuTimer.Create(Self);
      FViewTestTimer.Interval := 500;
      FViewTestTimer.OnTimer := @ViewTestTick;
      FViewTestTimer.Enabled := True;
    end;
    if Application.HasOption('test-drive-wait') then
    begin
      FWaitTestFile := Application.GetOptionValue('test-drive-wait');
      Application.QueueAsyncCall(@DriveWaitTestAsync, 0);
    end;
    if Application.HasOption('ui-bench') then
    begin
      FUiBenchFile := Application.GetOptionValue('ui-bench');
      FLib.FillDemo;
      FPl.FillDemo;
      Application.QueueAsyncCall(@UiBenchAsync, 0);
    end;
    {$ENDIF}
  end;
  InitPlayback;
  StartMark('audio and the rest');
end;

{ the parts of showing the window for the first time: its handles and those
  of its controls made, then sized and laid out, then painted }
procedure TMainForm.AboutToShow;
begin
  inherited AboutToShow;
  if not FStartLogged and not FStartShown then
  begin
    FStartShown := True;
    StartMark('creating the controls');
  end;
end;

procedure TMainForm.AboutToPaint;
begin
  inherited AboutToPaint;
  if not FStartLogged then
  begin
    StartMark('layout');
    { --start-tally: which controls the first painting goes to (the log) }
    if Application.HasOption('start-tally') and (PaintTally = nil) then PaintTally := TStringList.Create;
  end;
end;

{ the first time the window is on the screen: how long the start took }
procedure TMainForm.NowOnScreen;
var
  I: Integer;
  Fq: Int64;
begin
  inherited NowOnScreen;
  if FStartLogged then Exit;
  FStartLogged := True;
  StartMark('first painting');
  AddLogMeasure('[Start-up] ' + StartReport(True) + '.', '[Start-up] ' + StartReport(False) + '.');
  { closed in full screen: it starts in full screen (not in a tool mode) }
  if AppSettings.Data.FullScreenView and not ErrorBoxesOff then
    Application.QueueAsyncCall(@NowViewAsync, NOW_ENTER_FULL);
  if Application.HasOption('start-tally') and (PaintTally <> nil) then
  begin
    Fq := 1;
    QueryPerformanceFrequency(Fq);
    for I := 0 to PaintTally.Count - 1 do
      AddLog(Format('[Start-up] painting: %-34s %4d times, %8.2f ms in all', [PaintTally.Names[I],
        PtrInt(PaintTally.Objects[I]), StrToInt64Def(PaintTally.ValueFromIndex[I], 0) * 1000 / Fq]));
    FreeAndNil(PaintTally);
  end;
end;

{$IFDEF DEBUG}
procedure TMainForm.TouchProbeAsync(Data: PtrInt);
var
  Pdf: string;
begin
  if FShuttingDown then Exit;
  Pdf := '';
  if FTouchReport <> '' then
    with TStringList.Create do
    try
      Add('the probe started');
      SaveToFile(FTouchReport);
    finally
      Free;
    end;
  if Application.HasOption('touch-pdf') then Pdf := Application.GetOptionValue('touch-pdf');
  ExitCode := RunTouchProbe(Self, FPl.List, FLib.Tree, FLib.Tiles.Grid, @FLib.ShowDemoTiles, Pdf, FTouchReport);
  Close;
end;

var
  UiKernel100ns: QWord;        // ThreadCpu: the UI thread's kernel part

{ the CPU of this process's threads (100 ns units): the UI thread, the others }
procedure ThreadCpu(out AUi, AOthers: QWord);
type
  TThreadEntry32 = record
    dwSize, cntUsage, th32ThreadID, th32OwnerProcessID: DWORD;
    tpBasePri, tpDeltaPri: LongInt;
    dwFlags: DWORD;
  end;
const
  TH32CS_SNAPTHREAD = $00000004;
  THREAD_QUERY_LIMITED_INFORMATION = $0800;
var
  Snap, H: THandle;
  E: TThreadEntry32;
  C, X, K, U: TFileTime;
  Pid: DWORD;
  T: QWord;
  First, Next: function(Snap: THandle; var E: TThreadEntry32): BOOL; stdcall;
  Snapshot: function(Flags, Pid: DWORD): THandle; stdcall;
  Kernel: HMODULE;
begin
  AUi := 0;
  AOthers := 0;
  Kernel := GetModuleHandle('kernel32.dll');
  Pointer(Snapshot) := GetProcAddress(Kernel, 'CreateToolhelp32Snapshot');
  Pointer(First) := GetProcAddress(Kernel, 'Thread32First');
  Pointer(Next) := GetProcAddress(Kernel, 'Thread32Next');
  if not (Assigned(Snapshot) and Assigned(First) and Assigned(Next)) then Exit;
  Pid := GetCurrentProcessId;
  Snap := Snapshot(TH32CS_SNAPTHREAD, 0);
  if Snap = INVALID_HANDLE_VALUE then Exit;
  try
    E.dwSize := SizeOf(E);
    if First(Snap, E) then
      repeat
        if E.th32OwnerProcessID = Pid then
        begin
          H := OpenThread(THREAD_QUERY_LIMITED_INFORMATION, False, E.th32ThreadID);
          if H <> 0 then
          begin
            if GetThreadTimes(H, C, X, K, U) then
            begin
              T := QWord(K) + QWord(U);
              if E.th32ThreadID = MainThreadID then
              begin
                Inc(AUi, T);
                UiKernel100ns := QWord(K);
              end
              else Inc(AOthers, T);
            end;
            CloseHandle(H);
          end;
        end;
        E.dwSize := SizeOf(E);
      until not Next(Snap, E);
  finally
    CloseHandle(Snap);
  end;
end;

function ProcessCpu100ns: QWord;
var
  C, E, K, U: TFileTime;
begin
  Result := 0;
  if GetProcessTimes(GetCurrentProcess, C, E, K, U) then
    Result := QWord(K) + QWord(U);
end;

procedure TMainForm.UiBenchAsync(Data: PtrInt);
var
  S: string;
  P: Integer;
begin
  if FShuttingDown then Exit;
  { --ui-bench-block=<factor>: the meter's block height; --ui-bench-size=WxH:
    the window in pixels (else as it opens, maximized at first) }
  MeterBlockScale := StrToFloatDef(Application.GetOptionValue('ui-bench-block'), 1);
  S := Application.GetOptionValue('ui-bench-size');
  P := Pos('x', S);
  if P > 0 then
  begin
    WindowState := wsNormal;
    Constraints.MinWidth := 0;
    Constraints.MinHeight := 0;
    SetBounds(0, 0, StrToIntDef(Copy(S, 1, P - 1), Width), StrToIntDef(Copy(S, P + 1, 9), Height));
  end;
  FTransport.SetPlaying(True);
  FBanner.Playing := True;
  FBanner.ShowMeter := not Application.HasOption('ui-bench-nometer');
  { --ui-bench-spectrum: the spectrum in the meter's place }
  FBanner.ShowSpectrum := Application.HasOption('ui-bench-spectrum');
  FBanner.Meter.Active := FBanner.ShowMeter;
  FBanner.Spectrum.Active := FBanner.ShowMeter;
  FTransport.Seek.Enabled := True;
  { --ui-bench-nowave: the plain seek bar (the waveform's cost is the difference) }
  if not Application.HasOption('ui-bench-nowave') then ShowDemoWave;
  FUiBenchTimer := TAuTimer.Create(Self);
  FUiBenchTimer.Interval := UI_TIMER_INTERVAL_MS;
  FUiBenchTimer.OnTimer := @UiBenchTimer;
  FUiBenchTick := GetTickCount64;
  FUiBenchT0 := 0;
end;

{ as UiTimerTick while playing: the seek bar every tick, the time once a
  second, the meter (levels like music); 2 s to settle, then 15 s measured }
procedure TMainForm.UiBenchTimer(Sender: TObject);
var
  T: Double;
  Cpu, Wall, Ui1, Other1: QWord;
  W: string;
  Freq: Int64;
  I: Integer;
begin
  Inc(FUiBenchN);
  T := FUiBenchN * UI_TIMER_INTERVAL_MS / 1000;
  { --ui-bench-only=seek|time|meter|none: one part alone }
  W := Application.GetOptionValue('ui-bench-only');
  { --ui-bench-seekms=<ms>: the seek bar set only that often (else every tick) }
  if ((W = '') or (W = 'seek')) and
     (FUiBenchN mod Math.Max(1, StrToIntDef(Application.GetOptionValue('ui-bench-seekms'), 50) div 50) = 0) then
    FTransport.Seek.Position := Frac(T / 240);
  if ((W = '') or (W = 'time')) and (FUiBenchN mod 20 = 0) then
    FTransport.LblPos.Caption := FormatDuration(Trunc(T));
  { --ui-bench-only=lists: the playlist and the library tree painted anew at
    every tick (what a scrolling list costs) }
  if W = 'lists' then
  begin
    FPl.List.Invalidate;
    FLib.Tree.Invalidate;
  end;
  if FBanner.Spectrum.Visible and ((W = '') or (W = 'meter')) then
    ShowDemoSpectrum(FBanner.Spectrum, T);
  if FBanner.Meter.Active and ((W = '') or (W = 'meter')) then
  begin
    { like music: a slow envelope, peaks that differ from read to read }
    FBanner.Meter.SetLevels((0.05 + 0.2 * Abs(Sin(T * 3.1))) * (0.6 + 0.4 * Random),
      (0.05 + 0.2 * Abs(Sin(T * 2.3))) * (0.6 + 0.4 * Random));
    FBanner.Meter.SetClip(False, False);
  end;
  if (FUiBenchT0 = 0) and (GetTickCount64 - FUiBenchTick >= 2000) then
  begin
    FUiBenchT0 := GetTickCount64;
    FUiBenchCpu0 := ProcessCpu100ns;
    ThreadCpu(FUiBenchUi0, FUiBenchOther0);
    FUiBenchKernel0 := UiKernel100ns;
    MeterPaints := 0;
    MeterPaintTicks := 0;
    if PaintTally = nil then PaintTally := TStringList.Create;
    PaintTally.Clear;
  end
  else if (FUiBenchT0 <> 0) and (GetTickCount64 - FUiBenchT0 >= 15000) then
  begin
    FUiBenchTimer.Enabled := False;
    Wall := GetTickCount64 - FUiBenchT0;
    Cpu := ProcessCpu100ns - FUiBenchCpu0;
    with TStringList.Create do
    try
      Add(Format('%s, meter %s, window %d x %d px: %.1f %% of one CPU (%.0f ms CPU in %d ms), ' +
        'meter paints %.1f / s', [Application.GetOptionValue('ui-bench-only'),
         BoolToStr(FBanner.Meter.Active, 'on', 'off'), Width, Height, Cpu / 100 / Wall,
         Cpu / 10000, Wall, MeterPaints * 1000 / Wall]));
      ThreadCpu(Ui1, Other1);
      Add(Format('  UI thread %.1f %% (kernel %.1f %%), the other threads %.1f %% of one CPU',
        [(Ui1 - FUiBenchUi0) / 100 / Wall, (UiKernel100ns - FUiBenchKernel0) / 100 / Wall,
         (Other1 - FUiBenchOther0) / 100 / Wall]));
      QueryPerformanceFrequency(Freq);
      if MeterPaints > 0 then
        Add(Format('  inside the meter''s DoPaint: %.3f ms per paint', [MeterPaintTicks * 1000 / Freq / MeterPaints]));
      if PaintTally <> nil then
      begin
        for I := 0 to PaintTally.Count - 1 do
          Add(Format('  paints: %-22s %5d, %.3f ms each', [PaintTally.Names[I],
            PtrInt(PaintTally.Objects[I]), StrToInt64Def(PaintTally.ValueFromIndex[I], 0) * 1000 / Freq /
            Math.Max(1, PtrInt(PaintTally.Objects[I]))]));
        FreeAndNil(PaintTally);
      end;
      SaveToFile(FUiBenchFile);
    finally
      Free;
    end;
    Close;
  end;
end;
{$ENDIF}

destructor TMainForm.Destroy;
var
  P: TPlaybackManager;
begin
  FShuttingDown := True;
  FolderPickerWake := nil;
  { the waveform's reader: nothing more is read, and the seek bar lets go
    of the shape before it is freed }
  try
    FTransport.Seek.Wave := nil;
    if FFull <> nil then FFull.Seek.Wave := nil;
    if FMini <> nil then FMini.Seek.Wave := nil;
    WaveformFileBusy := nil;
    FreeAndNil(FWaveSvc);
    FreeAndNil(FDemoWave);
    SpectrumTapOn := False;
    FreeAndNil(FSpecAn);
    FreeAndNil(FSpecAnFine);
    FreeAndNil(FSpecGate);
  except
    LogShutdownStepError('Destroy: stop the waveform');
  end;
  { traced step by step; a failing step is written to
    ShutdownTraceLog.txt and the next ones still run (see FormCloseQuery) }
  { (when the close did not go through FormCloseQuery) a step of its own:
    a fault in another step must not leave the thread running }
  try
    StopDataBackup;
  except
    LogShutdownStepError('Destroy: stop the backup');
  end;
  WriteShutDownTrace('Destroy: closing the tool windows');
  try
    StopHangWatch;     // (when the close did not go through FormCloseQuery)
    { no request of a phone reaches a window that is being taken apart }
    RemoteShutdown;
    { the remote's library pane holds the library: gone before it }
    FRemoteLibPane := nil;
    FreeAndNil(FRemoteLibHost);
    { from here on the handler that needs no main window }
  InstallErrorBox;
    Application.RemoveOnQueryEndSessionHandler(@AppQueryEndSession);
    Application.RemoveOnEndSessionHandler(@AppEndSession);
    Application.RemoveAsyncCalls(Self);
    CloseSignalPath;
    if FVolPopup <> nil then
    begin
      { still open: its events point at this window }
      FVolPopup.OnClosed := nil;
      FVolPopup.OnVolume := nil;
      FVolPopup.OnMute := nil;
      FreeAndNil(FVolPopup);
    end;
    if FUiTimer <> nil then FUiTimer.Enabled := False;
    { their events point at this window }
    FreeAndNil(FFull);
    FreeAndNil(FMini);
    { the tool windows read the playback manager and the log }
    CloseDebugQueue;
    CloseLogWindow;
    CloseReplayGainWindow;
    CloseCoverViewer;
    CloseBooklet;
    CloseHelpWindow;
    { saves an edited biography; reads the library }
    CloseArtistInfo;
  except
    LogShutdownStepError('Destroy: close the tool windows');
  end;
  WriteShutDownTrace('Destroy: stopping the tag writer');
  try
    { the tag writer uses the playback manager and the library }
    FreeCustodian;
  except
    LogShutdownStepError('Destroy: stop the tag writer');
  end;
  WriteShutDownTrace('Destroy: freeing the playback');
  try
    if FPlayback <> nil then
    begin
      P := FPlayback;
      FPlayback := nil;
      { its Stop reports back: no events into a window being destroyed }
      P.OnTrackChange := nil;
      P.OnTrackInfoRefreshed := nil;
      P.OnStateChange := nil;
      P.OnModeChange := nil;
      P.OnSampleRateError := nil;
      P.OnBackgroundRequest := nil;
      P.Free;
    end;
    FreeAndNil(FEqStore);
  except
    LogShutdownStepError('Destroy: free the playback');
  end;
  WriteShutDownTrace('Destroy: saving and freeing the library and the playlists');
  try
    { the library after the playback (the play count of the last track) }
    FreeLibrary;
    FreeAndNil(FPlaylists);
  ReleaseUpdateCheck(FUpdateCheck);
    {$IFDEF DEBUG}
    FreeAndNil(FShotForm);
    FreeAndNil(FShotStore);
    {$ENDIF}
    FreeAndNil(FLibrary);
    FreeAndNil(UserStatsManager);
    { saved in FreeLibrary. The play threads are gone (the
      playback was freed above) - unless one did not stop in time and was
      set aside (stuck in a driver or a file read): it may still wake up and
      meet a new peak, so the book is left to it and to the end of the
      process then (a few KB, and only in that case). }
    if not PlayThreadsStillRunning then
      FreeAndNil(HeadroomBook);
  except
    LogShutdownStepError('Destroy: free the library and the playlists');
  end;
  WriteShutDownTrace('Destroy: freeing the menus');
  FMainMenu.Free;
  FPlaylistMenu.Free;
  FViewMenu.Free;
  FDeviceMenu.Free;
  FRateMenu.Free;
  FArtistMenu.Free;
  FCtxMenu.Free;
  FToneMenu.Free;
  FSeekMenu.Free;
  FDeviceIds.Free;
  FSoundNames.Free;
  FMenuPlNames.Free;
  FAddToNames.Free;
  if FIconBig <> 0 then DestroyIcon(FIconBig);
  if FIconSmall <> 0 then DestroyIcon(FIconSmall);
  inherited Destroy;
end;

procedure TMainForm.CreateWnd;
begin
  inherited CreateWnd;
  SetAppIcon;
  PublishMainWindow(Handle);
  if FPlayback <> nil then FPlayback.NotifyHandle := Handle;
end;

procedure TMainForm.SetAppIcon;
begin
  if FIconBig = 0 then FIconBig := AppIconHandle(GetSystemMetrics(SM_CXICON));
  if FIconSmall = 0 then FIconSmall := AppIconHandle(GetSystemMetrics(SM_CXSMICON));
  SendMessage(Handle, WM_SETICON, ICON_BIG, LPARAM(FIconBig));
  SendMessage(Handle, WM_SETICON, ICON_SMALL, LPARAM(FIconSmall));
end;

procedure TMainForm.BuildUI;
var
  Dat: TAppSettingsData;
begin
  Dat := AppSettings.Data;
  Constraints.MinWidth := Math.Min(S(860), Screen.WorkAreaWidth);
  Constraints.MinHeight := Math.Min(S(560), Screen.WorkAreaHeight);

  { bottom: status line (lowest), transport above it }
  FStatus := TStatusStrip.Create(Self);
  FStatus.Parent := Self;
  FStatus.Align := alBottom;
  FStatus.Top := 100000;
  FStatus.OnRgClick := @RgClick;
  FTransport := TTransportBar.Create(Self);
  FTransport.Parent := Self;
  FTransport.Align := alBottom;
  FTransport.BtnPlay.OnClick := @PlayClick;
  FTransport.BtnStop.OnClick := @StopClick;
  FTransport.BtnPrev.OnClick := @PrevClick;
  FTransport.BtnNext.OnClick := @NextClick;
  FTransport.BtnJump.OnClick := @JumpClick;
  FTransport.BtnShuffle.OnClick := @ShuffleClick;
  FTransport.BtnRepeat.OnClick := @RepeatClick;
  FTransport.BtnDevice.OnClick := @DeviceClick;
  FTransport.BtnTone.OnClick := @ToneClick;
  FTransport.BtnTone.OnContextPopup := @ToneContextPopup;
  FTransport.Seek.OnContextPopup := @SeekContextPopup;
  FTransport.BtnToneMenu.OnClick := @ToneMenuClick;
  FTransport.BtnVolume.OnClick := @VolumeClick;
  FTransport.Seek.OnChange := @SeekChange;
  FTransport.Seek.OnChangeEnd := @SeekEnd;
  FTransport.Seek.Enabled := False;

  { top: the banner and its splitter }
  FBanner := TNowPlayingBanner.Create(Self);
  FBanner.Parent := Self;
  FBanner.Align := alTop;
  if TitleBar <> nil then FBanner.Top := TitleBar.Top + TitleBar.Height;
  FBanner.Height := S(EnsureRange(Dat.TopPanelHeight, BannerMinHeight, BannerMaxHeight));
  FBanner.ShowMeter := Dat.ShowPeakmeter;
  FBanner.ShowSpectrum := Dat.MeterSpectrum;
  FBanner.OnCover := @BannerCover;
  FBanner.OnAlbum := @BannerAlbum;
  FBanner.OnArtist := @BannerArtist;
  FBanner.OnMoreArtists := @BannerMoreArtists;
  FBanner.OnRate := @BannerRate;
  FBanner.OnBadge := @BannerBadge;
  FBanner.OnHeart := @BannerHeart;
  FBanner.OnBooklet := @BannerBooklet;
  FBanner.OnContext := @BannerContext;
  { a right-click on the meter or the spectrum: the banner's menu }
  FBanner.Meter.OnContextPopup := @MeterContextPopup;
  FBanner.Spectrum.OnContextPopup := @MeterContextPopup;
  FTopSplit := TAuSplitter.Create(Self);
  FTopSplit.Parent := Self;
  FTopSplit.Align := alTop;
  FTopSplit.Height := S(6);
  FTopSplit.Top := FBanner.Top + FBanner.Height + 1;
  FTopSplit.Target := FBanner;
  FTopSplit.MinSize := S(BannerMinHeight);
  FTopSplit.MaxSize := S(BannerMaxHeight);
  FTopSplit.BackRole := crBg;
  FTopSplit.OnMoved := @TopSplitMoved;

  { middle: library | playlist }
  FMid := TAuPanel.Create(Self);
  FMid.Parent := Self;
  FMid.Align := alClient;
  FMid.BackRole := crBg;
  {$IFDEF DEBUG}
  { --test-error=start: the main window fails while it is built (the error
    window of a start that goes wrong) }
  if Application.GetOptionValue('test-error') = 'start' then
    raise Exception.Create('Test error: the main window could not be built.');
  {$ENDIF}
  FLib := TLibraryPane.Create(Self);
  FLib.Parent := FMid;
  FLib.Align := alLeft;
  FLibWanted := EnsureRange(Dat.LeftPanelWidth, MIN_LPANEL_WIDTH, 900);
  FLib.Width := S(FLibWanted);
  FLib.Tree.TextSize := PaneTextPx(Dat.LibraryFontSize);
  FLib.Tree.Accordion := Dat.AccordionEnabled;
  FLib.Tree.OnActivate := @TreeActivate;
  FLib.Tree.OnNodeContext := @TreeContext;
  FLib.BtnRescan.OnClick := @RescanClick;
  FLib.Tiles.Grid.OnActivate := @TilesActivate;
  FLib.Tiles.Grid.OnTileContext := @TilesContext;
  FLib.Tiles.Grid.OnTilePlay := @TilesPlay;
  FLib.OnTileModeChange := @LibTileMode;
  FMainSplit := TAuSplitter.Create(Self);
  FMainSplit.Parent := FMid;
  FMainSplit.Align := alLeft;
  FMainSplit.Left := FLib.Left + FLib.Width + 1;
  FMainSplit.Target := FLib;
  FMainSplit.MinSize := S(MIN_LPANEL_WIDTH);
  FMainSplit.MaxSize := S(900);
  FMainSplit.BackRole := crBg;
  FMainSplit.OnMoved := @MainSplitMoved;
  FMid.OnResize := @MidResize;
  FPl := TPlaylistPane.Create(Self);
  FPl.List.StickyHeaders := Dat.StickyHeaders;
  FPl.WorkHeadings := Dat.WorkHeadings;
  FPl.Parent := FMid;
  FPl.Align := alClient;
  FPl.List.TextSize := PaneTextPx(Dat.PlayListFontSize);
  FPl.List.OnActivate := @PlActivate;
  FPl.List.OnSelChange := @PlSelChange;
  FPlStatusDirty := True;
  FPl.List.OnRowContext := @PlContext;
  FPl.List.OnKeyDown := @PlKeyDown;
  FPl.BtnPlaylist.OnClick := @PlaylistDrop;
  FPl.BtnPlaylist.Caption := LBL_DEFAULT_PLAYLIST;
  FPl.BtnView.OnClick := @ViewClick;
  FPl.BtnSort.OnClick := @SortClick;
  FPl.BtnSortDir.OnClick := @MnSortReverse;
  FPl.OnViewChange := @PlViewChanged;
  FPl.BtnEdit.OnClick := @EditClick;

  FToast := TAuToast.Create(Self);
  FToast.Parent := FMid;
  FToast.BottomOffset := S(16);

  { tab order of the areas }
  FMid.TabOrder := 0;
  FTransport.TabOrder := 1;
  FLib.TabOrder := 0;
  FPl.TabOrder := 1;

  FUiTimer := TAuTimer.Create(Self);
  FUiTimer.Interval := UI_TIMER_IDLE_INTERVAL_MS;
  FUiTimer.OnTimer := @UiTimerTick;
end;

procedure TMainForm.BuildMenus;
var
  M, Sub: TAuMenu;
  I: Integer;
  It: TAuMenuItem;
begin
  { the main menu (the three-lines button of the title bar) }
  FMainMenu := TAuMenu.Create;
  FMainMenu.OnPopup := @MainMenuPopup;
  M := FMainMenu.AddSub('File', icFolder);
  M.Add('Add files...', @MnAddFiles, icPlus, 'Ctrl+O');
  M.Add('Add folder...', @MnAddFolder, icFolderPlus);
  M := FMainMenu.AddSub('Playback', icPlay);
  M.Add('Play / pause', @PlayClick, icPlay, 'Space');
  M.Add('Stop', @StopClick, icStopSolid);
  FStopAfterItem := M.Add('Stop after current track', @MnStopAfter, icNone, 'Ctrl+E');
  M.Add('Previous', @PrevClick, icPrev);
  M.Add('Next', @NextClick, icNext);
  M.AddSeparator;
  { (the item's Tag is the mode: Ord(TShuffleMode) / Ord(TRepeatMode)) }
  FShuffleMenu := M.AddSub('Shuffle', icShuffle);
  FShuffleMenu.Add('Off', @MnShuffleMode, icNone, '', Ord(smOff));
  FShuffleMenu.Add('Tracks', @MnShuffleMode, icNone, '', Ord(smTrack));
  FShuffleMenu.Add('Albums', @MnShuffleMode, icNone, '', Ord(smAlbum));
  FRepeatMenu := M.AddSub('Repeat', icRepeat);
  FRepeatMenu.Add('Off', @MnRepeatMode, icNone, '', Ord(rmOff));
  FRepeatMenu.Add('All', @MnRepeatMode, icNone, '', Ord(rmAll));
  FRepeatMenu.Add('One track', @MnRepeatMode, icNone, '', Ord(rmOne));
  M.AddSeparator;
  FSoundMenu := M.AddSub('EQ', icEqualizer);
  M.Add('EQ...', @ToneClick, icSliders, 'Ctrl+T');
  M.Add('Jump to Now Playing', @JumpClick, icLocate, 'Ctrl+J');
  { what the Now Playing banner opens with a click, for the keyboard }
  FNowMenu := FMainMenu.AddSub('Now playing', icNote);
  FNowMenu.Add('Cover Art Viewer...', @BannerCover, icAlbum);
  FNowMenu.Add('Artist Info...', @MnNowArtist, icArtist);
  FNowMenu.Add('Booklet Viewer...', @BannerBooklet, icDocument);
  FNowMenu.Add('Signal Path', @MnNowSignalPath, icWave);
  FNowFavItem := FNowMenu.Add('Favourite', @BannerHeart, icHeart);
  M := FMainMenu.AddSub('Library', icLibrary);
  M.Add('Search', @MnSearch, icSearch, 'Ctrl+F');
  M.Add('Refresh', @MnRefresh, icRefresh, 'F5');
  M.Add('Rescan library', @MnRescan, icScan, 'Ctrl+F5');
  M.AddSeparator;
  M.Add('Library folders...', @MnLibraryFolders, icFolderPlus);
  M := FMainMenu.AddSub('Playlist', icPlaylist);
  M.Add('New playlist...', @MnNewPlaylist, icPlus);
  M.Add('Playlist Manager...', @MnPlaylistManager, icEdit, 'Alt+P');
  M.AddSeparator;
  M.Add('Import playlist...', @MnImportM3U, icImport);
  M.Add('Export playlist...', @MnExportM3U, icExport);
  M.AddSeparator;
  M.Add('Expand all', @MnPlExpandAll, icTriDown);
  M.Add('Collapse all', @MnPlCollapseAll, icTriRight);
  M.AddSeparator;
  M.Add('Remove dead items', @MnRemoveDead, icTrash);
  M.Add('Clear the playlist', @MnClearList, icTrash);
  { the switches of Preferences that are changed now and then, at hand
    (ticked in MainMenuPopup; the items after the separator in this order) }
  M := FMainMenu.AddSub('View', icEye);
  FMainViewMenu := M;
  Sub := M.AddSub('Theme', icSun);
  FThemeMenu := Sub;
  Sub.Add('Dark', @MnThemeDark, icMoon, '', 0);
  Sub.Add('Light', @MnThemeLight, icSun, '', 1);
  Sub.Add('Follow Windows', @MnThemeSystem, icSettings, '', 2);
  Sub.AddSeparator;
  for I := 0 to AccentCount - 1 do
  begin
    It := Sub.Add(AccentNames[I], @MnAccent, icNone, '', I);
    It.Tag := I;
  end;
  M.AddSeparator;
  M.Add('Compact rows', @MnViewCompact);
  Sub := M.AddSub('Meter', icNone);
  FMeterMenu := Sub;
  Sub.Add('Off', @MnViewMeter, icNone, '', 0).Tag := 0;
  Sub.Add('Peak meter', @MnViewMeter, icNone, '', 1).Tag := 1;
  Sub.Add('Spectrum', @MnViewMeter, icNone, '', 2).Tag := 2;
  M.Add('Waveform in the seek bar', @MnViewWaveform);
  M.Add('Keep album headers in view', @MnPlSticky);
  M.Add('Cursor follows playback', @MnViewCursorFollows);
  M.Add('Library as tiles', @MnViewTiles, icNone, 'Ctrl+G');
  M.AddSeparator;
  M.Add('Full screen', @MnFullScreen, icFit, 'F11');
  M.Add('Mini player', @MnMiniPlayer, icMiniPlayer, 'F12');
  M := FMainMenu.AddSub('Tools', icSliders);
  M.Add('Properties...', @MnProperties, icTag, 'Alt+Enter');
  { the main menu's two work on the whole library and say so; the popup
    menus have them for the selection }
  M.Add('Calculate ReplayGain for the library...', @MnReplayGain, icWave);
  M.Add('Check tag consistency of the library...', @MnCheckTagsAll, icDocument);
  { a program of its own beside this one: offered only when it is there }
  if ConverterAvailable then M.Add('Convert audio files...', @MnConverter, icExport);
  M.AddSeparator;
  M.Add('Show log...', @MnLog, icLog, 'Ctrl+L');
  M.Add('Show Debug Play Queue...', @MnDebugQueue, icBug, 'Ctrl+D');
  FMainMenu.AddSeparator;
  FMainMenu.Add('Preferences...', @MnPrefs, icSettings, 'Ctrl+P');
  FMainMenu.AddSeparator;
  FMainMenu.Add('Help...', @MnHelp, icHelp, 'F1');
  FMainMenu.Add('About...', @MnAbout, icInfo);
  FMainMenu.AddSeparator;
  FMainMenu.Add('Quit', @MnQuit, icPower, 'Ctrl+Q');

  FPlaylistMenu := TAuMenu.Create;
  FViewMenu := TAuMenu.Create;
  FDeviceMenu := TAuMenu.Create;
  FRateMenu := TAuMenu.Create;
  FArtistMenu := TAuMenu.Create;
end;

procedure TMainForm.MainMenuPopup(Sender: TObject);
var
  I: Integer;
begin
  { tick the current theme and accent }
  FThemeMenu.Item(0).Checked := ThemeMode = tmDark;
  FThemeMenu.Item(1).Checked := ThemeMode = tmLight;
  FThemeMenu.Item(2).Checked := ThemeMode = tmSystem;
  for I := 0 to AccentCount - 1 do FThemeMenu.Item(4 + I).Checked := AccentIndex = I;
  { the shuffle and repeat mode }
  for I := 0 to FShuffleMenu.Count - 1 do
    FShuffleMenu.Item(I).Checked := (FPlayback <> nil) and (Ord(FPlayback.ShuffleMode) = FShuffleMenu.Item(I).Tag);
  for I := 0 to FRepeatMenu.Count - 1 do
    FRepeatMenu.Item(I).Checked := (FPlayback <> nil) and (Ord(FPlayback.RepeatMode) = FRepeatMenu.Item(I).Tag);
  { the switches of the View menu (after the Theme sub menu and a separator) }
  FMainViewMenu.Item(2).Checked := AppSettings.Data.CompactRows;
  FMeterMenu.Item(0).Checked := not AppSettings.Data.ShowPeakmeter;
  FMeterMenu.Item(1).Checked := AppSettings.Data.ShowPeakmeter and not AppSettings.Data.MeterSpectrum;
  FMeterMenu.Item(2).Checked := AppSettings.Data.ShowPeakmeter and AppSettings.Data.MeterSpectrum;
  FMeterMenu.Item(2).Caption := SpectrumMenuCaption(FBanner.SpectrumSqueezed);
  FMainViewMenu.Item(4).Checked := AppSettings.Data.WaveformSeekBar;
  FMainViewMenu.Item(5).Checked := AppSettings.Data.StickyHeaders;
  FMainViewMenu.Item(6).Checked := AppSettings.Data.CursorFollowsPlayback;
  FMainViewMenu.Item(7).Checked := FLib.TileMode;
  { what plays, with the profiles there are now }
  FillSoundMenu(FSoundMenu, False);
end;

{ the mode of the item's Tag: the playback manager only steps through its
  modes, so it is stepped until it is there }
procedure TMainForm.MnShuffleMode(Sender: TObject);
var
  I: Integer;
begin
  if FPlayback = nil then Exit;
  for I := 1 to Ord(High(TShuffleMode)) do
    if Ord(FPlayback.ShuffleMode) <> TAuMenuItem(Sender).Tag then FPlayback.ToggleShuffle;
end;

procedure TMainForm.MnRepeatMode(Sender: TObject);
var
  I: Integer;
begin
  if FPlayback = nil then Exit;
  for I := 1 to Ord(High(TRepeatMode)) do
    if Ord(FPlayback.RepeatMode) <> TAuMenuItem(Sender).Tag then FPlayback.ToggleRepeat;
end;

procedure TMainForm.MnViewCompact(Sender: TObject);
begin
  AppSettings.Data.CompactRows := not AppSettings.Data.CompactRows;
  if AppSettings.Data.CompactRows then RowDensity := ROW_DENSITY_COMPACT else RowDensity := 1.0;
  FLib.Tree.DpiChanged;
  FPl.List.DpiChanged;
end;

{ Main menu > View > Meter: Off, Peak meter or Spectrum (the item's Tag) }
procedure TMainForm.MnViewMeter(Sender: TObject);
var
  K: Integer;
begin
  K := TAuMenuItem(Sender).Tag;
  AppSettings.Data.ShowPeakmeter := K > 0;
  AppSettings.Data.MeterSpectrum := K = 2;
  ApplyMeterKind;
end;

{ the meter the settings ask for, in the banner and the full screen view }
procedure TMainForm.ApplyMeterKind;
begin
  FBanner.ShowMeter := AppSettings.Data.ShowPeakmeter;
  FBanner.ShowSpectrum := AppSettings.Data.MeterSpectrum;
  FBanner.Changed;
  if FFull <> nil then
  begin
    FFull.ShowMeter := AppSettings.Data.ShowPeakmeter;
    FFull.ShowSpectrum := AppSettings.Data.MeterSpectrum;
  end;
end;

procedure TMainForm.MnViewWaveform(Sender: TObject);
begin
  AppSettings.Data.WaveformSeekBar := not AppSettings.Data.WaveformSeekBar;
  UpdateWaveform;
end;

{ the library pane as tiles or as the tree (also the two buttons of the pane) }
procedure TMainForm.MnViewTiles(Sender: TObject);
begin
  FLib.SetTileMode(not FLib.TileMode, True);
  FLib.FocusList;
end;

{ the tree and the tiles each have a width of the library pane: the tiles
  take their own once the border was dragged while they were shown }
procedure TMainForm.LibTileMode(Sender: TObject);
begin
  if FLib.TileMode then
  begin
    if AppSettings.Data.LeftPanelWidthTiles > 0 then FLibWanted := AppSettings.Data.LeftPanelWidthTiles;
  end
  else if AppSettings.Data.LeftPanelWidth > 0 then
    FLibWanted := AppSettings.Data.LeftPanelWidth;
  FLibWanted := EnsureRange(FLibWanted, MIN_LPANEL_WIDTH, 900);
  MidResize(nil);
end;

procedure TMainForm.MnViewCursorFollows(Sender: TObject);
begin
  AppSettings.Data.CursorFollowsPlayback := not AppSettings.Data.CursorFollowsPlayback;
end;

procedure TMainForm.ApplyWindowSettings;
var
  Dat: TAppSettingsData;
begin
  Dat := AppSettings.Data;
  Position := poDesigned;
  if (Dat.WinLeft <> VAL_UNINITIALIZED_POS) and (Dat.WinWidth >= MIN_FORM_WIDTH) then
  begin
    { the size is stored in pixels: it follows a scaling that is another one
      now than when it was stored (nothing changes while it is the same) }
    RescaleRememberedWindow(MonitorWorkAreas, Dat.WinDpi, PixelsPerInch, Constraints.MinWidth, Constraints.MinHeight,
      Dat.WinLeft, Dat.WinTop, Dat.WinWidth, Dat.WinHeight);
    SetBounds(Dat.WinLeft, Dat.WinTop, Dat.WinWidth, Dat.WinHeight);
  end
  else
  begin
    Width := Math.Min(S(1440), Screen.WorkAreaWidth - S(40));
    Height := Math.Min(S(900), Screen.WorkAreaHeight - S(40));
    Left := Screen.WorkAreaLeft + (Screen.WorkAreaWidth - Width) div 2;
    Top := Screen.WorkAreaTop + (Screen.WorkAreaHeight - Height) div 2;
  end;
  if Dat.WinState = wsMaximized then WindowState := wsMaximized;
end;

procedure TMainForm.SaveWindowSettings;
begin
  GatherSettings;
  AppSettings.SaveValues;
end;

const
  SETTINGS_LOOK_MS = 30000;

{ From the UI timer: what changed in the settings since they were saved - a
  tone preset, the device, the theme, a pane's size - is written once it has
  stayed the same from one look to the next, so that it does not wait for
  the close (which a crash or a power cut never reaches). }
procedure TMainForm.CheckSettingsSave;
begin
  {$IFDEF DEBUG}
  if FShotDir <> '' then Exit;   // screenshot mode leaves no trace
  {$ENDIF}
  if GetTickCount64 - FSettingsLookTick < SETTINGS_LOOK_MS then Exit;
  FSettingsLookTick := GetTickCount64;
  GatherSettings;
  AppSettings.SaveWhenSettled;
end;

{ what the settings hold of the window as it is now }
procedure TMainForm.GatherSettings;
begin
  { the width the user chose, not the one a narrow window allows just now
    (the tiles have one of their own only once the border was dragged
    while they were shown: MainSplitMoved) }
  if not FLib.TileMode then AppSettings.Data.LeftPanelWidth := FLibWanted
  else if AppSettings.Data.LeftPanelWidthTiles > 0 then AppSettings.Data.LeftPanelWidthTiles := FLibWanted;
  FLib.SaveView;
  if FMini <> nil then
  begin
    AppSettings.Data.MiniLeft := PlaceToStore(FMini.Left);
    AppSettings.Data.MiniTop := PlaceToStore(FMini.Top);
  end;
  if FTone <> nil then
  begin
    AppSettings.Data.ToneWinLeft := PlaceToStore(FTone.Left);
    AppSettings.Data.ToneWinTop := PlaceToStore(FTone.Top);
  end;
  AppSettings.Data.TopPanelHeight := Round(FBanner.Height / UIScale);
  AppSettings.Data.LibraryFontSize := EnsureRange(Round(FLib.Tree.TextSize) - 2, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  AppSettings.Data.PlayListFontSize := EnsureRange(Round(FPl.List.TextSize) - 2, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  { the remote control: a new code, a device let in or removed }
  if FRemoteLoaded then
  begin
    AppSettings.Data.RemoteCode := RemoteAccess.Code;
    AppSettings.Data.RemoteDevices := RemoteAccess.DevicesText;
  end;
  AppSettings.TakeWindow(Self);
end;

{ the close is traced step by step (uCrashTracer: written to
  ShutdownTraceLog.txt only when a step fails), and a failing step does not
  stop the ones after it }
{ closing while tags are written, ReplayGain is calculated or the library is
  scanned asks first }
function TMainForm.ConfirmCloseWhileBusy: Boolean;
var
  Lines: string;
begin
  Result := True;
  if AppStateManager = nil then Exit;
  Lines := '';
  if AppStateManager.HasState(esBackgroundIOBusy) then
    Lines := Lines + '- Tags are being written to the files. Files not written yet keep their old tags.' + sLineBreak;
  if AppStateManager.HasState(esReplayGainBusy) then
    Lines := Lines + '- ReplayGain is being calculated, or its results are not saved yet. They are lost.' + sLineBreak;
  if (FLibrary <> nil) and FLibrary.IsScanning then
    Lines := Lines + '- The library is being scanned. Refresh the library later to finish it.' + sLineBreak;
  if Lines = '' then Exit;
  Result := ALMessageDlg('Still working', 'Aulumic is still busy:' + sLineBreak + sLineBreak + Lines +
    sLineBreak + 'Close anyway?', 'Close anyway', 'Keep running', False, mbNo, mkWarning) = mrYes;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := True;
  if (not FShuttingDown) and not ConfirmCloseWhileBusy then
  begin
    CanClose := False;
    Exit;
  end;
  { the close may keep the window busy for seconds: no hang report for it }
  StopHangWatch;
  BeginShutdownTrace;
  FShuttingDown := True;
  { a backup in work stops before the final saves (it stops between two
    files, in a moment) }
  try
    StopDataBackup;
  except
    LogShutdownStepError('Close: stop the backup');
  end;
  StopReceiving;         // a later start no longer hands its files to this copy
  WriteShutDownTrace('Close: stopping the timer and the playback');
  try
    if FUiTimer <> nil then FUiTimer.Enabled := False;
    if FTone <> nil then
    begin
      AppSettings.Data.ToneWinLeft := PlaceToStore(FTone.Left);
      AppSettings.Data.ToneWinTop := PlaceToStore(FTone.Top);
    end;
    if FPlayback <> nil then FPlayback.Stop;
  except
    LogShutdownStepError('Close: stop the playback');
  end;
  {$IFDEF DEBUG}
  if FShotDir <> '' then Exit;   // screenshot mode leaves no trace
  {$ENDIF}
  WriteShutDownTrace('Close: saving the playlists');
  try
    FreePlaylists;
  except
    LogShutdownStepError('Close: save the playlists');
  end;
  WriteShutDownTrace('Close: saving the window settings');
  try
    SaveWindowSettings;
  except
    LogShutdownStepError('Close: save the window settings');
  end;
  WriteShutDownTrace('Close: saving the library, asking about what could not be saved');
  try
    SaveBeforeClose;
  except
    LogShutdownStepError('Close: save the library and ask about failed saves');
  end;
  WriteShutDownTrace('Close: saving the log');
  try
    { at every exit: the last session's log is what a report of a dropout,
      a slow start or a scan needs; a session with an error also keeps a
      dated copy }
    SaveLog(False);
  except
    LogShutdownStepError('Close: save the log');
  end;
end;

{ ---- a save that failed ---- }

const
  SAVE_WHAT: array[TSaveKind] of string = (SAVE_WHAT_LIBRARY, SAVE_WHAT_STATS,
    SAVE_WHAT_PLAYLISTS, SAVE_WHAT_SETTINGS);
  SAVE_NOTE_MS  = 10000;            // as the other notes of the status line
  SAVE_RETRY_MS = 5 * 60 * 1000;

{ A store that writes nothing on purpose - its file was in use at the start -
  has not failed: the stores themselves leave that case out. }
function TMainForm.SaveHasFailed(AKind: TSaveKind): Boolean;
begin
  case AKind of
    skLibrary:   Result := (FLibrary <> nil) and FLibrary.SaveFailed;
    skStats:     Result := (UserStatsManager <> nil) and UserStatsManager.SaveFailed;
    skPlaylists: Result := (FPlaylists <> nil) and FPlaylists.SaveFailed;
    else         Result := AppSettings.SaveFailed;
  end;
end;

{ one entry per save that has failed: what, its file and the reason ('' when
  everything is saved) }
function TMainForm.FailedSavesText: string;
var
  K: TSaveKind;
  FileName, Reason: string;
begin
  Result := '';
  for K := Low(TSaveKind) to High(TSaveKind) do
  begin
    if not SaveHasFailed(K) then Continue;
    case K of
      skLibrary:
        begin
          FileName := FLibrary.DatabaseFile;
          Reason := FLibrary.SaveError;
        end;
      skStats:
        begin
          FileName := UserStatsManager.FilePath;
          Reason := UserStatsManager.SaveError;
        end;
      skPlaylists:
        begin
          FileName := FPlaylists.FileName;
          Reason := FPlaylists.SaveError;
        end;
      else
        begin
          FileName := AppSettings.IniPath;
          Reason := AppSettings.SaveError;
        end;
    end;
    Result := Result + SafeFormat(FMT_MSG_NOT_SAVED_ITEM, [SAVE_WHAT[K], FileName, Reason]);
  end;
end;

procedure TMainForm.TrySavesAgain;
begin
  if SaveHasFailed(skPlaylists) then FPlaylists.Save;
  if SaveHasFailed(skSettings) then AppSettings.Save(Self);
  if SaveHasFailed(skLibrary) and not FLibrary.IsScanning then FLibrary.SaveDatabase;
  if SaveHasFailed(skStats) then UserStatsManager.SaveToFile;
end;

{ The daily backup of the data (uAppBackup), from the UI timer: a minute
  after the start and then every ten minutes it is looked whether the day
  has its backup; if not, a thread makes it. The thread's result is taken
  here: a line in the log, and after a failure no new try for an hour and
  the note in the status line - once a session for a failure of one kind
  (a data folder that cannot be written would else say it every hour).
  Never in a tool mode. }
procedure TMainForm.CheckDataBackup;
const
  FIRST_LOOK_MS = 60 * 1000;
  LOOK_MS       = 10 * 60 * 1000;
  RETRY_MS      = 60 * 60 * 1000;
var
  T: QWord;
  R: TBackupReport;
begin
  T := GetTickCount64;
  if FBackup <> nil then
  begin
    if not FBackup.Done then Exit;
    R := FBackup.Report;
    FBackup.WaitFor;
    FreeAndNil(FBackup);
    case R.Outcome of
      boDone:
        begin
          AddLog(BackupReportText(R));
          FBackupFailTick := 0;
        end;
      boAlreadyToday, boNothingToCopy, boCancelled: ;
      { nothing to back up now: looked at again in an hour, not in ten minutes }
      boUnchanged: FBackupNextTick := T + RETRY_MS;
    else
      begin
        AddLog(BackupReportText(R));
        FBackupFailTick := T;
        if FBackupFailTick = 0 then FBackupFailTick := 1;
        if not (R.Outcome in FBackupNoted) then
        begin
          Include(FBackupNoted, R.Outcome);
          FSaveNoteText := STATUS_BACKUP_NOT_MADE;
          FSaveNoteTick := T;
          FLastStatusTick := 0;         // the status line now
        end;
      end;
    end;
    Exit;
  end;
  if ErrorBoxesOff or not AppSettings.Data.BackupData then Exit;
  if FBackupNextTick = 0 then
  begin
    FBackupNextTick := T + FIRST_LOOK_MS;
    {$IFDEF DEBUG}
    if Application.HasOption('backup-now') then FBackupNextTick := T + 2000;
    {$ENDIF}
  end;
  if T < FBackupNextTick then Exit;
  FBackupNextTick := T + LOOK_MS;
  if (FBackupFailTick <> 0) and (T - FBackupFailTick < RETRY_MS) then Exit;
  if AppBackupMadeOn(AppDataDir, Date) then Exit;
  FBackup := TAppBackupThread.Create(AppDataDir, Date);
end;

{ at the end of the program: a backup in work stops between two files and
  leaves nothing behind }
procedure TMainForm.StopDataBackup;
begin
  if FBackup = nil then Exit;
  FBackup.Cancel;
  FBackup.WaitFor;
  FreeAndNil(FBackup);
end;

{ From the UI timer. A save that has just failed is said once in the status
  line (the stores write the log line); while one has failed, the saves are
  tried again every few minutes - what is not journaled would else stay in
  memory until something else starts a save. }
procedure TMainForm.CheckSaves;
var
  K: TSaveKind;
  Failed, Any: Boolean;
begin
  Any := False;
  for K := Low(TSaveKind) to High(TSaveKind) do
  begin
    Failed := SaveHasFailed(K);
    if Failed and not FSaveFailedSeen[K] then
    begin
      FSaveNoteText := SafeFormat(FMT_STATUS_NOT_SAVED, [SAVE_WHAT[K]]);
      FSaveNoteTick := GetTickCount64;
      FSaveRetryTick := FSaveNoteTick;
      FLastStatusTick := 0;         // the status line now
    end;
    FSaveFailedSeen[K] := Failed;
    Any := Any or Failed;
  end;
  if Any and (GetTickCount64 - FSaveRetryTick >= SAVE_RETRY_MS) then
  begin
    FSaveRetryTick := GetTickCount64;
    TrySavesAgain;
  end;
end;

{ the note of CheckSaves while it is shown, else '' }
function TMainForm.SaveNote: string;
begin
  if (FSaveNoteTick <> 0) and (GetTickCount64 - FSaveNoteTick < SAVE_NOTE_MS) then
    Result := FSaveNoteText
  else
  begin
    FSaveNoteTick := 0;
    Result := '';
  end;
end;

{ True = try again. No window when Windows ends the session (it would hold
  the shutdown up) and none in the tool modes: the log has the lines.
  The debug build's --test-not-saved answers without the window: Try again
  once, then Close anyway. }
function TMainForm.AskNotSaved(const AItems: string): Boolean;
begin
  Result := False;
  {$IFDEF DEBUG}
  if Application.HasOption('test-not-saved') then
  begin
    Inc(FNotSavedAnswers);
    Exit(FNotSavedAnswers = 1);
  end;
  {$ENDIF}
  if FSessionEnding or ErrorBoxesOff then Exit;
  Result := ALMessageDlg(TITLE_NOT_SAVED, SafeFormat(FMT_MSG_NOT_SAVED, [AItems]),
    BTN_TRY_AGAIN, BTN_CLOSE_ANYWAY, False, mbYes, mkWarning) = mrYes;
end;

{ The last step of the close that saves. The library and the statistics are
  saved here already (the destructor saves them once more, for the play count
  of the last track), so that everything that could not be saved can still be
  said - and tried again while the window with the question is open. }
procedure TMainForm.SaveBeforeClose;
var
  Items: string;
begin
  { once per close, also should the close query run again (a second close
    request while the question is open) }
  if FCloseSavesAsked then Exit;
  FCloseSavesAsked := True;
  if (FLibrary <> nil) and FLibrary.IsDirty and not FLibrary.IsScanning then FLibrary.SaveDatabase;
  if (UserStatsManager <> nil) and UserStatsManager.IsDirty then UserStatsManager.SaveToFile;
  repeat
    Items := FailedSavesText;
    if Items = '' then Exit;
    AddLog(SafeFormat(FMT_LOG_NOT_SAVED_AT_CLOSE,
      [StringReplace(Trim(Items), sLineBreak, ' ', [rfReplaceAll])]), False, True);
    if not AskNotSaved(Items) then Exit;
    TrySavesAgain;
  until False;
end;

{ ---- Windows ends the session ---- }

{ everything that is only saved at the close, without closing anything: the
  session may still go on (another program can refuse the shutdown) }
procedure TMainForm.SaveForSessionEnd;
begin
  {$IFDEF DEBUG}
  if FShotDir <> '' then Exit;   // screenshot mode leaves no trace
  {$ENDIF}
  try
    { a playlist edit of the last moments, the playlist shown }
    if FPlaylists <> nil then
    begin
      SaveShownPlaylist(True);
      AppSettings.Data.ActivePlayList := FShownPl;
      FPlaylists.Save;
    end;
  except
    LogShutdownStepError('Session end: save the playlists');
  end;
  try
    if FTone <> nil then
    begin
      AppSettings.Data.ToneWinLeft := PlaceToStore(FTone.Left);
      AppSettings.Data.ToneWinTop := PlaceToStore(FTone.Top);
    end;
    SaveWindowSettings;
  except
    LogShutdownStepError('Session end: save the settings');
  end;
  try
    { changes since the last snapshot are in the journals already; the
      snapshots make the next start as fast as usual }
    if (FLibrary <> nil) and FLibrary.IsDirty then FLibrary.SaveDatabase;
    if (UserStatsManager <> nil) and UserStatsManager.IsDirty then UserStatsManager.SaveToFile;
    SaveHeadroom;
  except
    LogShutdownStepError('Session end: save the library and the statistics');
  end;
  try
    { at every exit, as at a normal close }
    SaveLog(False);
  except
    LogShutdownStepError('Session end: save the log');
  end;
end;

{ Windows asks whether the session may end: saved now - after this the process
  may be ended at any moment. While tags are being written the answer is no,
  with a reason for the screen on which Windows lists the programs that hold
  a shutdown up: files not written yet would keep their old tags. The person
  at the PC decides there whether to wait or to shut down anyway. }
procedure TMainForm.AppQueryEndSession(var Cancel: Boolean);
begin
  Cancel := False;
  if FShuttingDown then Exit;
  SaveForSessionEnd;
  if (AppStateManager <> nil) and AppStateManager.HasState(esBackgroundIOBusy) and
     SetShutdownBlock(Handle, SHUTDOWN_REASON_TAGS) then
  begin
    Cancel := True;
    AddLog(LOG_SHUTDOWN_HELD_FOR_TAGS);
  end;
end;

{ the session ends now: the close without its question (the playback stops,
  everything is saved), then the program leaves its message loop. Queued:
  Application.Terminate inside the WM_ENDSESSION that Windows waits for could
  block (about 1 shutdown in 5 would never end). Windows usually ends
  the process as soon as this returns. }
procedure TMainForm.AppEndSession(Sender: TObject);
var
  CanClose: Boolean;
begin
  ClearShutdownBlock;
  if FShuttingDown then Exit;
  FShuttingDown := True;
  FSessionEnding := True;       // what cannot be saved is logged, not asked about
  StopReceiving;
  CanClose := True;
  FormCloseQuery(Self, CanClose);
  try
    { the track that was playing counts now: the destructor, which counts it
      at a normal close, may never run }
    SaveAtSessionEnd(@CommitPlay, FLibrary, UserStatsManager);
  except
    LogShutdownStepError('Session end: save the library and the statistics');
  end;
  Application.QueueAsyncCall(@TerminateAfterEndSession, 0);
end;

procedure TMainForm.TerminateAfterEndSession(Data: PtrInt);
begin
  Application.Terminate;
end;

{ ---- theme ---- }

procedure TMainForm.SetThemeMode(M: TAuThemeMode);
begin
  SetTheme(M, AccentIndex);
  AppSettings.Data.ThemeMode := Ord(ThemeMode);
  AppSettings.Data.DarkMode := ThemeIsDark;
end;

procedure TMainForm.SetAccent(A: Integer);
begin
  SetTheme(ThemeMode, A);
  AppSettings.Data.Accent := AccentIndex;
end;

procedure TMainForm.ThemeUpdated;
begin
  inherited ThemeUpdated;
  if FBanner <> nil then FBanner.Changed;
  if TitleBar <> nil then TitleBar.Invalidate;
end;

procedure TMainForm.WndProc(var Message: TLMessage);
begin
  if Message.Msg = WM_AUDIO_ENGINE_LOG then
  begin
    { a log line of the audio engine (posted by the play thread) }
    AppLog.EngineMessage(Message.WParam, Message.LParam);
    Message.Result := 0;
    Exit;
  end;
  if Message.Msg = WM_APPCOMMAND then
  begin
    { media keys while the window is active }
    case (Message.LParam shr 16) and $0FFF of
      14: begin PlayPause; Message.Result := 1; Exit; end;   // APPCOMMAND_MEDIA_PLAY_PAUSE
      13: begin StopPlayback; Message.Result := 1; Exit; end; // APPCOMMAND_MEDIA_STOP
      11: begin NextTrack; Message.Result := 1; Exit; end;    // APPCOMMAND_MEDIA_NEXTTRACK
      12: begin PrevTrack; Message.Result := 1; Exit; end;    // APPCOMMAND_MEDIA_PREVIOUSTRACK
    end;
  end;
  if (Message.Msg = WM_SYSCOMMAND) and ((Message.WParam and $FFF0) = SC_KEYMENU) and
     (Message.LParam = 0) then
  begin
    { F10, or Alt pressed and let go: what opens a menu bar opens the main
      menu (Alt+Space, the system menu, comes with a character). The key of
      another window of the program arrives here too: it does nothing. }
    if GetActiveWindow = Handle then OpenMainMenuByKey;
    Message.Result := 0;
    Exit;
  end;
  inherited WndProc(Message);
  if (Message.Msg = WM_SETTINGCHANGE) and (ThemeMode = tmSystem) and (Message.LParam <> 0) and
     (UnicodeString(PWideChar(Message.LParam)) = 'ImmersiveColorSet') then
    SetTheme(tmSystem, AccentIndex);
end;

procedure TMainForm.MnThemeDark(Sender: TObject);
begin
  SetThemeMode(tmDark);
end;

procedure TMainForm.MnThemeLight(Sender: TObject);
begin
  SetThemeMode(tmLight);
end;

procedure TMainForm.MnThemeSystem(Sender: TObject);
begin
  SetThemeMode(tmSystem);
end;

procedure TMainForm.MnAccent(Sender: TObject);
begin
  SetAccent(TAuMenuItem(Sender).Tag);
end;

{ ---- banner ---- }

procedure TMainForm.TitleBack(Sender: TObject; G: TGfx);
begin
  { the title bar continues the top colour of the banner }
  if FBanner <> nil then G.FillRect(0, 0, TitleBar.Width, TitleBar.Height, FBanner.TopColor)
  else G.FillRect(0, 0, TitleBar.Width, TitleBar.Height, clPanel);
end;

{ the main menu and Preferences buttons are in the title bar }
procedure TMainForm.TitleMenuClick(Sender: TObject);
var
  R: TRect;
begin
  R := TitleBar.ButtonScreenRect(0);
  UpdateNowMenu;
  FMainMenu.Popup(R.Left, R.Bottom);
end;

{ the main menu from the keyboard: its first entry is marked, the arrow keys
  go on from there }
procedure TMainForm.OpenMainMenuByKey;
begin
  if FShuttingDown or (FMainMenu = nil) or FMainMenu.IsOpen then Exit;
  KeyboardCues := True;
  TitleMenuClick(nil);
end;

procedure TMainForm.TitlePrefsClick(Sender: TObject);
begin
  MnPrefs(Sender);
end;

procedure TMainForm.BannerCover(Sender: TObject);
begin
  if FPlayingPath = '' then Exit;
  ShowCoverViewer(Self, FCurrentMeta, FPlayingPath);
end;

procedure TMainForm.BannerAlbum(Sender: TObject);
begin
  BannerCover(Sender);
end;

procedure TMainForm.BannerArtist(Sender: TObject; const AName: string);
begin
  ShowArtistInfo(Self, FLibrary, AName);
end;

procedure TMainForm.BannerMoreArtists(Sender: TObject; ScreenPt: TPoint);
var
  I: Integer;
begin
  { those the line has no room for, with the roles at the right }
  FMenuPeople := FBanner.OverflowPeople;
  FArtistMenu.Clear;
  for I := 0 to High(FMenuPeople) do
    FArtistMenu.Add(FMenuPeople[I].Name, @MnOverflowArtist, icArtist, FMenuPeople[I].Roles, I);
  FArtistMenu.Popup(ScreenPt.X, ScreenPt.Y);
end;

{ the signal path as a popup under the badge; a second click closes
  it. The device name is looked up once (it enumerates the devices). }
procedure TMainForm.BannerBadge(Sender: TObject; ScreenPt: TPoint);
begin
  if not SignalPathOpen then FSigDevice := CurrentDeviceName;
  ShowSignalPath(ScreenPt.X, ScreenPt.Y, ScreenPt.Y - S(36), @FillSignalPath);
end;

procedure TMainForm.FillSignalPath(P: TAuSignalPath);
begin
  if FShuttingDown or (FPlayback = nil) then Exit;
  BuildSignalPath(P, FPlayback.GetSignalInfo, FCurrentMeta, FPlayingPath, FSigDevice,
    FPlayback.State = psPaused);
end;

{ the built-in booklet viewer: the PDFs
  of the playing album's folder, its sub folders and a disc folder's parent }
procedure TMainForm.BannerBooklet(Sender: TObject);
var
  L: TStringList;
begin
  if FPlayingPath = '' then Exit;
  L := TStringList.Create;
  try
    FindBooklets(ExtractFileDir(FPlayingPath), L);
    if L.Count > 0 then ShowBooklet(L)
    else AuMessage('This album has no PDF booklet.', amInfo, abOK, 'Booklet');
  finally
    L.Free;
  end;
end;

{ Main menu > Now playing: the first of the playing track's artists }
procedure TMainForm.MnNowArtist(Sender: TObject);
var
  N: string;
begin
  if FPlayingPath = '' then Exit;
  N := FBanner.FirstPerson;
  if N = '' then N := FCurrentMeta.Artist;
  if N <> '' then BannerArtist(Sender, N);
end;

procedure TMainForm.MnNowSignalPath(Sender: TObject);
begin
  if FPlayingPath = '' then Exit;
  BannerBadge(Sender, FBanner.BadgePopupPoint);
end;

{ the entries of Now playing work on the playing track: greyed out while
  nothing plays, Favourite ticked as the heart is }
procedure TMainForm.UpdateNowMenu;
var
  I: Integer;
begin
  if FNowMenu = nil then Exit;
  for I := 0 to FNowMenu.Count - 1 do FNowMenu.Item(I).Enabled := FPlayingPath <> '';
  if FNowFavItem <> nil then FNowFavItem.Checked := (FPlayingPath <> '') and FBanner.Favorite;
end;

{ ---- panes ---- }

procedure TMainForm.TopSplitMoved(Sender: TObject);
begin
  AppSettings.Data.TopPanelHeight := Round(FBanner.Height / UIScale);
end;

procedure TMainForm.MainSplitMoved(Sender: TObject);
begin
  FLibWanted := Round(FLib.Width / UIScale);
  if FLib.TileMode then AppSettings.Data.LeftPanelWidthTiles := FLibWanted
  else AppSettings.Data.LeftPanelWidth := FLibWanted;
end;

{ the playlist keeps at least
  MIN_RPANEL_WIDTH (a narrower window narrows the library pane, down to
  MIN_LPANEL_WIDTH); the splitter cannot go past that either.
  When the window gets wider again the pane goes back to the
  width the user chose (FLibWanted, set by the splitter). Otherwise it would
  stay narrow: with the display switched off Windows may give the desktop a
  small size for a moment, the window shrinks with it - and the library pane
  would be narrow for good when the display comes back. }
procedure TMainForm.MidResize(Sender: TObject);
var
  MaxW, W: Integer;
begin
  if (FLib = nil) or (FMainSplit = nil) or (WindowState = wsMinimized) or
    (FMid.ClientWidth <= 0) then Exit;
  UseDpiOf(FMid);
  MaxW := Max(S(MIN_LPANEL_WIDTH), Min(S(900), FMid.ClientWidth - FMainSplit.Width - S(MIN_RPANEL_WIDTH)));
  FMainSplit.MaxSize := MaxW;
  if FMainSplit.Dragging then
  begin
    if FLib.Width > MaxW then FLib.Width := MaxW;
    Exit;
  end;
  W := EnsureRange(S(FLibWanted), S(MIN_LPANEL_WIDTH), MaxW);
  if FLib.Width <> W then FLib.Width := W;
end;

procedure TMainForm.StepLibSize(ADelta: Integer);
var
  V: Integer;
begin
  if FLib.TileMode then
  begin
    if ADelta = 0 then V := TILE_SIZE_DEFAULT else V := FLib.Tiles.Grid.TileSize + ADelta;
    FLib.Tiles.Grid.TileSize := EnsureRange(V, 0, TILE_SIZE_MAX);
    AppSettings.Data.LibraryTileSize := FLib.Tiles.Grid.TileSize;
    Exit;
  end;
  if ADelta = 0 then V := FONT_LISTDEFAULTSIZE else V := AppSettings.Data.LibraryFontSize + ADelta;
  AppSettings.Data.LibraryFontSize := EnsureRange(V, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  FLib.Tree.TextSize := PaneTextPx(AppSettings.Data.LibraryFontSize);
  FLib.TextSizeChanged;
end;

procedure TMainForm.StepPlSize(ADelta: Integer);
var
  V: Integer;
begin
  if ADelta = 0 then V := FONT_LISTDEFAULTSIZE else V := AppSettings.Data.PlayListFontSize + ADelta;
  AppSettings.Data.PlayListFontSize := EnsureRange(V, FONT_MAIN_MINSIZE, FONT_MAIN_MAXSIZE);
  FPl.List.TextSize := PaneTextPx(AppSettings.Data.PlayListFontSize);
end;

{ what a stepper line of a menu shows for the pane }
procedure TMainForm.FillLibSizeItem(AItem: TAuMenuItem);
var
  V: Integer;
begin
  if FLib.TileMode then
  begin
    V := EnsureRange(FLib.Tiles.Grid.TileSize, 0, TILE_SIZE_MAX);
    AItem.StepText := TILE_SIZE_OPTIONS[V].DisplayName;
    AItem.StepLow := V <= 0;
    AItem.StepHigh := V >= TILE_SIZE_MAX;
    Exit;
  end;
  V := AppSettings.Data.LibraryFontSize;
  AItem.StepText := IntToStr(V);
  AItem.StepLow := V <= FONT_MAIN_MINSIZE;
  AItem.StepHigh := V >= FONT_MAIN_MAXSIZE;
end;

procedure TMainForm.FillPlSizeItem(AItem: TAuMenuItem);
var
  V: Integer;
begin
  V := AppSettings.Data.PlayListFontSize;
  AItem.StepText := IntToStr(V);
  AItem.StepLow := V <= FONT_MAIN_MINSIZE;
  AItem.StepHigh := V >= FONT_MAIN_MAXSIZE;
end;

{ the line of a menu that changes the size of what a pane shows }
procedure TMainForm.AddSizeLine(AMenu: TAuMenu; APlaylist: Boolean);
const
  KEYS = 'Ctrl +/-';   // short: the line also holds three buttons and the value
var
  It: TAuMenuItem;
begin
  if APlaylist then It := AMenu.AddStepper('Text size', @MnPlSizeStep, icNone, KEYS)
  else if FLib.TileMode then It := AMenu.AddStepper('Tile size', @MnLibSizeStep, icNone, KEYS)
  else It := AMenu.AddStepper('Text size', @MnLibSizeStep, icNone, KEYS);
  { a number of two digits; the names of the tile sizes need more }
  if APlaylist or not FLib.TileMode then It.StepWidth := 30;
  if APlaylist then FillPlSizeItem(It) else FillLibSizeItem(It);
end;

procedure TMainForm.MnLibSizeStep(Sender: TObject; ADelta: Integer);
begin
  StepLibSize(ADelta);
  FillLibSizeItem(TAuMenuItem(Sender));
end;

procedure TMainForm.MnPlSizeStep(Sender: TObject; ADelta: Integer);
begin
  StepPlSize(ADelta);
  FillPlSizeItem(TAuMenuItem(Sender));
end;

procedure TMainForm.PlActivate(Sender: TObject; Row: Integer);
begin
  PlayEntry(FPl.EntryOfRow(Row));
end;

procedure TMainForm.PlKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_DELETE) and (Shift = []) then
  begin
    Key := 0;
    RemoveSelected;
  end;
end;

procedure TMainForm.EditClick(Sender: TObject);
begin
  MnPlaylistManager(Sender);
end;

procedure TMainForm.RescanClick(Sender: TObject);
begin
  MnRescan(Sender);
end;

{ ---- transport ---- }

procedure TMainForm.PlayClick(Sender: TObject);
begin
  PlayPause;
end;

procedure TMainForm.StopClick(Sender: TObject);
begin
  StopPlayback;
end;

procedure TMainForm.PrevClick(Sender: TObject);
begin
  PrevTrack;
end;

procedure TMainForm.NextClick(Sender: TObject);
begin
  NextTrack;
end;

procedure TMainForm.JumpClick(Sender: TObject);
begin
  JumpToNowPlaying;
end;

procedure TMainForm.ShuffleClick(Sender: TObject);
begin
  if FPlayback <> nil then FPlayback.ToggleShuffle;
end;

procedure TMainForm.RepeatClick(Sender: TObject);
begin
  if FPlayback <> nil then FPlayback.ToggleRepeat;
end;

procedure TMainForm.ToneClick(Sender: TObject);
begin
  ShowTone;
end;

{ ---- menu items ---- }

procedure TMainForm.MnSearch(Sender: TObject);
begin
  if FLib.Search.CanFocus then
  begin
    FLib.Search.SetFocus;
    FLib.Search.SelectAll;
  end;
end;


procedure TMainForm.MnLog(Sender: TObject);
begin
  ShowLogWindow(Self);
end;

procedure TMainForm.MnDebugQueue(Sender: TObject);
begin
  if DebugQueueVisible then CloseDebugQueue
  else ShowDebugQueue(Self, FPlayback, @LibLookup);
end;

procedure TMainForm.MnPrefs(Sender: TObject);
begin
  ShowPrefsPage(-1);
end;

{ the Preferences dialog; after OK the new settings are applied:
  the engine gets its config (the
  playing track restarts when an audio setting or the device changed), the
  playlist is shown again when its default formats changed, the library
  tree is filled again for other groups, new folders are scanned }
procedure TMainForm.ShowPrefsPage(APage: Integer);
var
  NewFolders: TStringList;
begin
  if FShuttingDown or PrefsOpen then Exit;
  { what the settings were, to see what changed (ApplyPrefs moves it on) }
  FPrefsOldDevName := CurrentDeviceName;
  FPrefsOld := AppSettings.Data;
  NewFolders := TStringList.Create;
  try
    if FLibrary <> nil then FLibrary.GetScanFolders(NewFolders);
    { with OK the dialog's settings are in AppSettings.Data; Apply has put
      them there, and to work, while the dialog was open }
    if not ShowPreferences(Self, NewFolders, FLibrary, @PrefsScan, @ApplyPrefs, APage) then Exit;
    ApplyPrefs(NewFolders);
  finally
    NewFolders.Free;
  end;
end;

{ The settings of the Preferences dialog (they are in AppSettings.Data) are
  put to work, compared with what they were when the dialog opened or was
  applied last: OK, and the Apply button while the dialog is open. }
procedure TMainForm.ApplyPrefs(ANewFolders: TStrings);
var
  Old, New: TAppSettingsData;
  OldDevName, NewDevName: string;
  DeviceChanged, Restart, FormatsChanged, FoldersChanged: Boolean;
begin
  if FShuttingDown then Exit;
  Old := FPrefsOld;
  OldDevName := FPrefsOldDevName;
  begin
    AppSettings.SyncOutputDevice;
    New := AppSettings.Data;
    DeviceChanged := (Old.OutputApi <> New.OutputApi) or not SameText(Old.Audio.DeviceID, New.Audio.DeviceID);
    if DeviceChanged then NewDevName := CurrentDeviceName else NewDevName := OldDevName;
    New := AppSettings.Data;
    LogSettingsChanges(Old.Audio, New.Audio, OldDevName, NewDevName);
    Restart := DeviceChanged or PlaybackRestartNeeded(Old.Audio, New.Audio);
    FormatsChanged := (Old.DefaultGroupingMode <> New.DefaultGroupingMode) or
      not SameText(Old.DefaultHeaderFormat, New.DefaultHeaderFormat) or
      not SameText(Old.DefaultTrackFormat, New.DefaultTrackFormat);
    AnimationsOn := New.Animations;
    if FRemoteLoaded and not ErrorBoxesOff then RemoteApply(New.RemoteEnabled, New.RemotePort);
    if Old.GpuPaint <> New.GpuPaint then
    begin
      GpuPaintAllowed := New.GpuPaint;
      RefreshAllForms;
    end;
    { the text size of all windows }
    if Old.UIFontSize <> New.UIFontSize then
    begin
      FontScale := New.UIFontSize / 100;
      RefreshAllForms;
    end;
    { the panes }
    FLib.Tree.TextSize := PaneTextPx(New.LibraryFontSize);
    FLib.TextSizeChanged;
    FLib.Tiles.Grid.TileSize := New.LibraryTileSize;
    FPl.List.TextSize := PaneTextPx(New.PlaylistFontSize);
    FLib.Tree.Accordion := New.AccordionEnabled;
    FPl.List.StickyHeaders := New.StickyHeaders;
    FPl.List.Invalidate;
    { the row height of both panes }
    if Old.CompactRows <> New.CompactRows then
    begin
      if New.CompactRows then RowDensity := ROW_DENSITY_COMPACT else RowDensity := 1.0;
      FLib.Tree.DpiChanged;
      FPl.List.DpiChanged;
    end;
    ApplyMeterKind;
    { the engine }
    UpdateManagerConfig;
    if DeviceChanged then UpdateDeviceButton;
    if Restart and (FPlayback <> nil) and (FPlayback.State <> psStopped) then
    begin
      FPlayback.RestartCurrent;
      FRateShown := False;
    end;
    { the playlist with the new default formats }
    if FormatsChanged and (FPlaylists <> nil) then
    begin
      BeginBusy;
      try
        ShowPlaylist(FShownPl, True);
      finally
        EndBusy;
      end;
    end;
    { the library }
    FoldersChanged := (FLibrary <> nil) and ApplyLibraryFolders(ANewFolders);
    if (not FoldersChanged) and ((Old.ShowLibArtist <> New.ShowLibArtist) or
       (Old.ShowLibComposer <> New.ShowLibComposer) or
       (Old.ShowLibAlbum <> New.ShowLibAlbum) or (Old.ShowLibGenre <> New.ShowLibGenre)) then
      FLib.RefreshLibrary;
    if Old.WatchFolders <> New.WatchFolders then RestartWatcher;
    { with or without the cue sheets: the folders are read again }
    CueFilesEnabled := New.ReadCueFiles;
    if Old.ReadCueFiles <> New.ReadCueFiles then ForgetCueSheets;
    { switched on: the scan that follows also looks into the FLAC files the
      library knows as one track }
    if New.ReadCueFiles and not Old.ReadCueFiles then
    begin
      CueRecheckEmbedded := True;
      AppSettings.Data.CueEmbeddedChecked := False;
    end;
    { another code page for the cue files that are not Unicode: their tracks
      are read again by the scan that follows }
    if Old.CueCodePage <> New.CueCodePage then
    begin
      CueCodePage := New.CueCodePage;
      ForgetCueSheets;
      CueRecheckCodePages := True;
      AppSettings.Data.CueCodePagesChecked := False;
    end;
    if FoldersChanged or (Old.ReadCueFiles <> New.ReadCueFiles) or (Old.CueCodePage <> New.CueCodePage) then
      RequestLibraryScan(False, False);
    SaveWindowSettings;
  end;
  { the next Apply or OK compares with this }
  FPrefsOld := AppSettings.Data;
  FPrefsOldDevName := NewDevName;
end;

{ the help (the Markdown window with the screenshots built in) }
procedure TMainForm.MnHelp(Sender: TObject);
begin
  ShowHelpWindow('');
end;

procedure TMainForm.MnAbout(Sender: TObject);
begin
  { a window of its own with the version of this program file }
  ShowAbout(Self);
end;

procedure TMainForm.MnQuit(Sender: TObject);
begin
  Close;
end;

{ a person of the banner's "+n more" menu (the item's Tag indexes
  FMenuPeople; no caption as state) }
procedure TMainForm.MnOverflowArtist(Sender: TObject);
var
  I: PtrInt;
begin
  I := TAuMenuItem(Sender).Tag;
  if (I >= 0) and (I <= High(FMenuPeople)) then
    ShowArtistInfo(Self, FLibrary, FMenuPeople[I].Name);
end;

{$IFDEF DEBUG}
{ ---- screenshot mode (debug build) ---- }

{ the order of the Tab key in AForm, as tab-check.txt shows it: every control
  the key can reach, with its place in the window, and "<< BACK" where the
  next control lies above the one before or left of it on the same line - the
  places to look at, since a window is read from the top left }
procedure AppendTabCheck(const AFile, AName: string; AForm: TCustomForm);
var
  L: TFPList;
  SL: TStringList;
  I, N: Integer;
  C: TWinControl;
  R, Prev: TRect;
  P, Org: TPoint;
  T, Mark: string;
begin
  SL := TStringList.Create;
  L := TFPList.Create;
  try
    if FileExists(AFile) then SL.LoadFromFile(AFile);
    SL.Add('== ' + AName + ' (' + AForm.Caption + ')');
    AForm.GetTabOrderList(L);
    Org := AForm.ClientOrigin;
    N := 0;
    Prev := Rect(0, 0, 0, 0);
    for I := 0 to L.Count - 1 do
    try
      C := TWinControl(L[I]);
      if not (C.TabStop and C.CanFocus) then Continue;
      P := C.ClientOrigin;
      R := Bounds(P.X - Org.X, P.Y - Org.Y, C.Width, C.Height);
      Mark := '';
      if N > 0 then
        if R.Bottom <= Prev.Top + 2 then Mark := '  << BACK (up)'
        else if (R.Top < Prev.Bottom - 2) and (R.Bottom > Prev.Top + 2) and (R.Right <= Prev.Left + 2) then
          Mark := '  << BACK (left)';
      SetLength(T, 256);
      SetLength(T, C.GetTextBuf(PChar(T), 256));
      if T = '' then T := C.Hint;
      Inc(N);
      SL.Add(Format('%3d  %-18s %5d,%-5d %5d x %-5d %s%s',
        [N, C.ClassName, R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top, Copy(T, 1, 50), Mark]));
      Prev := R;
    except
      on E: Exception do
        SL.Add(Format('     %s: %s: %s', [TObject(L[I]).ClassName, E.ClassName, E.Message]));
    end;
    SL.SaveToFile(AFile);
  finally
    L.Free;
    SL.Free;
  end;
end;

{ renders the client area of the window into a PNG file: every control
  paints itself into one bitmap (RenderTo), so the capture does not depend
  on the window being composited on screen }
{ Also writes down where the parts of the main window are in that picture
  (anchors.txt in the shot folder: shot|place|x|y, the middle of the place in
  1/10000 of the picture, then its width and height). The help puts its numbered markers there, so they
  stay right when the layout changes. A new place: one line here, then its
  name can be used in the help text. }
procedure TMainForm.CaptureWindow(const AName: string);
var
  SL: TStringList;
  Org: TPoint;

  procedure Put(const APlace: string; const AScreen: TRect);
  begin
    if (ClientWidth <= 0) or (ClientHeight <= 0) or (AScreen.Right <= AScreen.Left) then Exit;
    SL.Add(Format('%s|%s|%d|%d|%d|%d', [AName, APlace,
      EnsureRange(Round(((AScreen.Left + AScreen.Right) / 2 - Org.X) * 10000 / ClientWidth), 0, 10000),
      EnsureRange(Round(((AScreen.Top + AScreen.Bottom) / 2 - Org.Y) * 10000 / ClientHeight), 0, 10000),
      EnsureRange(Round((AScreen.Right - AScreen.Left) * 10000 / ClientWidth), 0, 10000),
      EnsureRange(Round((AScreen.Bottom - AScreen.Top) * 10000 / ClientHeight), 0, 10000)]));
  end;

  { the part of the control from AX0 .. AX1 and AY0 .. AY1 of its size (a
    marker in the middle of the banner or of the transport bar would sit on
    the text or on the Play button: a free part of them is named) }
  procedure PutPart(const APlace: string; C: TControl; AX0, AX1, AY0, AY1: Single);
  var
    P: TPoint;
  begin
    if (C = nil) or not C.IsVisible then Exit;
    P := C.ClientToScreen(Point(0, 0));
    Put(APlace, Rect(P.X + Round(C.Width * AX0), P.Y + Round(C.Height * AY0),
      P.X + Round(C.Width * AX1), P.Y + Round(C.Height * AY1)));
  end;

  procedure PutControl(const APlace: string; C: TControl);
  begin
    PutPart(APlace, C, 0, 1, 0, 1);
  end;

begin
  SaveImage(FShotDir + AName + '.png');
  SL := TStringList.Create;
  try
    if FileExists(FShotDir + 'anchors.txt') then SL.LoadFromFile(FShotDir + 'anchors.txt');
    Org := ClientToScreen(Point(0, 0));
    Put('mainmenu', TitleBar.ButtonScreenRect(0));
    Put('preferences', TitleBar.ButtonScreenRect(3));
    PutPart('banner', FBanner, 0.45, 0.65, 0.05, 0.5);
    PutControl('meter', FBanner.Meter);
    PutControl('search', FLib.Search);
    PutControl('libview', FLib.BtnTiles);
    PutControl('tree', FLib.Tree);
    PutControl('selector', FPl.BtnPlaylist);
    PutControl('sortdir', FPl.BtnSortDir);
    PutControl('sort', FPl.BtnSort);
    PutControl('view', FPl.BtnView);
    PutControl('manager', FPl.BtnEdit);
    PutControl('playlist', FPl.List);
    PutPart('transport', FTransport, 0.1, 0.3, 0.35, 1);
    SL.SaveToFile(FShotDir + 'anchors.txt');
  finally
    SL.Free;
  end;
end;

procedure TMainForm.ShotTick(Sender: TObject);

  { --add-folder with the demo library (--make-demo-library): the playlist
    from it, with a few ratings (the stats of the run folder) }
  procedure LibraryPlaylist;
  var
    L: TTrackList;
    Idx: TIntArray;
    I: Integer;
  begin
    if not FDebugScan then Exit;
    L := TTrackList.Create;
    try
      { --shot-playlist-artist=<name>: the playlist of another artist of the
        library }
      if Application.HasOption('shot-playlist-artist') then
        FLibrary.GetTracksByArtist(Application.GetOptionValue('shot-playlist-artist'), L)
      else
        FLibrary.GetTracksByArtist('The Example Quartet', L);
      if L.Count = 0 then Exit;
      FPl.AddTracks(L);
    finally
      L.Free;
    end;
    SetLength(Idx, 1);
    for I := 0 to FPl.EntryCount - 1 do
      if I mod 3 <> 2 then
      begin
        Idx[0] := I;
        FPl.RateEntries(Idx, 5 - I mod 4);
      end;
  end;

  { the banner as if the first playlist track played (the demo library's
    cover), else made-up names }
  procedure DemoBanner;
  var
    E: TPlEntry;
    B: TGfxBitmap;
    Gi, Gc, Gt, I: Integer;

    { the band, and two made-up members with their roles }
    procedure DemoPeople(const AArtist: string);
    var
      P: TPersonArray;
    begin
      P := nil;
      AddPeople(P, AArtist, False);
      AddPeople(P, 'Jonas Marlow (piano); Ida Feld (double bass)', True);
      AddPeople(P, 'Jonas Marlow', False, ROLE_COMPOSER);
      FBanner.SetPeople(P);
    end;

  begin
    FBanner.Playing := True;
    if FDebugScan and (FPl.EntryCount > 0) and not FPl.IsDemo then
    begin
      E := FPl.Entry(0);
      FBanner.Title := E.Title;
      FBanner.Album := E.Album;
      FBanner.Genre := E.Genre;
      DemoPeople(E.Artist);
      FBanner.Resolution := Format('%d bit / %s', [E.BitDepth, FormatRateKHz(E.SampleRate)]);
      FBanner.RateText := 'Bit-Perfect: ' + FormatRateKHz(E.SampleRate);
      FPl.GroupInfo(0, Gi, Gc, Gt);
      FBanner.Meta := Format('Track %d of %d  •  1:24 / %s', [Gi, Gc, FormatDuration(Gt)]);
      FBanner.HasBooklet := FileExists(LongPath(ExtractFilePath(E.FilePath) + E.Album + ' - Booklet.pdf'));
      B := nil;
      if FileExists(LongPath(ExtractFilePath(E.FilePath) + 'folder.jpg')) then
        B := ImageFromFile(ExtractFilePath(E.FilePath) + 'folder.jpg', 640);
      FBanner.SetCover(B);
      if B <> nil then
      begin
        FBanner.AmbientColor := CoverAmbientColor(B);
        DisposeBitmap(B);
      end;
    end
    else
    begin
      FBanner.Title := 'Morning Over the Bridge';
      FBanner.Album := 'First Light';
      FBanner.Genre := 'Jazz';
      DemoPeople('The Example Quartet');
      FBanner.Resolution := '16 bit / 44.1 kHz';
      FBanner.RateText := 'Bit-Perfect: 44.1 kHz';
      FBanner.Meta := 'Track 1 of 8  •  1:24 / 47:18';
      FBanner.HasBooklet := True;
    end;
    FBanner.Codec := 'FLAC';
    FBanner.Channels := 'Stereo';
    FBanner.Badge := bbBitPerfect;
    FBanner.Meter.Active := True;
    { (about -16 / -18 dBFS: up to the amber; the meter rises 35 % of the
      way per read, so it reads a while) }
    for I := 1 to 30 do FBanner.Meter.SetLevels(0.16, 0.12);
    { --shot-spectrum: the spectrum in the meter's place, made-up bands }
    if Application.HasOption('shot-spectrum') then
    begin
      FBanner.ShowSpectrum := True;
      FBanner.Changed;
      ShowDemoSpectrum(FBanner.Spectrum, 1.3);
    end;
    FBanner.Changed;
  end;

  { the position bar and its two times as the banner says: 1:24 into the
    first track (they stayed at 00:00 under a banner that said 1:24) }
  procedure DemoPosition;
  const
    AT_SEC = 84;
  var
    Total: string;
    Sec, C: Integer;
  begin
    Total := '5:12';
    if FDebugScan and (FPl.EntryCount > 0) and not FPl.IsDemo and (FPl.Entry(0).DurationStr <> '') then
      Total := FPl.Entry(0).DurationStr;
    { m:ss (the demo library has no track of an hour) }
    C := Pos(':', Total);
    Sec := StrToIntDef(Copy(Total, 1, C - 1), 0) * 60 + StrToIntDef(Copy(Total, C + 1, 2), 0);
    if Sec <= AT_SEC then Sec := 312;
    FTransport.Seek.Enabled := True;
    ShowDemoWave;
    FTransport.Seek.Position := AT_SEC / Sec;
    FTransport.LblPos.Caption := FormatDuration(AT_SEC);
    FTransport.LblTotal.Caption := Total;
  end;
const
  SHOT_FIRST_DIALOG = 24;    // the step of the first dialog (an even number)
var
  N: TAuTreeNode;
  ShotNodes: TAuTreeNodeArray;
  I, J, K: Integer;
begin
  { --add-folder: the scan first (at most about a minute) }
  if FDebugScan and (FShotStep = 0) and (FShotWait < 90) and
     ((not FStartupScanDone) or FLibrary.IsScanning) then
  begin
    Inc(FShotWait);
    Exit;
  end;
  case FShotStep of
    0: begin
         SetTheme(tmDark, AccentIndex);
         { the help shows no device of this computer, and a window of the
           same size on every screen }
         FTransport.SetDeviceName('USB Audio DAC');
         WindowState := wsNormal;
         SetBounds(Left, Top, S(1320), S(820));
         LibraryPlaylist;
         DemoBanner;
       end;
    1: CaptureWindow('01-dark-main');
    2: begin
         FTransport.SetPlaying(True);
         { the banner shows the first track: it is the one marked in the playlist }
         if FPl.EntryCount > 0 then FPl.PlayingEntry := 0;
         FPl.List.SelectOnly(3);
         DemoPosition;
         { --shot-flat: the playlist as a flat list with its columns }
         if Application.HasOption('shot-flat') then
         begin
           FPl.SetView(gmFlat, '', '', '', False);
           FPl.Rebuild;
           FPl.SortByColumn(pcArtist);
         end;
         { --shot-scroll=<px>: the playlist scrolled down (a pinned header) }
         if Application.HasOption('shot-scroll') then
           FPl.List.ScrollTo(S(StrToIntDef(Application.GetOptionValue('shot-scroll'), 0)));
         { --shot-tiles=<size>: the library pane as tiles of that size
           (0 = the list); --shot-lib-width=<px>: the pane that wide }
         if Application.HasOption('shot-lib-width') then
         begin
           FLibWanted := StrToIntDef(Application.GetOptionValue('shot-lib-width'), 300);
           FLib.Width := S(FLibWanted);
         end;
         { --shot-lib-open=<group>: that group of the tree and its first
           entry opened (Composers: the group switched on first) }
         if Application.HasOption('shot-lib-open') then
         begin
           if SameText(Application.GetOptionValue('shot-lib-open'), NODE_COMPOSERS) then
           begin
             AppSettings.Data.ShowLibComposer := True;
             FLib.RefreshLibrary;
           end;
           for I := 0 to FLib.Tree.RootCount - 1 do
             if SameText(FLib.Tree.Roots(I).Caption, Application.GetOptionValue('shot-lib-open')) then
             begin
               N := FLib.Tree.Roots(I);
               N.Expanded := True;
               if N.Count > 0 then N[0].Expanded := True;
               if N.Count > 1 then N[1].Expanded := True;
             end;
         end;
         { --shot-search=<text>: the library pane with that search;
           --shot-tile-sort=<n>: the tiles in that order }
         if Application.HasOption('shot-tile-sort') then
           FLib.Tiles.Sort := TTileSort(EnsureRange(StrToIntDef(Application.GetOptionValue('shot-tile-sort'), 0),
             Ord(Low(TTileSort)), Ord(High(TTileSort))));
         if Application.HasOption('shot-search') then
         begin
           FLib.Search.Text := Application.GetOptionValue('shot-search');
           FLib.PerformSearch;
         end;
         { --shot-menu: the playlist's View menu as a picture, the pointer on
           its last line }
         if Application.HasOption('shot-menu') then
         begin
           if ShownPlaylist <> nil then BuildViewMenu(ShownPlaylist)
           else
           begin
             { the demo has no stored playlist: the lines that need none }
             FViewMenu.Free;
             FViewMenu := TAuMenu.Create;
             FViewMenu.Add('Work headings', nil).Checked := True;
             FViewMenu.AddSeparator;
             AddSizeLine(FViewMenu, True);
           end;
           FViewMenu.SaveImage(FShotDir + 'menu-view.png', FViewMenu.Count - 1);
         end;
         { --shot-tone-menu: the menu of the Tone Control button as a picture }
         if Application.HasOption('shot-tone-menu') then
         begin
           FreeAndNil(FToneMenu);
           FToneMenu := TAuMenu.Create;
           FillSoundMenu(FToneMenu, True);
           FToneMenu.SaveImage(FShotDir + 'menu-tone.png', -1);
         end;
         if Application.HasOption('shot-tiles') then
         begin
           { --shot-tiles-node: the tiles of a folder two levels down (a path
             above the tiles) }
           if Application.HasOption('shot-tiles-node') and (FLib.Tree.RootCount > 0) then
           begin
             N := FLib.Tree.Roots(0);
             N.Expanded := True;
             if N.Count > 0 then
             begin
               N := N[0];
               N.Expanded := True;
               if N.Count > 0 then N := N[0];
             end;
             FLib.Tree.SelectNode(N);
           end;
           FLib.Tiles.Grid.TileSize := StrToIntDef(Application.GetOptionValue('shot-tiles'), 2);
           FLib.SetTileMode(True, False);
           { a selected tile, which shows its two buttons }
           if Application.HasOption('shot-tile-select') then
             FLib.Tiles.Grid.SelectOnly(StrToIntDef(Application.GetOptionValue('shot-tile-select'), 0));
           { the Tab order above the tiles, to compare with the left edges }
           with TStringList.Create do
           try
             Add(FLib.TopTabOrder);
             SaveToFile(FShotDir + 'tab-order.txt');
           finally
             Free;
           end;
         end;
       end;
    3: begin
         { the status line as it is while a track plays }
         UpdatePlaylistStatus;
         FStatus.EngineText := 'CPU: 2.1%';
         if Application.HasOption('shot-status-warn') then FStatus.WarnText := 'Sound interrupted (2 times)';
         CaptureWindow('02-dark-playing');
         AppendTabCheck(FShotDir + 'tab-check.txt', 'main window', Self);
       end;
    4: SetTheme(tmLight, AccentIndex);
    5: CaptureWindow('03-light-playing');
    6: begin FBanner.Height := S(110); end;
    7: CaptureWindow('04-light-small-banner');
    8: begin SetTheme(tmDark, 2); FBanner.Height := S(200); end;
    9: CaptureWindow('05-dark-accent');
    10: begin SetTheme(tmDark, 0); FBanner.Height := S(BannerMinHeight); end;
    11: CaptureWindow('06-dark-min-banner');
    12: FBanner.Height := S(BannerMinHeight + 20);
    13: CaptureWindow('07-dark-min-banner-meter');
    14: begin
          { the library: Folders and the first library folder open }
          FBanner.Height := S(200);
          if FLib.Tree.RootCount > 0 then
          begin
            N := FLib.Tree.Roots(0);
            N.Expanded := True;
            if N.Count > 0 then N[0].Expanded := True;
          end;
        end;
    15: CaptureWindow('08-library');
    16: begin
          { a word of the demo library: a track, an album, a compilation track }
          FLib.Search.Text := 'harbour';
          FLib.PerformSearch;
        end;
    17: CaptureWindow('09-library-search');
    18: begin
          { the first library folder sent to the playlist (nothing is played):
            the album headers with the covers of the library scan }
          FLib.ClearSearch;
          if FLib.Tree.RootCount > 0 then FLib.Tree.Roots(0).Expanded := True;
          if (FLib.Tree.RootCount > 0) and (FLib.Tree.Roots(0).Count > 0) then
          begin
            SetLength(ShotNodes, 1);
            ShotNodes[0] := FLib.Tree.Roots(0)[0];
            LibAdd(ShotNodes, True);
          end;
        end;
    19: CaptureWindow('10-library-playlist');
    20: begin
          { the library pane as album tiles (all albums of the library) }
          FLib.Tiles.Grid.TileSize := TILE_SIZE_DEFAULT;
          FLib.SetTileMode(True, False);
        end;
    21: CaptureWindow('11-library-tiles');
    22: begin
          FLib.SetTileMode(False, False);
          FLib.Tiles.Grid.TileSize := AppSettings.Data.LibraryTileSize;
          { the playlist at the first album with works (the classical album
            of the demo library), its header at the top }
          FShotWorks := False;
          for I := 0 to FPl.EntryCount - 1 do
            if FPl.WorkOfEntry(I, J, K) then
            begin
              J := FPl.RowOfEntry(J) - 1;        // (the album's header, when the work begins the album)
              if J >= 0 then
              begin
                FPl.List.ScrollTo(FPl.List.RowRect(J).Top + FPl.List.ScrollOffset - S(4));
                FShotWorks := True;
              end;
              Break;
            end;
        end;
    23: if FShotWorks then
        begin
          CaptureWindow('12-playlist-works');
          FPl.List.ScrollTo(0);
        end;
  else
    { the dialogs: shown (not modal), captured, freed }
    if (FShotStep - SHOT_FIRST_DIALOG) mod 2 = 0 then
    begin
      FShotForm := ShotDialog((FShotStep - SHOT_FIRST_DIALOG) div 2, FShotName);
      if FShotForm = nil then
      begin
        FShotTimer.Enabled := False;
        Close;
      end
      else
        FShotForm.Show;
    end
    else
    begin
      FShotForm.SaveImage(FShotDir + FShotName + '.png');
      AppendTabCheck(FShotDir + 'tab-check.txt', FShotName, FShotForm);
      if FShotName = '24-prefs-0' then
        with TStringList.Create do
        try
          Text := PrefsPageFit(FShotForm);
          SaveToFile(FShotDir + 'prefs-fit.txt');
        finally
          Free;
        end;
      { a remembered size must bring the window back as it was: made at
        1000 x 612 (the default), it must remember 1000 x 612 }
      if FShotName = '35-properties' then
        with TStringList.Create do
        try
          FShotForm.SizeToRemember(I, J);
          Add(Format('Properties made at 1000 x 612, remembers %d x %d', [I, J]));
          SaveToFile(FShotDir + 'size-check.txt');
        finally
          Free;
        end;
      FreeAndNil(FShotForm);
    end;
  end;
  Inc(FShotStep);
end;

{ the dialogs of the screenshots, in turn; nil when all are done }
function TMainForm.ShotDialog(AIndex: Integer; out AName: string): TAuForm;
var
  SL: TStringList;
  I: Integer;
  P: PStoredPlaylist;
  Data: TList;
  ShotNodes: TAuTreeNodeArray;
  Folders: TStringList;
  Meta: TAudioMetadata;
  Tone: TAuToneForm;
  Ts: TToneState;
  Tp: TTonePresets;
  Eq: TEqProfile;
  Dir, Tab: string;
  WasOn: Boolean;
  CheckList: TTrackList;
  BoxesA, BoxesB: TFormatBoxes;
  Ni: TNowInfo;
  Fs: TFullScreenForm;
  View: TNowForm;
begin
  Result := nil;
  AName := '';
  case AIndex of
    0: begin
         SetTheme(tmDark, 0);
         AName := '20-dialog-message';
         Result := CreateMessageForm('Do you want to delete the playlist "Evening"?' + LineEnding +
           'The music files are not deleted.', amQuestion, abYesNo, 'Delete playlist');
       end;
    1: begin
         SetTheme(tmLight, 0);
         AName := '21-dialog-message-light';
         Result := CreateMessageForm('The library folders were changed. Aulumic scans them now.',
           amInfo, abOK, 'Library folders');
       end;
    2: begin
         SetTheme(tmDark, 0);
         { made-up lines: the log of this run names this computer's devices
           and folders }
         AppLog.Clear;
         AddLog(APP_TITLE + ' 1.0.0.0 started', True);
         AddLog('[Settings] Output: WASAPI exclusive  ·  Speakers (USB Audio DAC)  ·  buffer 200 ms');
         AddLog('[Library] 48 tracks in 6 albums loaded (0.02 s)');
         AddLog('[Library] Watching 1 library folder for changes');
         AddLog('Opening track: 01 - Morning Over the Bridge.flac');
         AddLog('Output to DAC: 44.1 kHz / 16 bit in a 24 bit frame (bit-perfect)');
         AddWarning('[Library] M:\Archive is not available (the drive is not connected); its tracks are kept');
         AddLog('[Playback] 07 - Lamplighter.flac could not be opened: the file is in use by another program',
           False, True);
         AName := '22-log';
         Result := ShowLogWindow(Self);
       end;
    3: begin
         { a queue of its own: the first tracks of the playlist }
         AName := '23-debug-queue';
         SL := TStringList.Create;
         try
           for I := 0 to Math.Min(FPl.EntryCount, 14) - 1 do
             SL.Add(FPl.Entry(I).FilePath);
           Result := CreateDebugQueueDemo(Self, SL, 'Evening listening', @LibLookup);
         finally
           SL.Free;
         end;
       end;
    4..11, 28..32, 35, 43, 47, 49:
      begin
        { Preferences. The twelve pages with their first tab,
          24-prefs-<page>; 11: the Output page in the light theme; 31, 32,
          43, 49: a page with another tab shown, 24-prefs-<page>-<tab>.
          prefs-fit.txt: the height each page and each tab needs. }
        if AIndex = 11 then SetTheme(tmLight, 0) else SetTheme(tmDark, 0);
        SL := TStringList.Create;
        WasOn := AppSettings.Data.Audio.ResamplePCM;
        Tab := '';
        try
          if FLibrary <> nil then FLibrary.GetScanFolders(SL);
          case AIndex of
            11: begin I := PREFS_OUTPUT; AName := '31-prefs-light'; end;
            4: I := PREFS_LIBRARY;
            5: I := PREFS_APPEARANCE;
            6: I := PREFS_PLAYLISTS;
            7: I := PREFS_OUTPUT;
            8: I := PREFS_DSD;
            9: I := PREFS_RESAMPLER;
            10: I := PREFS_VOLUME;
            28: I := PREFS_SYSTEM;
            29: I := PREFS_NETWORK;
            30: I := PREFS_MAINWINDOW;
            31: begin I := PREFS_RESAMPLER; Tab := TAB_FILTER; end;
            32: begin I := PREFS_SYSTEM; Tab := TAB_THREAD; end;
            43: begin I := PREFS_LIBRARY; Tab := TAB_CUE; end;
            47: I := PREFS_REMOTE;
            49: begin I := PREFS_APPEARANCE; Tab := TAB_PANETEXT; end;
          else
            I := PREFS_SHORTCUTS;
          end;
          if AIndex <> 11 then
          begin
            if Tab <> '' then AName := Format('24-prefs-%d-%s', [I, Tab])
            else AName := Format('24-prefs-%d', [I]);
          end;
          { the resampler page as it is used: resampling on (the default is
            off); put back at once, the screenshots leave no settings }
          if I = PREFS_RESAMPLER then AppSettings.Data.Audio.ResamplePCM := True;
          Result := CreatePrefsForm(Self, SL, I, Tab);
        finally
          AppSettings.Data.Audio.ResamplePCM := WasOn;
          SL.Free;
        end;
      end;
    12: begin
          { the Playlist Manager with a few playlists (a store in the shots folder) }
          SetTheme(tmDark, 0);
          if FShotStore = nil then
          begin
            ForceDirectories(FShotDir + 'store');
            FShotStore := TPlaylistStore.Create(FShotDir + 'store\' + FILE_PLAYLISTS, LBL_DEFAULT_PLAYLIST);
            FShotStore.Load;
            { (a folder used before already has them) }
            if FShotStore.Find('Evening') = nil then FShotStore.Add('Evening', pkNormal);
            if FShotStore.Find('Road Trip') = nil then FShotStore.Add('Road Trip', pkNormal);
            P := FShotStore.Find('Top Rated');
            if P = nil then P := FShotStore.Add('Top Rated', pkAuto);
            if P <> nil then P^.Query := '%rating% >= 4';
            P := FShotStore.Find('Recently Added');
            if P = nil then P := FShotStore.Add('Recently Added', pkAuto);
            if P <> nil then P^.Query := '%added% IN LAST 30d';
          end;
          AName := '32-playlist-manager';
          Result := CreatePlaylistManagerForm(Self, FShotStore, 'Evening');
        end;
    13: begin
          AName := '33-playlist-editor';
          Result := CreatePlaylistEditorForm(Self, 'Evening', -1, '[%first_albumartist% • ][%year% • ]%album%', '',
            '', False, True);
        end;
    14: begin
          AName := '34-autoplaylist-editor';
          Result := CreatePlaylistEditorForm(Self, 'Late Night Jazz', 0, '', '',
            '%genre% IS Jazz OR Blues;%year% >= 1955', True, True);
        end;
    15, 16, 33, 34:
      begin
        { Properties: the tracks of the first library folder (--add-folder),
          the Tags tab, then the Inspector; 33 / 34: the Tags tab small (as
          1920 x 1080 at 175 % leaves: the page scrolls) and large (the
          Comment grows) - not in the help }
        SetTheme(tmDark, 0);
        SL := TStringList.Create;
        Data := TList.Create;
        try
          if (FLibrary <> nil) and (FLib.Tree.RootCount > 0) and (FLib.Tree.Roots(0).Count > 0) then
          begin
            SetLength(ShotNodes, 1);
            ShotNodes[0] := FLib.Tree.Roots(0)[0];
            LibraryPaths(ShotNodes, SL);
          end;
          { six files for the Tags tab, one for the Inspector (its details) }
          if AIndex = 16 then I := 1 else I := 6;
          while SL.Count > I do SL.Delete(SL.Count - 1);
          for I := 0 to SL.Count - 1 do Data.Add(ReadTagRecord(SL[I]));
          case AIndex of
            15: AName := '35-properties';
            16: AName := '36-properties-inspector';
            33: AName := '35-properties-small';
          else
            AName := '35-properties-large';
          end;
          if Data.Count > 0 then Result := CreatePropertiesForm(Self, Data, FLibrary)
          else Result := nil;
          if (Result <> nil) and (AIndex = 16) then SelectPropertiesTab(Result, 1);
          if (Result <> nil) and (AIndex = 33) then
          begin
            Result.ClientWidth := S(920);
            Result.ClientHeight := S(520);
          end;
          if (Result <> nil) and (AIndex = 34) then
          begin
            Result.ClientWidth := S(1400);
            Result.ClientHeight := S(900);
          end;
        finally
          DisposeTagData(Data);
          SL.Free;
        end;
        if Result = nil then
        begin
          { no library (screenshots without --add-folder): the next dialog }
          Result := ShotDialog(AIndex + 1, AName);
        end;
      end;
    17, 18:
      begin
        { the ReplayGain scanner: scanning, then its results }
        SetTheme(tmDark, 0);
        if AIndex = 17 then AName := '37-replaygain-scan' else AName := '38-replaygain-results';
        Result := CreateReplayGainDemo(Self, AIndex = 18);
      end;
    19, 20:
      begin
        { the Virtual Folder editor, then the cover viewer: the album folders
          and the first track of the first library folder (--add-folder) }
        SL := TStringList.Create;
        try
          if (FLibrary <> nil) and (FLib.Tree.RootCount > 0) and (FLib.Tree.Roots(0).Count > 0) then
          begin
            SetLength(ShotNodes, 1);
            ShotNodes[0] := FLib.Tree.Roots(0)[0];
            LibraryPaths(ShotNodes, SL);
          end;
          if AIndex = 19 then
          begin
            Folders := TStringList.Create;
            try
              Folders.Sorted := True;
              Folders.Duplicates := dupIgnore;
              for I := 0 to SL.Count - 1 do Folders.Add(ExtractFileDir(SL[I]));
              if Folders.Count = 0 then
              begin
                Folders.Add('D:\Music\Example Quartet\First Light');
                Folders.Add('D:\Music\Example Quartet\Night Train');
              end;
              Folders.Sorted := False;
              AName := '39-virtual-folder';
              { in the library folder (its name is in the title) }
              if FDebugScan then Dir := ExpandFileName(Application.GetOptionValue('add-folder'))
              else Dir := FShotDir;
              Result := CreateVirtualFolderForm(Self, Dir, 'Late Night Favourites', Folders, False, FLibrary);
            finally
              Folders.Free;
            end;
          end
          else
          begin
            AName := '40-cover-viewer';
            if SL.Count > 0 then
            begin
              Meta := ReadTrackMetadata(SL[0], True);
              Result := CreateCoverViewer(Self, Meta, SL[0]);
            end
            else
            begin
              Meta := Default(TAudioMetadata);
              Meta.Album := 'First Light';
              Meta.AlbumArtist := 'The Example Quartet';
              Meta.SampleRate := 96000;
              Meta.BitDepth := 24;
              Meta.DurationStr := '6:12';
              Result := CreateCoverViewer(Self, Meta, '');
            end;
          end;
        finally
          SL.Free;
        end;
      end;
    21, 22:
      begin
        { Artist Info: reading, then editing in the light theme (a made-up
          artist; nothing is fetched) }
        if AIndex = 22 then SetTheme(tmLight, 0) else SetTheme(tmDark, 0);
        AName := Format('%d-artist-info', [AIndex + 20]);
        Result := CreateArtistInfoDemo(Self, 'The Example Quartet',
          'The Example Quartet is a made-up band for the screenshots of the help. ' +
          'It was founded in a rehearsal room that never existed and has recorded ' +
          'three albums of quiet, warm chamber jazz.' + LineEnding + LineEnding +
          'The biography of a real artist comes from Last.fm or Wikipedia and is saved next to ' +
          'the program, so it is shown at once the next time. Press F2 to edit it; ' +
          'an edited text and a chosen picture are kept when the information is refreshed.',
          SafeFormat(FMT_ARTIST_LIB_STATS, [3, 34]), AIndex = 22);
      end;
    23: begin
          { the cover viewer the way a click on a playlist header opens it
            (the playlist of step 18; skipped without a library) }
          SetTheme(tmDark, 0);
          AName := '43-cover-viewer-playlist';
          if (FPl.EntryCount > 0) and not FPl.IsDemo then
          begin
            FCoverEntry := FPl.Entry(0);
            ShowGroupCover(0);
            Result := CurrentCoverViewer;
          end;
          if Result = nil then Result := ShotDialog(AIndex + 1, AName);
        end;
    24: begin
          { the signal path popup with every stage active (a made-up stream) }
          SetTheme(tmDark, 0);
          AName := '44-signal-path';
          Result := CreateSignalPathDemo(Self);
        end;
    25: begin
          { the booklet viewer with the demo library's booklet (pages 2-3 as a
            spread); skipped without one }
          AName := '45-booklet';
          SL := TStringList.Create;
          try
            if FDebugScan then
            begin
              { --add-folder is the Demo Music folder or the folder above it }
              FindBooklets(ExpandFileName(Application.GetOptionValue('add-folder')) +
                '\The Example Quartet\2019 - First Light', SL);
              if SL.Count = 0 then
                FindBooklets(ExpandFileName(Application.GetOptionValue('add-folder')) +
                  '\Demo Music\The Example Quartet\2019 - First Light', SL);
            end;
            if SL.Count > 0 then
            begin
              ShowBooklet(SL, 0, 1);
              if BookletWindow is TAuForm then Result := TAuForm(BookletWindow);
            end;
          finally
            SL.Free;
          end;
          if Result = nil then Result := ShotDialog(AIndex + 1, AName);
        end;
    26: begin
          { the Tone Control window with a gentle setting }
          AName := '46-tone-control';
          Tone := TAuToneForm.CreateTone(Self);
          Ts := Default(TToneState);
          Ts.DirectMode := False;
          Ts.BassDB := 30;
          Ts.LowMidDB := -20;
          Ts.MidDB := 0;
          Ts.HighMidDB := 15;
          Ts.TrebleDB := -15;
          Ts.BassHz := 120;
          Ts.LowMidHz := 400;
          Ts.MidHz := 1000;
          Ts.HighMidHz := 4000;
          Ts.TrebleHz := 10000;
          Ts.LowMidWidth := TONE_WIDTH_NARROW;
          SetLength(Tp, 2);
          Tp[0] := TonePresetOf('Late night', Ts);
          Ts.BassDB := 40;
          Tp[1] := TonePresetOf('Headphones', Ts);
          Tone.SetPresets(Tp);
          Tone.SetDeviceName('USB DAC (WASAPI)');
          Ts.BassDB := 30;
          Tone.SetValues(Ts);
          Tone.SetHeadroom(-1.4);
          Result := Tone;
        end;
    27: begin
          { the help window at the signal path (not used in the help itself) }
          AName := '47-help';
          { (--shot-help-topic=<heading>: the help at another topic) }
          if Application.HasOption('shot-help-topic') then
            Result := CreateHelpForm(Self, Application.GetOptionValue('shot-help-topic'))
          else
            Result := CreateHelpForm(Self, 'Signal Path');
        end;
    36: begin
          { the About window (no folder of this PC) }
          AName := '48-about';
          { (--shot-about-licences: on its Licences tab) }
          if Application.HasOption('shot-about-licences') then
            Result := CreateAboutForm(Self, True, ABOUT_TAB_LICENCES)
          else
            Result := CreateAboutForm(Self, True);
        end;
    37: begin
          { Tag consistency, for the whole library of the shot }
          AName := '49-tag-consistency';
          CheckList := TTrackList.Create;
          try
            if FLibrary <> nil then FLibrary.GetAllTracks(CheckList);
            Result := CreateLibraryCheckForm(Self, 'The whole library', CheckList);
          finally
            CheckList.Free;
          end;
        end;
    38: begin
          { the formats of one playlist (View > ... > Choose fields) }
          AName := '50-playlist-formats';
          Result := CreateFormatsForm(Self, 'Evening', '[%composer% • ]%album%[ • %year%]', '',
            AppSettings.Data.DefaultHeaderFormat, AppSettings.Data.DefaultTrackFormat, True, True,
            BoxesA, BoxesB);
        end;
    39: begin
          { the New version box (a made-up number) }
          AName := '51-update-prompt';
          Result := CreateUpdatePromptForm(Self, '1.2.0.25');
        end;
    40: begin
          { the folder dialog (a made-up folder) }
          AName := '52-folder-picker';
          Result := CreateFolderPickerDemo('Add a library folder');
        end;
    41, 42:
      begin
        { the full screen view (as a 1280 x 720 screen shows it) and the mini
          player, with the first track of the playlist or a made-up one }
        SetTheme(tmDark, 0);
        Ni := Default(TNowInfo);
        Ni.HasTrack := True;
        Ni.Title := 'Morning Over the Bridge';
        Ni.Artist := 'The Example Quartet';
        Ni.Album := 'First Light';
        Ni.NextText := 'The Example Quartet - Second Street';
        if (FPl.EntryCount > 1) and not FPl.IsDemo then
        begin
          Meta := ReadTrackMetadata(FPl.Entry(0).FilePath, True);
          if Meta.Title <> '' then Ni.Title := Meta.Title;
          if Meta.Artist <> '' then Ni.Artist := Meta.Artist;
          if Meta.Album <> '' then Ni.Album := Meta.Album;
          Ni.Cover := Meta.CoverData;
          Ni.NextText := QueueTrackText(FPl.Entry(1).FilePath, @LibLookup);
        end;
        Ni.Source := 'FLAC  •  16 bit / 44.1 kHz';
        if AIndex = 41 then
        begin
          AName := '53-full-screen';
          Fs := TFullScreenForm.CreateView(Self);
          Fs.KeepControls;
          Fs.ShowInTaskBar := stDefault;
          Fs.SetBounds(Left, Top, S(1280), S(720));
          Fs.Meter.Active := True;
          for I := 1 to 30 do Fs.Meter.SetLevels(0.16, 0.12);
          Fs.CoverBackdrop := True;
          if Application.HasOption('shot-spectrum') then
          begin
            Fs.ShowSpectrum := True;
            ShowDemoSpectrum(Fs.Spectrum, 1.3);
          end;
          View := Fs;
        end
        else
        begin
          AName := '54-mini-player';
          View := TMiniPlayerForm.CreateView(Self);
          View.FormStyle := fsNormal;
          View.ShowInTaskBar := stDefault;
          View.SetBounds(Left + S(40), Top + S(40), View.Width, View.Height);
        end;
        View.SetInfo(Ni);
        View.SetPlaying(True);
        ShowDemoWave;
        View.Seek.Wave := FDemoWave;
        View.SetPosition(84 / 372, '1:24', '6:12', True);
        Result := View;
      end;
    44: begin
          { the message at closing when saves have failed (made-up folders;
            all four at once, the tallest it gets) }
          AName := '55-not-saved';
          Result := CreateTwoButtonMessage(TITLE_NOT_SAVED, SafeFormat(FMT_MSG_NOT_SAVED, [
            SafeFormat(FMT_MSG_NOT_SAVED_ITEM, [SAVE_WHAT_LIBRARY,
              'D:\Programs\Aulumic\Data\Library\library.adb', OSErrorText(112)]) +
            SafeFormat(FMT_MSG_NOT_SAVED_ITEM, [SAVE_WHAT_STATS,
              'D:\Programs\Aulumic\Data\Library\stats.adb', OSErrorText(112)]) +
            SafeFormat(FMT_MSG_NOT_SAVED_ITEM, [SAVE_WHAT_PLAYLISTS,
              'D:\Programs\Aulumic\Data\Playlists\playlists.adb', OSErrorText(112)]) +
            SafeFormat(FMT_MSG_NOT_SAVED_ITEM, [SAVE_WHAT_SETTINGS,
              'D:\Programs\Aulumic\Data\AulumicNS.ini', OSErrorText(5)])]),
            BTN_TRY_AGAIN, BTN_CLOSE_ANYWAY, mkWarning);
        end;
    45: begin
          { the messages of the start about the data folder (made-up folders) }
          AName := '56-data-not-writable';
          Result := CreateTwoButtonMessage(TITLE_DATA_NOT_WRITABLE, SafeFormat(FMT_MSG_DATA_NOT_WRITABLE,
            ['D:\Programs\Aulumic\Data\']), BTN_START_ANYWAY, BTN_QUIT, mkWarning);
        end;
    46: begin
          AName := '57-data-in-use';
          Result := CreateTwoButtonMessage(TITLE_DATA_IN_USE, SafeFormat(FMT_MSG_DATA_IN_USE,
            ['D:\Programs\Aulumic\Data\']), BTN_TRY_AGAIN, BTN_QUIT, mkWarning);
        end;
    48: begin
          { the Tone Control window with the equalizer and a made-up
            headphone profile (--shot-eq-split: left and right apart) }
          AName := '58-equalizer';
          Tone := TAuToneForm.CreateTone(Self);
          Eq := EqFlatProfile;
          Eq.PreampDB := -6.2;
          EqAdd(Eq.Left, EqFilter(ekLowShelf, 105, 6.5, 0.7));
          EqAdd(Eq.Left, EqFilter(ekPeak, 178, -2.1, 0.85));
          EqAdd(Eq.Left, EqFilter(ekPeak, 1450, 1.8, 1.2));
          EqAdd(Eq.Left, EqFilter(ekPeak, 3200, -3.4, 2.5));
          Eq.Left.Filters[3].Enabled := False;
          EqAdd(Eq.Left, EqFilter(ekPeak, 5900, 4.0, 4.0));
          EqAdd(Eq.Left, EqFilter(ekHighShelf, 10000, -2.5, 0.7));
          EqAdd(Eq.Left, EqFilter(ekHighPass, 20, 0, 0.7));
          Eq.Crossfeed := EQ_XFEED_MEDIUM;
          if Application.HasOption('shot-eq-split') then
          begin
            Eq.Split := True;
            Eq.Right := Eq.Left;
            Eq.Right.Filters[1].GainDB := -4.0;
            Eq.Right.Filters[4].Hz := 6300;
          end;
          Tone.SetDeviceName('USB DAC (WASAPI)');
          Tone.SetSoundProfile(SOUND_EQ, 'Sennheiser HD 650', Eq);
          Result := Tone;
        end;
  end;
end;
{$ENDIF}

{ ---- keyboard ---- }

procedure TMainForm.KeyDown(var Key: Word; Shift: TShiftState);
var
  InEdit: Boolean;
begin
  inherited KeyDown(Key, Shift);
  if Key = 0 then Exit;
  InEdit := ActiveControl is TAuEdit;
  { Ctrl with plus / minus: the size of what the pane with the focus shows
    (on some keyboards the plus needs Shift) }
  if (Shift - [ssShift] = [ssCtrl]) and (Key in [VK_ADD, VK_OEM_PLUS, VK_SUBTRACT, VK_OEM_MINUS]) then
  begin
    if (ActiveControl <> nil) and ((ActiveControl = FPl) or FPl.IsParentOf(ActiveControl)) then
      StepPlSize(IfThen(Key in [VK_ADD, VK_OEM_PLUS], 1, -1))
    else if (ActiveControl <> nil) and ((ActiveControl = FLib) or FLib.IsParentOf(ActiveControl)) then
      StepLibSize(IfThen(Key in [VK_ADD, VK_OEM_PLUS], 1, -1))
    else
      Exit;
    Key := 0;
    Exit;
  end;
  if (Shift = [ssCtrl, ssShift]) and (Key = Ord('T')) then
  begin
    MnCompare(nil);
    Key := 0;
    Exit;
  end;
  if Shift = [ssCtrl] then
    case Key of
      Ord('F'): MnSearch(nil);
      Ord('J'): JumpToNowPlaying;
      Ord('G'): MnViewTiles(nil);
      Ord('P'): MnPrefs(nil);
      Ord('T'): ShowTone;
      Ord('L'): MnLog(nil);
      Ord('D'): MnDebugQueue(nil);
      Ord('Q'): MnQuit(nil);
      Ord('O'): MnAddFiles(nil);
      Ord('M'): ToggleMute;
      Ord('S'): ShuffleClick(nil);
      Ord('R'): RepeatClick(nil);
      Ord('E'): MnStopAfter(nil);
      VK_UP: ChangeVolume(20);
      VK_DOWN: ChangeVolume(-20);
      VK_LEFT: if InEdit then Exit else SeekBy(-10);
      VK_RIGHT: if InEdit then Exit else SeekBy(10);
      VK_F5: MnRescan(nil);
      VK_TAB:
        if FLib.ListFocused then FPl.List.SetFocus
        else FLib.FocusList;
      { the rating of the selected playlist rows (a header:
        its whole group), 0 = no rating }
      Ord('0')..Ord('5'), VK_NUMPAD0..VK_NUMPAD5:
        if InEdit or FLib.ListFocused then Exit
        else RateSelection(IfThen(Key >= VK_NUMPAD0, Key - VK_NUMPAD0, Key - Ord('0')));
    else
      Exit;
    end
  else if Shift = [ssAlt] then
    case Key of
      Ord('P'): MnPlaylistManager(nil);
      VK_RETURN: MnProperties(nil);
    else
      Exit;
    end
  else if Shift = [] then
    case Key of
      VK_SPACE: if InEdit then Exit else PlayPause;
      VK_F1: MnHelp(nil);
      VK_F5: MnRefresh(nil);
      VK_F11: MnFullScreen(nil);
      VK_F12: MnMiniPlayer(nil);
      VK_MEDIA_PLAY_PAUSE: PlayPause;
      VK_MEDIA_STOP: StopPlayback;
      VK_MEDIA_NEXT_TRACK: NextTrack;
      VK_MEDIA_PREV_TRACK: PrevTrack;
    else
      Exit;
    end
  else
    Exit;
  Key := 0;
end;

end.
