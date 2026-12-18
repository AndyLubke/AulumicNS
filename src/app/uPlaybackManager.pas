unit uPlaybackManager;

{$mode ObjFPC}{$H+}

// =============================================================================
// AulumicNS - uPlaybackManager
// Copyright (C) 2026 Andy
// Licensed under the GNU General Public License, version 3 (see LICENSE).
//
// Acts as the bridge between the raw audio thread and the user interface.
// Manages high-level engine states, gapless track handoffs, seeking, and
// pause/resume logic.
// =============================================================================

interface

uses
  Classes, SysUtils, Forms, Controls, Dialogs, ALAudioEngine, ALMetadata,
  ALReaders, uAppConsts, AuDialogs, uFileLockRegistry, uAudioUtils,
  ALAudioTypes, uPlaybackIOWorker, uDriveKeepAlive,
  ALSourceFactory,  // TPreparedNext
  AuParamEq;        // TEqProfile

type
  TPlaybackState  = (psStopped, psPlaying, psPaused, psMaintenance);
  TRepeatMode     = (rmOff, rmAll, rmOne);
  TShuffleMode    = (smOff, smTrack, smAlbum);

  TManagerConfig = record
    ReplayGainMode          : Integer;
    PCMBufferMs             : Integer;
    DSDBufferMs             : Integer;
    { ms of silence before the music when the device is opened at another
      rate or mode than it played last (0 = none) }
    StartSilenceMs          : Integer;
    UseDoP                  : Boolean;
    DisableResampleForDSD   : Boolean;
    ResamplePCM             : Boolean;
    ResampleQuality         : integer;
    DeviceID                : string;
    // 0 WASAPI (DeviceID = endpoint id), 1 ASIO (DeviceID =
    // driver CLSID); AsioNativeDsd: DSD as DSD over ASIO (else DoP)
    OutputApi               : Integer;
    AsioNativeDsd           : Boolean;
    TargetSampleRate44      : Integer;
    TargetSampleRate48      : Integer;
    VolumeLocked            : Boolean;
    PreampDB                : Double;  // e.g., 0.0, -2.0, -3.0
    EnableSoftClipping      : Boolean;
    // Automatic headroom (ALHeadroom): the level of an album
    // is lowered as far as its highest peak needs, no further
    AutoHeadroom            : Boolean;

    UpsamplePhase           : Integer; // (0=Linear, 1=Intermediate, 2=Minimum)
    DownsamplePhase         : Integer; // (0=Linear, 1=Intermediate, 2=Minimum)

    // Resampler filter properties
    ResampleBandWidthIndex  : Integer;
    ResampleAntiAliasIndex  : Integer;

    BypassThreshold         : Integer;
    DsdToPcmGain            : Integer;
    DsdLowPassFilter        : boolean;
    UseHighResTimer         : Boolean;
    OptimizeAffinity        : Boolean;
    EnableMMCSS             : Boolean;
    KeepDrivesAwake         : Boolean;  // see uDriveKeepAlive

    ToneDirect              : Boolean;
    ToneBassDB              : Integer; // -100 to +100 (represents -10.0dB to +10.0dB)
    ToneLowMidDB               : Integer;
    ToneMidDB               : Integer;
    ToneHighMidDB               : Integer;
    ToneTrebleDB            : Integer;
    ToneBassHz              : Integer; // e.g., 150
    ToneLowMidHz               : Integer;
    ToneMidHz               : Integer; // e.g., 220
    ToneHighMidHz               : Integer;
    ToneTrebleHz            : Integer; // e.g., 8000
    ToneLowMidWidth         : Integer; // TONE_WIDTH_*: how wide a middle band works
    ToneMidWidth            : Integer;
    ToneHighMidWidth        : Integer;
  end;

  PQueueItem = ^TQueueItem;
  TQueueItem = record
    FilePath  : string;
    Album     : string;
    TrackId   : Integer;
    SourceID  : string;
  end;

  TTrackChangeEvent     = procedure(const Item: TQueueItem;
                            const Meta: TAudioMetadata) of object;
  TStateChangeEvent     = procedure(NewState: TPlaybackState) of object;
  TModeChangeEvent      = procedure(RepeatMode: TRepeatMode;
                            ShuffleMode: TShuffleMode) of object;
  // AIsDSD = the failed track is a DSD file. Taken from the
  // queue before the stop: the owner's own "current track" state is cleared
  // by the stop (or may still be the previous track's when the error comes
  // before the new track's info).
  TSampleRateErrorEvent = procedure(AttemptedRate: Integer; AIsDSD: Boolean) of object;
  // The playback stopped at the end of a track because StopAfterCurrent was
  // on. ANextTrackId: the track that would have followed (0: none)
  TStoppedAfterEvent    = procedure(ANextTrackId: Integer) of object;

  // The dialog ShowEngineErrorAsync opens (see Update)
  TEngineErrorDialog = (eedMessage, eedSampleRate, eedRetryRaised);

  { TPlaybackManager }

  TPlaybackManager = class
  private
    FAudioEngine     : TAudioEngine;
    FNotifyHandle    : THandle;

    // Background disk access (see uPlaybackIOWorker). Results
    // are collected on the UI thread in Update (ProcessIOResults).
    FIOWorker          : TPlaybackIOWorker;
    FOpenGeneration    : Integer;   // Current "open track" request
    FOpenPending       : Boolean;   // A track is being opened in the background
    FOpenPaused    : Boolean;   // the track being opened starts paused (Pause came at the end of the one before)
    FOpenFilePath      : string;    // the file of that open request
    FGaplessGeneration : Integer;   // Current gapless probe request
    FProbePath         : string;    // Next track being probed
    FProbeTrackId      : Integer;
    // The track that follows was not prepared because the tag writer had its
    // file ('' = no such track): Update prepares it when the file is let go
    FGaplessBusyPath   : string;
    // The started track's tags / cover are read on the I/O worker
    FMetaGeneration    : Integer;   // Current track-info request
    FMetaPending       : Boolean;   // Waiting for the started track's info
    FMetaIsRefresh     : Boolean;   // that request is a RefreshTrackInfo
    FProbeDeferred     : Boolean;   // A gapless probe result arrived before it

    // Keeps the drives of the current and next track awake
    // (Config.KeepDrivesAwake). Created on first use; targets are updated
    // from Update on the UI timer (UpdateKeepAlive).
    FKeepAlive         : TDriveKeepAlive;
    FKeepAliveCurrent  : string;    // last targets handed to FKeepAlive
    FKeepAliveNext     : string;
    FPauseStartTick    : QWord;     // 0 = not paused
    FKeepAliveLost     : string;    // drive logged as "cannot be reached"
    FKeepAliveFailed   : Boolean;   // the thread could not be created: no retry
    FGaplessLogKey     : string;    // current|next of the last "not gapless" line

    // An engine error dialog waiting for ShowEngineErrorAsync
    FPendingErrMsg     : string;
    FPendingFailRate   : Integer;
    FPendingFailIsDSD  : Boolean;   // the failed track is a DSD file

    // The sample rates below 44.1 kHz that the device in use refused: files
    // at these rates are raised to a rate it takes (LowRateTarget)
    FLowRaised         : array of Integer;
    FLowRaisedDevice   : string;
    // > 0: the device refused a DSD rate for converted PCM; the highest one
    // it took (a multiple of 44.1 kHz) plus 1 - nothing higher is asked of
    // this device again. Forgotten with FLowRaised (another device).
    FDsdCap            : Integer;
    // The parametric equalizer: on or not, its profile and that profile's
    // name (for the Signal Path). While it is on, the tone control is off:
    // one of the two works at a time.
    FEqOn              : Boolean;
    FEqProfile         : TEqProfile;
    FEqName            : string;
    FDsdCapKey         : string;   // the device and the targets it was learned with

    // The "Two-List" Memory System
    FOriginalQueue   : TList;
    FPlayQueue       : TList;
    FQueueRevision   : Integer;

    FCurrentIndex        : Integer;
    // Guards the single retry in UpdateGapless when the engine
    // rejects a stale "next" track because a swap happened in between.
    FInGaplessRetry      : Boolean;
    // Tracks both the file path and unique TrackId
    // preloaded into FNextSource so gapless swaps and custodian checks are exact!
    FQueuedNextFilePath  : string;
    FQueuedNextTrackId   : Integer;
    FState               : TPlaybackState;
    FOrigState           : TPlaybackState;
    FMaintenanceProgress : Double;

    FCurrentMeta     : TAudioMetadata;

    FRepeatMode      : TRepeatMode;
    FShuffleMode     : TShuffleMode;
    // The playing track is the last one: playback stops at its end. A wish
    // for one time: it is over once it has stopped the playback.
    FStopAfterCurrent    : Boolean;
    FOnStopAfterChange   : TNotifyEvent;
    FOnStoppedAfter      : TStoppedAfterEvent;

    FOnTrackChange     : TTrackChangeEvent;
    FOnTrackInfoRefreshed : TTrackChangeEvent;  // RefreshTrackInfo's result
    FOnStateChange     : TStateChangeEvent;
    FOnModeChange      : TModeChangeEvent;
    FOnSampleRateError : TSampleRateErrorEvent;
    FOnBackgroundRequest : TNotifyEvent;  // a request went to the I/O worker

    FConfig          : TManagerConfig;

    procedure PrepareEngineForTrack(const AFilePath: string);
    function ToneForEngine(const AState: TToneState): TToneState;
    procedure AttemptPlayCurrent;
    // Second halves of the background requests (UI thread)
    procedure ProcessIOResults;
    procedure ContinuePlayCurrent(const AFilePath: string; AFound: Boolean);
    function  ResolveGaplessNext(out ANextItem: PQueueItem): Boolean;
    function  NextInQueue(out ANextItem: PQueueItem): Boolean;
    procedure ApplyGaplessProbe(const AFilePath: string; AFound: Boolean; ASampleRate: Integer;
      var APrep: TPreparedNext);
    procedure CancelBackgroundIO;
    procedure UpdateKeepAlive;
    procedure ShowEngineErrorAsync(Data: PtrInt);

    procedure SetState(const Value: TPlaybackState);
    procedure TriggerTrackChange;
    procedure ApplyTrackInfo(const AFilePath: string; AFound: Boolean;
      const AMeta: TAudioMetadata);
    procedure RebuildPlayQueue(const ActiveID: integer = 0);
    procedure SetNotifyHandle(Value: THandle);
    procedure SetStopAfterCurrent(AValue: Boolean);
    procedure ChangeRevision;

  public
    constructor Create;
    destructor Destroy; override;

    procedure ClearQueue;
    procedure AddToQueue(const AFilePath, AAlbum: string; ATrackId: Integer; const ASourceID: string);
    procedure StartQueue(StartIndex: Integer = 0);
    // AKeepCurrent: when the playing track is not among the new items it stays
    // in the queue at its old place and plays on (a tag edit took it out of an
    // auto-playlist); without it the playback stops (the user removed it)
    procedure SyncQueue(NewQueueItems: TList; AKeepCurrent: Boolean = False);
    // A playlist was renamed: queue items from it get the new name
    procedure RenameQueueSource(const AOldSourceID, ANewSourceID: string);
    // For the tests: the queue as if the track at AIndex were playing and
    // paused, without opening it (no device, no file)
    procedure AssumePaused(AIndex: Integer);

    procedure PlayNext(ForceUserClick: Boolean = False);
    procedure PlayPrev;
    procedure Pause;
    procedure Resume;
    procedure Stop;
    procedure Seek(Percent: Double);

    procedure SetVolume(Vol: Integer);

    procedure ToggleRepeat;
    procedure ToggleShuffle;
    // The engine has played the current track to its end and no next one
    // took over: the next track is started, or - with StopAfterCurrent - the
    // playback stops and OnStoppedAfter names the track that would have
    // followed. Called by Update.
    procedure TrackEnded;
    // The file that would follow the current track without a gap ('' = none)
    function  GaplessNextPath: string;

    function  GetProgress: Double;
    function  GetDuration: Double;
    procedure GetQueueSnapshot(Dest: TStrings; out CurrentIdx: Integer);
    function  QueueCount: Integer;
    // The entry at AIndex of the play order (nil outside it)
    function  QueueItemAt(AIndex: Integer): PQueueItem;
    // The entry at AIndex in the order the queue was given (nil outside it),
    // and the place there of the entry with ATrackId (-1: none) - the
    // place StartQueue takes
    function  QueueOriginalItemAt(AIndex: Integer): PQueueItem;
    function  QueueOriginalIndexOf(ATrackId: Integer): Integer;
    // The place in the play order of the track that follows the current one
    // by itself (-1: none, as on the last track or with StopAfterCurrent)
    function  NextIndex: Integer;
    function  GetCurrentItem: PQueueItem;
    procedure Update;
    procedure UpdateGapless;
    // Helpers for custodian and pre-Update swap handling
    procedure ClearGaplessPreload;
    function  ConsumePendingTrackSwap: Boolean;
    procedure RestartCurrent;
    procedure EnterMaintenance;
    procedure ExitMaintenance;
    procedure RetryCurrent;
    // The device refused ARate. True when it is a PCM rate below 44.1 kHz
    // that was not raised yet: from now on files at that rate are raised to
    // the nearest rate every device takes, whatever the resampler setting
    // says, and no setting changes. False: the caller asks the user.
    function  RaiseRefusedLowRate(ARate: Integer; AIsDSD: Boolean): Boolean;
    function  IsLowRateRaised(ARate: Integer): Boolean;
    // Reads the current track's tags, cover and folder info again
    // on the I/O worker (after a library change: tags edited, a scan, a
    // ReplayGain save) and reports them with OnTrackInfoRefreshed. Unlike a
    // track change nothing else happens (no play is counted). Nothing to do
    // while a track change's info is still on its way (it is read anew).
    procedure RefreshTrackInfo;
    procedure SetToneControl(const State: TToneState);
    { The equalizer: on or not, its profile and the profile's name. It
      takes the tone control's place while it is on (the tone settings are
      kept). A change while music plays moves in without a step. }
    procedure SetEqualizer(const AProfile: TEqProfile; AOn: Boolean; const AName: string = '');
    property EqualizerOn: Boolean read FEqOn;
    property EqualizerProfile: TEqProfile read FEqProfile;
    property EqualizerName: string read FEqName;

    function  GetEngineStats: TAudioStats;
    // The stages of the signal path (the badge popup)
    function  GetSignalInfo: TSignalInfo;
    // True while a track open or track-info request is outstanding
    function  HasPendingIO: Boolean;
    // A track is being opened (existence check on the I/O worker)
    property  IsOpening: Boolean read FOpenPending;
    property  OpeningFilePath: string read FOpenFilePath;
    class procedure EnumerateDevices(List: TStrings; out DefaultIdx: Integer);
    class function GetDeviceFriendlyName(const DeviceId: string): string;

    property Config: TManagerConfig read FConfig write FConfig;
    property Engine: TAudioEngine read FAudioEngine;
    property State: TPlaybackState read FState;
    property CurrentIndex: Integer read FCurrentIndex;
    property QueuedNextFilePath: string read FQueuedNextFilePath;
    // The file that follows the playing track without a stop ('' when none:
    // the end of the queue, Stop after current track)
    function FollowingPath: string;
    property StopAfterCurrent: Boolean read FStopAfterCurrent write SetStopAfterCurrent;
    property OnStopAfterChange: TNotifyEvent read FOnStopAfterChange write FOnStopAfterChange;
    property OnStoppedAfter: TStoppedAfterEvent read FOnStoppedAfter write FOnStoppedAfter;
    property RepeatMode: TRepeatMode read FRepeatMode;
    property ShuffleMode: TShuffleMode read FShuffleMode;
    property NotifyHandle: THandle read FNotifyHandle write SetNotifyHandle;
    property QueueRevision: integer read FQueueRevision;

    property OnTrackChange     : TTrackChangeEvent read FOnTrackChange
                                 write FOnTrackChange;
    // The result of RefreshTrackInfo (UI thread)
    property OnTrackInfoRefreshed : TTrackChangeEvent read FOnTrackInfoRefreshed
                                    write FOnTrackInfoRefreshed;
    property OnStateChange     : TStateChangeEvent read FOnStateChange
                                 write FOnStateChange;
    property OnModeChange      : TModeChangeEvent read FOnModeChange
                                 write FOnModeChange;
    property OnSampleRateError : TSampleRateErrorEvent read FOnSampleRateError
                                 write FOnSampleRateError;
    // Fired on the UI thread right after a request is handed to the
    // I/O worker, so the owner can collect the result without delay
    property OnBackgroundRequest : TNotifyEvent read FOnBackgroundRequest
                                   write FOnBackgroundRequest;
  end;

// The buffer of a DSD track: DSDBufferMs when the DSD goes to
// the DAC as DSD ("Play DSD natively": DoP over WASAPI, native or DoP over
// ASIO), PCMBufferMs when it is converted to PCM
function DsdBufferFor(const AConfig: TManagerConfig): Integer; overload;
// The same for one file: a DSD file with more than two channels is converted
// to PCM whatever AConfig.UseDoP says
function DsdBufferFor(const AConfig: TManagerConfig; const AFilePath: string): Integer; overload;

implementation

uses AuLog, Math, uAppStrings, uOSUtils, ALPcmToDsdSource;

function DsdBufferFor(const AConfig: TManagerConfig): Integer;
begin
  if AConfig.UseDoP then
    Result := AConfig.DSDBufferMs
  else
    Result := AConfig.PCMBufferMs;
end;

function DsdBufferFor(const AConfig: TManagerConfig; const AFilePath: string): Integer;
begin
  if DsdGoesOutAsDsd(AConfig.UseDoP, AFilePath) then
    Result := AConfig.DSDBufferMs
  else
    Result := AConfig.PCMBufferMs;
end;

constructor TPlaybackManager.Create;
begin
  inherited Create;
  FAudioEngine        := TAudioEngine.Create;
  FOriginalQueue      := TList.Create;
  FPlayQueue          := TList.Create;
  FCurrentIndex       := -1;
  FInGaplessRetry     := False;
  FIOWorker           := TPlaybackIOWorker.Create;
  FOpenGeneration     := 0;
  FOpenPending        := False;
  FMetaGeneration     := 0;
  FMetaPending        := False;
  FProbeDeferred      := False;
  FKeepAlive          := nil;
  FKeepAliveCurrent   := '';
  FKeepAliveNext      := '';
  FPauseStartTick     := 0;
  FKeepAliveLost      := '';
  FKeepAliveFailed    := False;
  FGaplessLogKey      := '';
  FGaplessGeneration  := 0;
  FProbePath          := '';
  FProbeTrackId       := 0;
  FQueuedNextFilePath := '';
  FQueuedNextTrackId  := 0;
  FState              := psStopped;
  FRepeatMode         := rmOff;
  FShuffleMode        := smOff;
  Randomize;
end;

destructor TPlaybackManager.Destroy;
begin
  // An engine error dialog that has not opened yet
  if Assigned(Application) then
    Application.RemoveAsyncCalls(Self);

  Stop;
  ClearQueue;

  // Stop the keep-alive thread. A read can be stuck on a sleeping
  // or unreachable drive.
  // Its read is aborted first where Windows can (a network
  // share), so it usually ends at once. If it is still blocked after 3 s, it
  // is set aside (uDriveKeepAlive.SetThreadAside): freed once it has ended or
  // left to Windows at exit. It never frees itself: that could happen
  // while the program is already being taken down.
  if Assigned(FKeepAlive) then
  begin
    FKeepAlive.Terminate;
    CancelThreadFileAccess(FKeepAlive);
    if FKeepAlive.Shutdown(3000) then
      FreeAndNil(FKeepAlive)
    else
    begin
      SetThreadAside(FKeepAlive);
      FKeepAlive := nil;
    end;
  end;

  // Stop the I/O worker. It may be blocked in the file system
  // (opening a track on a sleeping drive, an unreachable network share).
  // As the keep-alive thread above: its file access is aborted
  // first where possible (terminated before, so its retry loop ends), after
  // 3 s it is set aside (it never frees itself); it may still be building
  // the next track then.
  if Assigned(FIOWorker) then
  begin
    FIOWorker.Terminate;
    CancelThreadFileAccess(FIOWorker);
    if FIOWorker.Shutdown(3000) then
      FreeAndNil(FIOWorker)
    else
    begin
      SetThreadAside(FIOWorker);
      FIOWorker := nil;
    end;
  end;

  FOriginalQueue.Free;
  FPlayQueue.Free;
  FAudioEngine.Free;
  inherited Destroy;
end;

procedure TPlaybackManager.SetState(const Value: TPlaybackState);
begin
  if FState <> Value then
  begin
    FState := Value;
    if Assigned(FOnStateChange) then
      FOnStateChange(FState);
  end;
end;

function TPlaybackManager.QueueCount: Integer;
begin
  Result := FOriginalQueue.Count;
end;

function TPlaybackManager.QueueItemAt(AIndex: Integer): PQueueItem;
begin
  if (AIndex >= 0) and (AIndex < FPlayQueue.Count) then
    Result := PQueueItem(FPlayQueue[AIndex])
  else
    Result := nil;
end;

function TPlaybackManager.QueueOriginalItemAt(AIndex: Integer): PQueueItem;
begin
  if (AIndex >= 0) and (AIndex < FOriginalQueue.Count) then
    Result := PQueueItem(FOriginalQueue[AIndex])
  else
    Result := nil;
end;

function TPlaybackManager.QueueOriginalIndexOf(ATrackId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to FOriginalQueue.Count - 1 do
    if PQueueItem(FOriginalQueue[I])^.TrackId = ATrackId then Exit(I);
  Result := -1;
end;

function TPlaybackManager.NextIndex: Integer;
var
  Next: PQueueItem;
begin
  if (FState <> psStopped) and ResolveGaplessNext(Next) then
    Result := FPlayQueue.IndexOf(Next)
  else
    Result := -1;
end;

function TPlaybackManager.GetCurrentItem: PQueueItem;
begin
  if (FCurrentIndex >= 0) and (FCurrentIndex < FPlayQueue.Count) then
    Result := PQueueItem(FPlayQueue[FCurrentIndex])
  else
    Result := nil;
end;

procedure TPlaybackManager.ClearQueue;
var
  I: Integer;
begin
  for I := 0 to FOriginalQueue.Count - 1 do
    if Assigned(FOriginalQueue[I]) then
      Dispose(PQueueItem(FOriginalQueue[I]));

  FOriginalQueue.Clear;
  FPlayQueue.Clear;
  FCurrentIndex       := -1;
  FQueuedNextFilePath := '';
  FQueuedNextTrackId  := 0;
  ChangeRevision;
end;

procedure TPlaybackManager.AddToQueue(const AFilePath, AAlbum: string;
  ATrackId: Integer; const ASourceID: string);
var
  NewItem: PQueueItem;
begin
  NewItem           := New(PQueueItem);
  NewItem^.FilePath := AFilePath;
  NewItem^.Album    := AAlbum;
  NewItem^.TrackId  := ATrackId;
  NewItem^.SourceID := ASourceID;
  FOriginalQueue.Add(NewItem);
end;

procedure TPlaybackManager.RebuildPlayQueue(const ActiveID: integer);
var
  I, J, SwapIdx, ActiveBlockIdx: Integer;
  TempItem: Pointer;
  Item: PQueueItem;
  AlbumBlocks: TList;
  CurrentBlock: TList;
  CurrentAlbum: string;
begin
  FPlayQueue.Clear;

  // 1. STANDARD LINEAR PLAYBACK
  if FShuffleMode = smOff then
  begin
    for I := 0 to FOriginalQueue.Count - 1 do
      FPlayQueue.Add(FOriginalQueue[I]);
  end

  // 2. TRACK SHUFFLE (Fisher-Yates with ActiveID pinned to Index 0)
  else if FShuffleMode = smTrack then
  begin
    for I := 0 to FOriginalQueue.Count - 1 do
      FPlayQueue.Add(FOriginalQueue[I]);

    for I := FPlayQueue.Count - 1 downto 1 do
    begin
      SwapIdx             := Random(I + 1);
      TempItem            := FPlayQueue[I];
      FPlayQueue[I]       := FPlayQueue[SwapIdx];
      FPlayQueue[SwapIdx] := TempItem;
    end;

    // Pin the currently active track to Index 0 so the whole queue plays after it!
    if ActiveID > 0 then
    begin
      for I := 1 to FPlayQueue.Count - 1 do
      begin
        if PQueueItem(FPlayQueue[I])^.TrackId = ActiveID then
        begin
          TempItem      := FPlayQueue[0];
          FPlayQueue[0] := FPlayQueue[I];
          FPlayQueue[I] := TempItem;
          Break;
        end;
      end;
    end;
  end

  // 3. ALBUM SHUFFLE (Fisher-Yates on Album Blocks with Active Album pinned to Block 0)
  else if FShuffleMode = smAlbum then
  begin
    AlbumBlocks := TList.Create;
    try
      CurrentBlock := nil;
      CurrentAlbum := #1;

      for I := 0 to FOriginalQueue.Count - 1 do
      begin
        Item := PQueueItem(FOriginalQueue[I]);
        if (Item^.Album <> CurrentAlbum) or (CurrentBlock = nil) then
        begin
          CurrentBlock := TList.Create;
          AlbumBlocks.Add(CurrentBlock);
          CurrentAlbum := Item^.Album;
        end;
        CurrentBlock.Add(Item);
      end;

      for I := AlbumBlocks.Count - 1 downto 1 do
      begin
        SwapIdx              := Random(I + 1);
        TempItem             := AlbumBlocks[I];
        AlbumBlocks[I]       := AlbumBlocks[SwapIdx];
        AlbumBlocks[SwapIdx] := TempItem;
      end;

      // Pin the album block containing ActiveID to Block 0!
      if ActiveID > 0 then
      begin
        ActiveBlockIdx := -1;
        for I := 1 to AlbumBlocks.Count - 1 do
        begin
          CurrentBlock := TList(AlbumBlocks[I]);
          for J := 0 to CurrentBlock.Count - 1 do
          begin
            if PQueueItem(CurrentBlock[J])^.TrackId = ActiveID then
            begin
              ActiveBlockIdx := I;
              Break;
            end;
          end;
          if ActiveBlockIdx >= 0 then
            Break;
        end;

        if ActiveBlockIdx > 0 then
        begin
          TempItem                    := AlbumBlocks[0];
          AlbumBlocks[0]              := AlbumBlocks[ActiveBlockIdx];
          AlbumBlocks[ActiveBlockIdx] := TempItem;
        end;
      end;

      for I := 0 to AlbumBlocks.Count - 1 do
      begin
        CurrentBlock := TList(AlbumBlocks[I]);
        for SwapIdx := 0 to CurrentBlock.Count - 1 do
          FPlayQueue.Add(CurrentBlock[SwapIdx]);
        CurrentBlock.Free;
      end;
    finally
      AlbumBlocks.Free;
    end;
  end;

  ChangeRevision;

  if FPlayQueue.Count = 0 then
  begin
    FCurrentIndex := -1;
    Exit;
  end;

  FCurrentIndex := 0;

  if ActiveID > 0 then
  begin
    for I := 0 to FPlayQueue.Count - 1 do
    begin
      if PQueueItem(FPlayQueue[I])^.TrackId = ActiveID then
      begin
        FCurrentIndex := I;
        Break;
      end;
    end;
  end;
end;

procedure TPlaybackManager.SetNotifyHandle(Value: THandle);
begin
  FNotifyHandle := Value;

  if Assigned(FAudioEngine) then
    FAudioEngine.NotifyHandle := Value;

end;

procedure TPlaybackManager.ChangeRevision;
begin
  if FQueueRevision = MaxInt - 10 then
    FQueueRevision := 0
  else
    Inc(FQueueRevision);
end;

procedure TPlaybackManager.StartQueue(StartIndex: Integer);
var
  ActiveID: Integer;
begin
  if (StartIndex < 0) or (StartIndex >= FOriginalQueue.Count) then
    Exit;

  ActiveID := PQueueItem(FOriginalQueue[StartIndex])^.TrackId;
  RebuildPlayQueue(ActiveID);

  AttemptPlayCurrent;
end;

procedure TPlaybackManager.RenameQueueSource(const AOldSourceID, ANewSourceID: string);
var
  I: Integer;
begin
  if (AOldSourceID = '') or (ANewSourceID = '') then
    Exit;
  // FPlayQueue holds the same item pointers as FOriginalQueue
  for I := 0 to FOriginalQueue.Count - 1 do
    if Assigned(FOriginalQueue[I]) and
       SameText(PQueueItem(FOriginalQueue[I])^.SourceID, AOldSourceID) then
      PQueueItem(FOriginalQueue[I])^.SourceID := ANewSourceID;
end;

procedure TPlaybackManager.AssumePaused(AIndex: Integer);
begin
  if FPlayQueue.Count <> FOriginalQueue.Count then
    RebuildPlayQueue;
  if (AIndex < 0) or (AIndex >= FPlayQueue.Count) then
    Exit;
  FCurrentIndex := AIndex;
  FState        := psPaused;
end;

procedure TPlaybackManager.SyncQueue(NewQueueItems: TList; AKeepCurrent: Boolean = False);
var
  I, TargetID, OldPlace, OldCur: Integer;
  Found: Boolean;
  Kept: PQueueItem;
  TargetFilePath: string;
  TrackStillExists: Boolean;
  OldState: TPlaybackState;
  OldIds: array of Integer;
  OldPaths: array of string;
  NewSorted: array of Pointer;   // the new items, ordered by address
  HasCopies: Boolean;            // an item is in the new list twice

  procedure SortNew(L, R: Integer);
  var
    I, J: Integer;
    P, T: Pointer;
  begin
    while L < R do
    begin
      I := L;
      J := R;
      P := NewSorted[(L + R) div 2];
      repeat
        while PtrUInt(NewSorted[I]) < PtrUInt(P) do Inc(I);
        while PtrUInt(NewSorted[J]) > PtrUInt(P) do Dec(J);
        if I <= J then
        begin
          T := NewSorted[I];
          NewSorted[I] := NewSorted[J];
          NewSorted[J] := T;
          Inc(I);
          Dec(J);
        end;
      until I > J;
      { the shorter part by a call, the longer one in this loop }
      if J - L < R - I then
      begin
        SortNew(L, J);
        L := I;
      end
      else
      begin
        SortNew(I, R);
        R := J;
      end;
    end;
  end;

  function InNewItems(P: Pointer): Boolean;
  var
    Lo, Hi, Mid: Integer;
  begin
    Lo := 0;
    Hi := High(NewSorted);
    while Lo <= Hi do
    begin
      Mid := (Lo + Hi) div 2;
      if NewSorted[Mid] = P then Exit(True);
      if PtrUInt(NewSorted[Mid]) < PtrUInt(P) then Lo := Mid + 1 else Hi := Mid - 1;
    end;
    Result := False;
  end;

  { a shuffled order goes on as it was: the new items take the places of the
    old ones (by file; among copies of a file the one with the old id first),
    new tracks go to random places after the current one }
  procedure KeepShuffledOrder;
  var
    Keys: TStringList;
    Used: array of Boolean;
    K, J, Cur, Lo: Integer;

    function Take(const APath: string; AId: Integer): Integer;
    var
      P, Q: Integer;
    begin
      Result := -1;
      if not Keys.Find(APath, P) then Exit;
      while (P > 0) and (Keys[P - 1] = APath) do Dec(P);
      Q := P;
      while (Q < Keys.Count) and (Keys[Q] = APath) do
      begin
        J := Integer(PtrInt(Keys.Objects[Q]));
        if not Used[J] then
        begin
          if Result < 0 then Result := J;
          if PQueueItem(FOriginalQueue[J])^.TrackId = AId then Exit(J);
        end;
        Inc(Q);
      end;
    end;

  begin
    Keys := TStringList.Create;
    try
      { the paths as they are, compared byte by byte: the same entries come
        back with the same text, and a comparison by language would cost a
        second for a playlist of tens of thousands of tracks }
      Keys.CaseSensitive := True;
      Keys.UseLocale := False;
      Keys.Duplicates := dupAccept;
      for K := 0 to FOriginalQueue.Count - 1 do
        Keys.AddObject(PQueueItem(FOriginalQueue[K])^.FilePath, TObject(PtrInt(K)));
      Keys.Sorted := True;
      SetLength(Used, FOriginalQueue.Count);
      FPlayQueue.Clear;
      Cur := -1;
      for K := 0 to High(OldPaths) do
      begin
        J := Take(OldPaths[K], OldIds[K]);
        if J < 0 then Continue;
        Used[J] := True;
        if K = OldCur then Cur := FPlayQueue.Count;
        FPlayQueue.Add(FOriginalQueue[J]);
      end;
      for K := 0 to FOriginalQueue.Count - 1 do
        if not Used[K] then
        begin
          if FShuffleMode = smTrack then
          begin
            Lo := Cur + 1;
            J := Lo + Random(FPlayQueue.Count - Lo + 1);
            FPlayQueue.Insert(J, FOriginalQueue[K]);
          end
          else
            FPlayQueue.Add(FOriginalQueue[K]);
        end;
    finally
      Keys.Free;
    end;
    ChangeRevision;
    if Cur >= 0 then FCurrentIndex := Cur
    else if FPlayQueue.Count > 0 then FCurrentIndex := 0
    else FCurrentIndex := -1;
  end;

begin
  // Process any pending track swap against the current queue
  // BEFORE rebuilding the queue!
  if FState <> psStopped then
    ConsumePendingTrackSwap;

  TargetID       := 0;
  TargetFilePath := '';
  OldState       := FState;

  // 1. Capture the exact ID and Path we are currently playing
  if (FCurrentIndex >= 0) and (FCurrentIndex < FPlayQueue.Count) then
  begin
    TargetID       := PQueueItem(FPlayQueue[FCurrentIndex])^.TrackId;
    TargetFilePath := PQueueItem(FPlayQueue[FCurrentIndex])^.FilePath;
  end;

  // The playing track is not in the new list and is to play
  // on: a copy of its item goes into the new list where the track was
  if AKeepCurrent and (FState <> psStopped) and Assigned(NewQueueItems) and
     (FCurrentIndex >= 0) and (FCurrentIndex < FPlayQueue.Count) then
  begin
    Found := False;
    for I := 0 to NewQueueItems.Count - 1 do
      if Assigned(NewQueueItems[I]) and
         ((PQueueItem(NewQueueItems[I])^.TrackId = TargetID) or
          SameText(PQueueItem(NewQueueItems[I])^.FilePath, TargetFilePath)) then
      begin
        Found := True;
        Break;
      end;
    if not Found then
    begin
      OldPlace := FOriginalQueue.IndexOf(FPlayQueue[FCurrentIndex]);
      if (OldPlace < 0) or (OldPlace > NewQueueItems.Count) then
        OldPlace := NewQueueItems.Count;
      New(Kept);
      Kept^ := PQueueItem(FPlayQueue[FCurrentIndex])^;
      NewQueueItems.Insert(OldPlace, Kept);
    end;
  end;

  if FState = psPlaying then
    FState := psPaused;

  // the shuffled order as it is, to go on with
  OldIds := nil;
  OldPaths := nil;
  OldCur := FCurrentIndex;
  if FShuffleMode <> smOff then
  begin
    SetLength(OldIds, FPlayQueue.Count);
    SetLength(OldPaths, FPlayQueue.Count);
    for I := 0 to FPlayQueue.Count - 1 do
    begin
      OldIds[I] := PQueueItem(FPlayQueue[I])^.TrackId;
      OldPaths[I] := PQueueItem(FPlayQueue[I])^.FilePath;
    end;
  end;

  { the new items in the order of their addresses: looking each old item up
    in the list itself would be a walk over the whole list per item, which is
    seconds for a playlist of tens of thousands of tracks }
  NewSorted := nil;
  HasCopies := False;
  if Assigned(NewQueueItems) then
  begin
    SetLength(NewSorted, NewQueueItems.Count);
    for I := 0 to NewQueueItems.Count - 1 do
      NewSorted[I] := NewQueueItems[I];
    SortNew(0, High(NewSorted));
    for I := 1 to High(NewSorted) do
      if (NewSorted[I] <> nil) and (NewSorted[I] = NewSorted[I - 1]) then
        HasCopies := True;
  end;

  // Only dispose old items that are NOT present in NewQueueItems
  for I := 0 to FOriginalQueue.Count - 1 do
  begin
    if Assigned(FOriginalQueue[I]) and not InNewItems(FOriginalQueue[I]) then
      Dispose(PQueueItem(FOriginalQueue[I]));
  end;
  FOriginalQueue.Clear;
  FPlayQueue.Clear;
  FCurrentIndex := -1;
  ChangeRevision;

  // Prevent duplicate PQueueItem pointers in FOriginalQueue
  if Assigned(NewQueueItems) then
  begin
    for I := 0 to NewQueueItems.Count - 1 do
      if Assigned(NewQueueItems[I]) and
         ((not HasCopies) or (FOriginalQueue.IndexOf(NewQueueItems[I]) < 0)) then
        FOriginalQueue.Add(NewQueueItems[I]);
  end;

  // 2. Try to restore by the exact ID (Handles normal Drag & Drop perfectly);
  // a shuffled order goes on as it was
  if Length(OldPaths) > 0 then
    KeepShuffledOrder
  else
    RebuildPlayQueue(TargetID);

  if OldState <> psStopped then
  begin
    TrackStillExists := False;
    if (FCurrentIndex >= 0) and (FCurrentIndex < FPlayQueue.Count) then
      TrackStillExists := (PQueueItem(FPlayQueue[FCurrentIndex])^.TrackId = TargetID) or
        ((TargetFilePath <> '') and SameText(PQueueItem(FPlayQueue[FCurrentIndex])^.FilePath, TargetFilePath));

    // If the ID vanished, search the ENTIRE queue for the file path
    if (not TrackStillExists) and (TargetFilePath <> '') then
    begin
      for I := 0 to FPlayQueue.Count - 1 do
      begin
        if SameText(PQueueItem(FPlayQueue[I])^.FilePath, TargetFilePath) then
        begin
          FCurrentIndex    := I;
          TrackStillExists := True;
          Break;
        end;
      end;
    end;

    if not TrackStillExists then
    begin
      // The track was genuinely deleted from the playlist
      Stop;
    end
    else
    begin
      // The track survived! Update gapless and beam the NEW ID back to the UI
      FState := OldState;
      UpdateGapless;
    end;
  end
  else
  begin
    FCurrentIndex := -1;
  end;
end;

procedure TPlaybackManager.ToggleShuffle;
var
  TargetID: Integer;
begin
  // Process any pending track swap BEFORE reshuffling!
  if FState <> psStopped then
    ConsumePendingTrackSwap;

  case FShuffleMode of
    smOff:   FShuffleMode := smTrack;
    smTrack: FShuffleMode := smAlbum;
    smAlbum: FShuffleMode := smOff;
  end;

  TargetID := 0;
  if Assigned(GetCurrentItem) then
    TargetID := GetCurrentItem^.TrackId;

  RebuildPlayQueue(TargetID);
  if FState = psStopped then
    FCurrentIndex := -1
  else
    UpdateGapless;

  if Assigned(FOnModeChange) then
    FOnModeChange(FRepeatMode, FShuffleMode);
end;

// First half of starting a track (UI thread). The existence
// check with its retries (and the 50 ms DAC release pause) runs on the I/O
// worker, so a sleeping drive does not freeze the window. ContinuePlayCurrent
// finishes the start once the worker reports back (via Update, <= 50 ms later).
procedure TPlaybackManager.AttemptPlayCurrent;
var
  Item: PQueueItem;
  WasEngineActive: Boolean;
begin
  Item := GetCurrentItem;

  // The same track is still being opened (an impatient second
  // double-click / Enter / Play): let that open finish instead of starting
  // over. ContinuePlayCurrent compares by path, so a rebuilt queue is fine.
  if FOpenPending and Assigned(Item) and SameText(Item^.FilePath, FOpenFilePath) then
    Exit;

  CancelBackgroundIO;

  if not Assigned(Item) then
  begin
    Stop;
    Exit;
  end;

  // =========================================================================
  // THE COLLISION SHIELD:
  // Reject playback immediately if the background daemon is rewriting this file!
  // =========================================================================
  if Assigned(FileLockRegistry) and FileLockRegistry.IsFileBusy(Item^.FilePath) then
  begin
    Stop;
    Screen.Cursor := crDefault;
    AddLog(SafeFormat(FMT_LOG_FILE_BUSY, [Item^.FilePath]), False, True);
    ALMessageDlg(TITLE_FILE_BUSY, MSG_FILE_BUSY, [mbOK], mbOK, mkWarning);
    Exit;
  end;

  WasEngineActive     := FAudioEngine.IsPlaying;
  FOpenPaused         := False;
  FState              := psStopped;
  FQueuedNextFilePath := '';
  FQueuedNextTrackId  := 0;
  FAudioEngine.Stop;

  // 1. THE 3-STRIKE RETRY LOOP runs on the worker (with the 50 ms pause first
  //    if the hardware DAC lock was actually active)
  Inc(FOpenGeneration);
  FOpenPending  := True;
  FOpenFilePath := Item^.FilePath;
  if WasEngineActive then
    FIOWorker.RequestOpen(FOpenGeneration, Item^.FilePath, 50)
  else
    FIOWorker.RequestOpen(FOpenGeneration, Item^.FilePath, 0);

  if Assigned(FOnBackgroundRequest) then
    FOnBackgroundRequest(Self);
end;

// Second half of starting a track (UI thread)
procedure TPlaybackManager.ContinuePlayCurrent(const AFilePath: string; AFound: Boolean);
var
  Item: PQueueItem;
begin
  FOpenPending := False;

  Item := GetCurrentItem;
  if not Assigned(Item) then
  begin
    Stop;
    Exit;
  end;

  // The queue changed while the file was being checked: open the track that
  // is current now instead
  if not SameText(Item^.FilePath, AFilePath) then
  begin
    AttemptPlayCurrent;
    Exit;
  end;

  // 2. PROACTIVE FILE CHECK (Graceful Exit if the drive is completely dead)
  if not AFound then
  begin
    Stop;
    Screen.Cursor := crDefault;
    AddLog(SafeFormat(FMT_LOG_FILE_NOT_FOUND, [Item^.FilePath]), False, True);
    ALMessageDlg(TITLE_PLAYBACK_ERROR, SafeFormat(FMT_MSG_FILE_NOT_FOUND, [Item^.FilePath]), [mbOK], mbOK, mkError);
    Exit;
  end;

  // The tagger may have started on this file while it was being checked
  if Assigned(FileLockRegistry) and FileLockRegistry.IsFileBusy(Item^.FilePath) then
  begin
    Stop;
    Screen.Cursor := crDefault;
    AddLog(SafeFormat(FMT_LOG_FILE_BUSY, [Item^.FilePath]), False, True);
    ALMessageDlg(TITLE_FILE_BUSY, MSG_FILE_BUSY, [mbOK], mbOK, mkWarning);
    Exit;
  end;

  // 3. SAFE ENGINE STARTUP
  PrepareEngineForTrack(Item^.FilePath);
  try
    FAudioEngine.Play(Item^.FilePath, FConfig.DeviceID);
    SetState(psPlaying);
    { Pause was pressed while the track before played out: this one waits }
    if FOpenPaused then
    begin
      FOpenPaused := False;
      FAudioEngine.Pause;
      SetState(psPaused);
    end;

    TriggerTrackChange;
    UpdateGapless;
  except
    on E: Exception do
    begin
      Stop;
      AddLog(SafeFormat(FMT_LOG_PLAY_FAILED, [Item^.FilePath, E.Message]), False, True);
    end;
    else
    begin
      Stop;
      AddLog(SafeFormat(FMT_LOG_PLAY_FAILED, [Item^.FilePath, LOG_REASON_UNKNOWN]), False, True);
    end;
  end;
end;

// Invalidates every outstanding background request
procedure TPlaybackManager.CancelBackgroundIO;
begin
  Inc(FOpenGeneration);
  Inc(FGaplessGeneration);
  Inc(FMetaGeneration);
  FMetaPending   := False;
  FProbeDeferred := False;
  FOpenPending  := False;
  FProbePath    := '';
  FProbeTrackId := 0;
  FGaplessBusyPath := '';
  if Assigned(FIOWorker) then
    FIOWorker.CancelAll;
end;

// Collects finished background requests (UI thread, called
// from Update). Results of an outdated generation are ignored.
procedure TPlaybackManager.ProcessIOResults;
var
  Results: TPlaybackIOResults;
  I: Integer;
begin
  if (not Assigned(FIOWorker)) or (not FIOWorker.FetchResults(Results)) then
    Exit;

  try
    for I := 0 to High(Results) do
    begin
      case Results[I].Kind of
        iojOpen:
          if FOpenPending and (Results[I].Generation = FOpenGeneration) then
            ContinuePlayCurrent(Results[I].FilePath, Results[I].Found);

        iojProbe:
          if (Results[I].Generation = FGaplessGeneration) and
             ((FState = psPlaying) or (FState = psPaused)) then
          begin
            // The tag writer had the file, so it was not read: asked again
            // (at once when the file is free by now, else when it is let go)
            if Results[I].Busy then
              UpdateGapless
            // The probe compares with the current track's sample
            // rate, which is only known once its info has arrived
            else if FMetaPending then
              FProbeDeferred := True
            else
              ApplyGaplessProbe(Results[I].FilePath, Results[I].Found,
                Results[I].SampleRate, Results[I].Prepared);
          end;

        iojMeta:
          if FMetaPending and (Results[I].Generation = FMetaGeneration) then
            ApplyTrackInfo(Results[I].FilePath, Results[I].Found, Results[I].Meta);
      end;
    end;
  finally
    // Prepared next-track sources that were not handed to the
    // engine (outdated, deferred, not gapless, ...)
    for I := 0 to High(Results) do
      FreePreparedNext(Results[I].Prepared);
  end;
end;

procedure TPlaybackManager.SetStopAfterCurrent(AValue: Boolean);
begin
  if FStopAfterCurrent = AValue then
    Exit;
  FStopAfterCurrent := AValue;
  // The track prepared to follow without a gap is dropped (on), or prepared
  // again (off). A swap the audio thread has already made comes first.
  if (FState = psPlaying) or (FState = psPaused) then
    UpdateGapless;
  if Assigned(FOnStopAfterChange) then
    FOnStopAfterChange(Self);
end;

function TPlaybackManager.GaplessNextPath: string;
var
  Next: PQueueItem;
begin
  if ResolveGaplessNext(Next) then
    Result := Next^.FilePath
  else
    Result := '';
end;

procedure TPlaybackManager.TrackEnded;
var
  NextIdx, NextId: Integer;
begin
  if not FStopAfterCurrent then
  begin
    PlayNext(False);
    Exit;
  end;

  // The track that would have been next, as PlayNext would choose it
  NextIdx := -1;
  if (FCurrentIndex >= 0) and (FCurrentIndex < FPlayQueue.Count) then
  begin
    if FRepeatMode = rmOne then
      NextIdx := FCurrentIndex
    else if FCurrentIndex + 1 < FPlayQueue.Count then
      NextIdx := FCurrentIndex + 1
    else if (FRepeatMode = rmAll) and (FShuffleMode = smOff) then
      NextIdx := 0;
  end;
  NextId := 0;
  if NextIdx >= 0 then
    NextId := PQueueItem(FPlayQueue[NextIdx])^.TrackId;

  FStopAfterCurrent := False;
  Stop;
  if Assigned(FOnStopAfterChange) then
    FOnStopAfterChange(Self);
  if Assigned(FOnStoppedAfter) then
    FOnStoppedAfter(NextId);
end;

procedure TPlaybackManager.PlayNext(ForceUserClick: Boolean = False);
begin
  if FPlayQueue.Count = 0 then
  begin
    Stop;
    Exit;
  end;

  if (FRepeatMode = rmOne) and (not ForceUserClick) then
  begin
    AttemptPlayCurrent;
    Exit;
  end;

  if FCurrentIndex + 1 < FPlayQueue.Count then
  begin
    FCurrentIndex := FCurrentIndex + 1;
    AttemptPlayCurrent;
  end
  else if FRepeatMode = rmAll then
  begin
    // INFINITE SHUFFLE: Re-roll the random queue for the next loop
    if FShuffleMode <> smOff then
      RebuildPlayQueue(0);

    FCurrentIndex := 0;
    AttemptPlayCurrent;
  end
  else
    Stop;
end;

procedure TPlaybackManager.PlayPrev;
begin
  if FPlayQueue.Count = 0 then
  begin
    Stop;
    Exit;
  end;

  if (GetProgress * GetDuration) > 3.0 then
    AttemptPlayCurrent
  else if FCurrentIndex - 1 >= 0 then
  begin
    FCurrentIndex := FCurrentIndex - 1;
    AttemptPlayCurrent;
  end
  else if FRepeatMode = rmAll then
  begin
    FCurrentIndex := FPlayQueue.Count - 1;
    AttemptPlayCurrent;
  end
  else
  begin
    FCurrentIndex := 0;
    AttemptPlayCurrent;
  end;
end;

procedure TPlaybackManager.RestartCurrent;
var
  Prog: Double;
  WasPaused: Boolean;
  Item: PQueueItem;
begin
  if (FState = psPlaying) or (FState = psPaused) then
  begin
    ConsumePendingTrackSwap;
    Prog      := GetProgress;
    WasPaused := (FState = psPaused);
    Item      := GetCurrentItem;

    if Assigned(Item) then
    begin
      // Direct assignment bypasses the OnStateChange broadcast
      FState              := psStopped;
      FQueuedNextFilePath := '';
      FQueuedNextTrackId  := 0;
      FAudioEngine.Stop;

      // Only check that the drive is there (no disk access, so a drive
      // that fell asleep during a long pause does not freeze the UI). The
      // audio thread opens the file; a deleted file is reported by it.
      if not IsDrivePresent(Item^.FilePath) then
      begin
        Stop;
        Exit;
      end;

      PrepareEngineForTrack(Item^.FilePath);
      try
        FAudioEngine.Play(Item^.FilePath, FConfig.DeviceID);

        if WasPaused then
        begin
          FAudioEngine.Pause;
          FState := psPaused;
        end
        else
        begin
          FState := psPlaying;
        end;

        if Prog > 0.0 then
          FAudioEngine.Seek(Prog);

        UpdateGapless;
      except
        on E: Exception do
        begin
          Stop;
          AddLog(SafeFormat(FMT_LOG_DEVICE_SETTINGS_FAILED, [E.Message]), False, True);
          ALMessageDlg(TITLE_AUDIO_DEVICE_ERROR, SafeFormat(FMT_MSG_DEVICE_SETTINGS_FAILED, [E.Message]), [mbOK], mbOK, mkError);
        end;
        else
        begin
          Stop;
          AddLog(SafeFormat(FMT_LOG_DEVICE_SETTINGS_FAILED, [LOG_REASON_UNKNOWN]), False, True);
          ALMessageDlg(TITLE_AUDIO_DEVICE_ERROR, MSG_DEVICE_SETTINGS_FAILED, [mbOK], mbOK, mkError);
        end;
      end;
    end;
  end;
end;

procedure TPlaybackManager.EnterMaintenance;
begin
  // A track that is still being opened in the background is
  // cancelled and restarted from the beginning by ExitMaintenance
  if FOpenPending and (FState = psStopped) then
  begin
    CancelBackgroundIO;
    FOrigState           := psPlaying;
    FMaintenanceProgress := 0.0;
    FState               := psMaintenance;
    Exit;
  end;

  if (FState = psPlaying) or (FState = psPaused) then
  begin
    ConsumePendingTrackSwap;
    FOrigState           := FState;
    FMaintenanceProgress := GetProgress;
    FQueuedNextFilePath  := '';
    FQueuedNextTrackId   := 0;

    FAudioEngine.Stop;
    FState := psMaintenance;
  end;
end;

procedure TPlaybackManager.ExitMaintenance;
var
  Item: PQueueItem;
begin
  if FState <> psMaintenance then
    Exit;

  Item := GetCurrentItem;
  // Only checks that the drive is there, as RestartCurrent does (no
  // disk access: after a long pause the drive may be asleep, and FileExists
  // would freeze the window until it woke). The audio thread opens the file and
  // reports a file that is gone.
  if Assigned(Item) and IsDrivePresent(Item^.FilePath) then
  begin
    PrepareEngineForTrack(Item^.FilePath);
    try
      FAudioEngine.Play(Item^.FilePath, FConfig.DeviceID);

      if FOrigState = psPaused then
      begin
        FAudioEngine.Pause;
        FState := psPaused;
      end
      else
      begin
        FState := psPlaying;
      end;

      if FMaintenanceProgress > 0.0 then
        FAudioEngine.Seek(FMaintenanceProgress);

      UpdateGapless;
    except
      Stop;
    end;
  end
  else
    Stop;
end;

procedure TPlaybackManager.RetryCurrent;
begin
  AttemptPlayCurrent;
end;

function TPlaybackManager.IsLowRateRaised(ARate: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(FLowRaised) do
    if FLowRaised[I] = ARate then
      Exit(True);
end;

function TPlaybackManager.RaiseRefusedLowRate(ARate: Integer; AIsDSD: Boolean): Boolean;
var
  I: Integer;
  IsLow: Boolean;
begin
  Result := False;
  if AIsDSD then
    Exit;
  IsLow := False;
  for I := 0 to High(LOW_SOURCE_RATES) do
    if LOW_SOURCE_RATES[I] = ARate then
      IsLow := True;
  // a rate that was raised already and is refused again cannot be helped here
  if (not IsLow) or IsLowRateRaised(ARate) then
    Exit;
  SetLength(FLowRaised, Length(FLowRaised) + 1);
  FLowRaised[High(FLowRaised)] := ARate;
  Result := True;
end;

procedure TPlaybackManager.SetToneControl(const State: TToneState);
begin
  FConfig.ToneDirect   := State.DirectMode;
  FConfig.ToneBassDB   := State.BassDB;
  FConfig.ToneLowMidDB    := State.LowMidDB;
  FConfig.ToneMidDB    := State.MidDB;
  FConfig.ToneHighMidDB    := State.HighMidDB;
  FConfig.ToneTrebleDB := State.TrebleDB;
  FConfig.ToneBassHz   := State.BassHz;
  FConfig.ToneLowMidHz    := State.LowMidHz;
  FConfig.ToneMidHz    := State.MidHz;
  FConfig.ToneHighMidHz    := State.HighMidHz;
  FConfig.ToneTrebleHz := State.TrebleHz;
  FConfig.ToneLowMidWidth  := State.LowMidWidth;
  FConfig.ToneMidWidth     := State.MidWidth;
  FConfig.ToneHighMidWidth := State.HighMidWidth;

  if Assigned(FAudioEngine) then
    FAudioEngine.SetToneControl(ToneForEngine(State));
end;

{ the tone settings as the engine gets them: off while the equalizer is on }
function TPlaybackManager.ToneForEngine(const AState: TToneState): TToneState;
begin
  Result := AState;
  if FEqOn then Result.DirectMode := True;
end;

procedure TPlaybackManager.SetEqualizer(const AProfile: TEqProfile; AOn: Boolean; const AName: string);
var
  T: TToneState;
begin
  FEqProfile := AProfile;
  EqSanitize(FEqProfile);
  FEqOn   := AOn;
  FEqName := AName;
  if not Assigned(FAudioEngine) then Exit;
  FAudioEngine.SetEqualizer(FEqProfile, FEqOn);
  { the tone control leaves or comes back with it }
  T := Default(TToneState);
  T.DirectMode   := FConfig.ToneDirect;
  T.BassDB       := FConfig.ToneBassDB;
  T.LowMidDB     := FConfig.ToneLowMidDB;
  T.MidDB        := FConfig.ToneMidDB;
  T.HighMidDB    := FConfig.ToneHighMidDB;
  T.TrebleDB     := FConfig.ToneTrebleDB;
  T.BassHz       := FConfig.ToneBassHz;
  T.LowMidHz     := FConfig.ToneLowMidHz;
  T.MidHz        := FConfig.ToneMidHz;
  T.HighMidHz    := FConfig.ToneHighMidHz;
  T.TrebleHz     := FConfig.ToneTrebleHz;
  T.LowMidWidth  := FConfig.ToneLowMidWidth;
  T.MidWidth     := FConfig.ToneMidWidth;
  T.HighMidWidth := FConfig.ToneHighMidWidth;
  FAudioEngine.SetToneControl(ToneForEngine(T));
end;

procedure TPlaybackManager.ToggleRepeat;
begin
  if FState <> psStopped then
    ConsumePendingTrackSwap;

  case FRepeatMode of
    rmOff: FRepeatMode := rmAll;
    rmAll: FRepeatMode := rmOne;
    rmOne: FRepeatMode := rmOff;
  end;
  if FState <> psStopped then
    UpdateGapless;
  if Assigned(FOnModeChange) then
    FOnModeChange(FRepeatMode, FShuffleMode);
end;

// The tags, cover and folder info of the started track are
// read on the I/O worker (no disk access on the UI thread at a track change).
// OnTrackChange fires when the result arrives (Update -> ProcessIOResults,
// normally within one 50 ms timer tick). Playback itself is not delayed.
procedure TPlaybackManager.TriggerTrackChange;
var
  Item: PQueueItem;
begin
  Item := GetCurrentItem;
  if not Assigned(Item) then
    Exit;

  Inc(FMetaGeneration);
  FMetaPending   := True;
  FMetaIsRefresh := False;
  FCurrentMeta   := Default(TAudioMetadata);
  if Assigned(FIOWorker) then
    FIOWorker.RequestMeta(FMetaGeneration, Item^.FilePath);

  if Assigned(FOnBackgroundRequest) then
    FOnBackgroundRequest(Self);
end;

procedure TPlaybackManager.RefreshTrackInfo;
var
  Item: PQueueItem;
begin
  // A track change's info is on its way: it is read from the file anew anyway
  if FMetaPending and (not FMetaIsRefresh) then
    Exit;

  Item := GetCurrentItem;
  if (not Assigned(Item)) or (not Assigned(FIOWorker)) then
    Exit;

  // A newer generation: an older refresh still under way is ignored
  Inc(FMetaGeneration);
  FMetaPending   := True;
  FMetaIsRefresh := True;
  FIOWorker.RequestMeta(FMetaGeneration, Item^.FilePath);

  if Assigned(FOnBackgroundRequest) then
    FOnBackgroundRequest(Self);
end;

// Second half of TriggerTrackChange (UI thread)
procedure TPlaybackManager.ApplyTrackInfo(const AFilePath: string; AFound: Boolean;
  const AMeta: TAudioMetadata);
var
  Item: PQueueItem;
begin
  Item := GetCurrentItem;
  if not Assigned(Item) then
  begin
    FMetaPending := False;
    Exit;
  end;

  // The current track changed meanwhile (without a new request): read it again
  if not SameText(Item^.FilePath, AFilePath) then
  begin
    TriggerTrackChange;
    Exit;
  end;

  FMetaPending := False;
  if AFound then
    FCurrentMeta := AMeta
  else
    FCurrentMeta := Default(TAudioMetadata);

  // A RefreshTrackInfo result only updates what is shown
  if FMetaIsRefresh then
  begin
    FMetaIsRefresh := False;
    if Assigned(FOnTrackInfoRefreshed) then
      FOnTrackInfoRefreshed(Item^, FCurrentMeta);
  end
  else if Assigned(FOnTrackChange) then
    FOnTrackChange(Item^, FCurrentMeta);

  // The manager only needs the tags; the cover bytes live in the UI copy
  SetLength(FCurrentMeta.CoverData, 0);
  SetLength(FCurrentMeta.FolderCoverData, 0);

  // A gapless probe that arrived before the sample rate was known
  if FProbeDeferred then
  begin
    FProbeDeferred := False;
    if (FState = psPlaying) or (FState = psPaused) then
      UpdateGapless;
  end;
end;

procedure TPlaybackManager.ClearGaplessPreload;
begin
  // Also drop a gapless probe that is still running
  Inc(FGaplessGeneration);
  FProbePath    := '';
  FProbeTrackId := 0;

  FQueuedNextFilePath := '';
  FQueuedNextTrackId  := 0;
  if Assigned(FAudioEngine) then
    FAudioEngine.SetNextFile('');
end;

// =============================================================================
// Central handler for WasTrackSwapped.
// 1. Called from Update() on the main timer, AND called before any queue
//    mutation (SyncQueue, ToggleShuffle, ToggleRepeat, UpdateGapless) so a
//    swap that already occurred on the audio thread is never overwritten!
// 2. Resolves the new index by FQueuedNextTrackId first, then searches forward
//    from FCurrentIndex by FQueuedNextFilePath so duplicate tracks in a queue
//    never jump backwards to an earlier copy!
// =============================================================================
function TPlaybackManager.ConsumePendingTrackSwap: Boolean;
var
  I, SearchIdx, CandidateIdx: Integer;
  FoundMatch: Boolean;
  Item: PQueueItem;
begin
  Result := False;
  if (not Assigned(FAudioEngine)) or (not FAudioEngine.WasTrackSwapped) then
    Exit;

  Result       := True;
  CandidateIdx := FCurrentIndex;
  if FRepeatMode = rmOne then
    { Do nothing, index stays the same }
  else if FCurrentIndex + 1 < FPlayQueue.Count then
    CandidateIdx := FCurrentIndex + 1
  else if FRepeatMode = rmAll then
    CandidateIdx := 0;

  FoundMatch := False;

  // 1. Check if CandidateIdx already matches the exact TrackId or FilePath
  if (CandidateIdx >= 0) and (CandidateIdx < FPlayQueue.Count) then
  begin
    if (FQueuedNextTrackId > 0) and
       (PQueueItem(FPlayQueue[CandidateIdx])^.TrackId = FQueuedNextTrackId) then
      FoundMatch := True
    else if (FQueuedNextTrackId = 0) and (FQueuedNextFilePath <> '') and
            SameText(PQueueItem(FPlayQueue[CandidateIdx])^.FilePath, FQueuedNextFilePath) then
      FoundMatch := True;
  end;

  // 2. Search by TrackId, forward (wrapping) from FCurrentIndex.
  // The same library track queued twice shares one TrackId,
  // so searching from index 0 would jump back to the earlier copy.
  if (not FoundMatch) and (FQueuedNextTrackId > 0) and (FPlayQueue.Count > 0) then
  begin
    for I := 1 to FPlayQueue.Count do
    begin
      SearchIdx := (Max(0, FCurrentIndex) + I) mod FPlayQueue.Count;
      if PQueueItem(FPlayQueue[SearchIdx])^.TrackId = FQueuedNextTrackId then
      begin
        CandidateIdx := SearchIdx;
        FoundMatch   := True;
        Break;
      end;
    end;
  end;

  // 3. Fallback: Search forward from FCurrentIndex by FilePath
  if (not FoundMatch) and (FQueuedNextFilePath <> '') and (FPlayQueue.Count > 0) then
  begin
    for I := 1 to FPlayQueue.Count do
    begin
      SearchIdx := (Max(0, FCurrentIndex) + I) mod FPlayQueue.Count;
      if SameText(PQueueItem(FPlayQueue[SearchIdx])^.FilePath, FQueuedNextFilePath) then
      begin
        CandidateIdx := SearchIdx;
        Break;
      end;
    end;
  end;

  FCurrentIndex       := CandidateIdx;
  FQueuedNextFilePath := '';
  FQueuedNextTrackId  := 0;

  Item := GetCurrentItem;
  if Assigned(Item) then
  begin
    AddLog(SafeFormat(FMT_LOG_OPENING_TRACK, [ExtractFileName(Item^.FilePath)]));
  end;

  TriggerTrackChange;
end;

// Selects the next gapless candidate (UI thread). Returns False
// (after disabling gapless preload) when there is no usable next track.
function TPlaybackManager.ResolveGaplessNext(out ANextItem: PQueueItem): Boolean;
begin
  Result := NextInQueue(ANextItem);

  // Do not pre-open a next file that is locked by the tagger
  if Result and Assigned(FileLockRegistry) and
     FileLockRegistry.IsFileBusy(ANextItem^.FilePath) then
  begin
    ANextItem := nil;
    Result    := False;
  end;
end;

// The track the queue lets follow the current one by itself, whether or not
// its file can be opened right now
function TPlaybackManager.FollowingPath: string;
var
  It: PQueueItem;
begin
  if NextInQueue(It) and (It <> nil) then Result := It^.FilePath else Result := '';
end;

function TPlaybackManager.NextInQueue(out ANextItem: PQueueItem): Boolean;
var
  NextIdx: Integer;
begin
  Result    := False;
  ANextItem := nil;

  // Out of bounds memory shield
  if (FCurrentIndex < 0) or
     (FCurrentIndex >= FPlayQueue.Count) or
     (FPlayQueue.Count = 0) then
    Exit;

  // The playing track is to be the last one: nothing follows without a gap
  if FStopAfterCurrent then
    Exit;

  if FRepeatMode = rmOne then
    NextIdx := FCurrentIndex
  else if FCurrentIndex + 1 < FPlayQueue.Count then
    NextIdx := FCurrentIndex + 1
  else if FRepeatMode = rmAll then
  begin
    // INFINITE SHUFFLE SAFETY:
    // If shuffle is ON, disable gapless for the final track so PlayNext can reshuffle
    if FShuffleMode <> smOff then
      Exit
    else
      NextIdx := 0;
  end
  else
    Exit;

  ANextItem := PQueueItem(FPlayQueue[NextIdx]);
  Result    := Assigned(ANextItem);
end;

// First half of the gapless preload (UI thread). The existence
// check and tag read of the next file run on the I/O worker; the engine keeps
// its current "next" (and FQueuedNext* keep describing it) until
// ApplyGaplessProbe replaces it.
procedure TPlaybackManager.UpdateGapless;
var
  NextItem   : PQueueItem;
  CurItem    : PQueueItem;
  PrepParams : TNextPrepareParams;
  WantPrep   : Boolean;
begin
  if not Assigned(FAudioEngine) then
    Exit;

  // If the audio thread already swapped to the next track
  // before Update() polled it, advance FCurrentIndex first!
  if (FState = psPlaying) or (FState = psPaused) then
    ConsumePendingTrackSwap;

  Inc(FGaplessGeneration);
  FProbePath       := '';
  FProbeTrackId    := 0;
  FGaplessBusyPath := '';

  if not ResolveGaplessNext(NextItem) then
  begin
    FQueuedNextFilePath := '';
    FQueuedNextTrackId  := 0;
    FAudioEngine.SetNextFile('');
    // A track follows, but the tag writer has its file: Update prepares it
    // once the file is let go
    if NextInQueue(NextItem) then
      FGaplessBusyPath := NextItem^.FilePath;
    Exit;
  end;

  FProbePath    := NextItem^.FilePath;
  FProbeTrackId := NextItem^.TrackId;

  // Let the worker also build the next track's source (with the
  // current play thread's settings), so ApplyGaplessProbe does no disk access.
  // The sample rate is 0 while the current track's info is still pending.
  CurItem  := GetCurrentItem;
  WantPrep := Assigned(CurItem) and FAudioEngine.GetNextPrepareParams(PrepParams);
  if Assigned(CurItem) then
    FIOWorker.RequestProbe(FGaplessGeneration, NextItem^.FilePath, WantPrep, PrepParams,
      FCurrentMeta.SampleRate, IsDSDFile(CurItem^.FilePath))
  else
    FIOWorker.RequestProbe(FGaplessGeneration, NextItem^.FilePath, False, PrepParams,
      0, False);
end;

// Second half of the gapless preload (UI thread)
// APrep = the source the I/O worker built (Source may be nil).
// Handed to the engine when it is used; otherwise the caller frees it.
procedure TPlaybackManager.ApplyGaplessProbe(const AFilePath: string; AFound: Boolean;
  ASampleRate: Integer; var APrep: TPreparedNext);
var
  NextItem: PQueueItem;
  CurItem: PQueueItem;
  PrevQueuedPath: string;
  PrevQueuedId: Integer;
  Accepted: Boolean;
begin
  if not Assigned(FAudioEngine) then
    Exit;

  // The queue may have changed while the file was being probed: make sure the
  // probed file is still the next track, otherwise start a new probe
  if (not ResolveGaplessNext(NextItem)) or
     (not SameText(NextItem^.FilePath, AFilePath)) or
     (NextItem^.TrackId <> FProbeTrackId) then
  begin
    UpdateGapless;
    Exit;
  end;

  CurItem := GetCurrentItem;
  if (not Assigned(CurItem)) or (not AFound) or
     (IsDSDFile(NextItem^.FilePath) <> IsDSDFile(CurItem^.FilePath)) or
     (ASampleRate <> FCurrentMeta.SampleRate) then
  begin
    // Say why the next change is not gapless (once per pair)
    if Assigned(CurItem) and AFound and
       (FGaplessLogKey <> CurItem^.FilePath + '|' + NextItem^.FilePath) then
    begin
      FGaplessLogKey := CurItem^.FilePath + '|' + NextItem^.FilePath;
      if IsDSDFile(NextItem^.FilePath) <> IsDSDFile(CurItem^.FilePath) then
        AddLog(SafeFormat(FMT_LOG_GAPLESS_DSD_PCM, [ExtractFileName(NextItem^.FilePath)]))
      else if IsDSDFile(NextItem^.FilePath) then
        AddLog(SafeFormat(FMT_LOG_GAPLESS_DSD_RATE, [ExtractFileName(NextItem^.FilePath)]))
      else
        AddLog(SafeFormat(FMT_LOG_GAPLESS_RATE, [ExtractFileName(NextItem^.FilePath),
          FormatRateKHz(ASampleRate), FormatRateKHz(FCurrentMeta.SampleRate)]));
    end;

    FQueuedNextFilePath := '';
    FQueuedNextTrackId  := 0;
    FAudioEngine.SetNextFile('');
    Exit;
  end;

  // What the engine currently holds as its "next" track; needed to resolve a
  // swap that happened while the probe was running (see below)
  PrevQueuedPath := FQueuedNextFilePath;
  PrevQueuedId   := FQueuedNextTrackId;

  FQueuedNextFilePath := NextItem^.FilePath;
  FQueuedNextTrackId  := NextItem^.TrackId;

  // Hand over the source the I/O worker has built (no disk access
  // here). Without one (not built, failed, or built for an earlier play
  // thread) the engine builds it here.
  if Assigned(APrep.Source) and (APrep.StreamId = FAudioEngine.StreamId) then
    Accepted := FAudioEngine.SetPreparedNext(APrep)
  else
  begin
    FreePreparedNext(APrep);
    Accepted := FAudioEngine.SetNextFile(NextItem^.FilePath);
  end;

  if not Accepted then
  begin
    // The audio thread swapped to the previously queued track
    // before this call, so the track chosen here is stale and was rejected.
    // Restore the previous queued identity so the swap resolves to the track
    // that is really playing, consume it, and start a new probe once.
    FQueuedNextFilePath := PrevQueuedPath;
    FQueuedNextTrackId  := PrevQueuedId;
    if ConsumePendingTrackSwap and (not FInGaplessRetry) then
    begin
      FInGaplessRetry := True;
      try
        UpdateGapless;
      finally
        FInGaplessRetry := False;
      end;
    end;
  end;
end;

procedure TPlaybackManager.Pause;
var
  Item: PQueueItem;
begin
  if FState = psPlaying then
  begin
    FAudioEngine.Pause;
    SetState(psPaused);

    Item := GetCurrentItem;
    if Assigned(Item) then
      AddLogMeasure(SafeFormat(FMT_LOG_PAUSED, [ExtractFileName(Item^.FilePath)]));
  end;
end;

procedure TPlaybackManager.Resume;
var
  Item: PQueueItem;
begin
  if FState = psPaused then
  begin
    FAudioEngine.Resume;
    SetState(psPlaying);

    Item := GetCurrentItem;
    if Assigned(Item) then
      AddLogMeasure(SafeFormat(FMT_LOG_RESUMED, [ExtractFileName(Item^.FilePath)]));
  end;
end;

procedure TPlaybackManager.Stop;
begin
  // Drop a track that is still being opened / probed
  CancelBackgroundIO;

  FState              := psStopped;
  FOpenPaused         := False;
  FQueuedNextFilePath := '';
  FQueuedNextTrackId  := 0;
  FCurrentMeta        := Default(TAudioMetadata);

  FAudioEngine.Stop;
  FCurrentIndex := -1;

  if Assigned(FOnStateChange) then
    FOnStateChange(psStopped);
end;

procedure TPlaybackManager.Seek(Percent: Double);
begin
  if Percent < 0.0 then
    Percent := 0.0;

  if Percent > 0.999 then
    Percent := 0.999;

  if FState <> psStopped then
    FAudioEngine.Seek(Percent);
end;

procedure TPlaybackManager.SetVolume(Vol: Integer);
begin
  if not Assigned(FAudioEngine) then
    Exit;

  if FConfig.VolumeLocked then
    FAudioEngine.SetVolume(1000)
  else
    FAudioEngine.SetVolume(Vol);
end;

function TPlaybackManager.GetProgress: Double;
begin
  if Assigned(FAudioEngine) then
    Result := FAudioEngine.GetProgress
  else
    Result := 0.0;
end;

function TPlaybackManager.GetDuration: Double;
begin
  if Assigned(FAudioEngine) then
    Result := FAudioEngine.GetDuration
  else
    Result := 0.0;
end;

// Drive keep-alive targets (UI thread, called from Update).
// Active while playing, and while paused up to KEEPALIVE_PAUSE_LIMIT_MS; then
// the drives may sleep. Only when the targets change are they handed over.
procedure TPlaybackManager.UpdateKeepAlive;
const
  KEEPALIVE_PAUSE_LIMIT_MS = 30 * 60 * 1000;  // 30 minutes
var
  Want: Boolean;
  Item, NextItem: PQueueItem;
  CurPath, NextPath, Lost: string;
begin
  Want := FConfig.KeepDrivesAwake and ((FState = psPlaying) or (FState = psPaused));

  if FState = psPaused then
  begin
    if FPauseStartTick = 0 then
      FPauseStartTick := GetTickCount64;
    if GetTickCount64 - FPauseStartTick > KEEPALIVE_PAUSE_LIMIT_MS then
      Want := False;
  end
  else
    FPauseStartTick := 0;

  CurPath  := '';
  NextPath := '';
  if Want then
  begin
    Item := GetCurrentItem;
    if Assigned(Item) then
      CurPath := Item^.FilePath;
    // The next track by queue / repeat / shuffle, also when it cannot be
    // played gaplessly (e.g. another sample rate) and may be on another drive
    if ResolveGaplessNext(NextItem) then
      NextPath := NextItem^.FilePath;
  end;

  // Log once when a drive cannot be reached / is back
  if Assigned(FKeepAlive) then
  begin
    if Want then
      Lost := FKeepAlive.LostDrive
    else
      Lost := FKeepAliveLost;  // stopped / option off: nothing to report

    if Lost <> FKeepAliveLost then
    begin
      if Lost <> '' then
        AddWarning(SafeFormat(FMT_LOG_KEEPALIVE_LOST, [Lost]))
      else
        AddLog(SafeFormat(FMT_LOG_KEEPALIVE_BACK, [FKeepAliveLost]));
      FKeepAliveLost := Lost;
    end;

    if not Want then
      FKeepAliveLost := '';
  end;

  if (CurPath = FKeepAliveCurrent) and (NextPath = FKeepAliveNext) then
    Exit;

  FKeepAliveCurrent := CurPath;
  FKeepAliveNext    := NextPath;

  // A thread that cannot be created (out of resources) must
  // not raise from the UI timer: log once, playback goes on without it
  if (not Assigned(FKeepAlive)) and (not FKeepAliveFailed) and
     ((CurPath <> '') or (NextPath <> '')) then
  begin
    try
      FKeepAlive := TDriveKeepAlive.Create;
    except
      on E: Exception do
      begin
        FKeepAlive       := nil;
        FKeepAliveFailed := True;
        AddLog(SafeFormat(FMT_LOG_KEEPALIVE_START_FAILED, [E.Message]), False, True);
      end;
    end;
  end;

  if Assigned(FKeepAlive) then
    FKeepAlive.SetTargets(CurPath, NextPath);
end;

procedure TPlaybackManager.Update;
var
  WasPaused: Boolean;
  FailedIndex: Integer;
  FailedItem: PQueueItem;
  LocalErrType: TAudioErrorType;
  LocalErrMsg: string;
  LocalErrDetail: string;
  LocalFailRate: Integer;
  LocalFailIsDSD: Boolean;
begin
  // Finish background requests first (also while stopped,
  // because a track that is being opened is still in psStopped)
  ProcessIOResults;

  // Hand the current / next track to the drive keep-alive
  UpdateKeepAlive;

  if (FState = psStopped) or (FState = psMaintenance) then
    Exit;

  if FAudioEngine.HasError then
  begin
    // Capture the error details BEFORE calling Stop (which frees the thread)
    LocalErrType   := FAudioEngine.GetErrorType;
    LocalErrMsg    := FAudioEngine.GetErrorMessage;
    LocalErrDetail := FAudioEngine.GetErrorDetail;
    LocalFailRate  := FAudioEngine.GetFailedSampleRate;

    FailedIndex := FCurrentIndex;
    // What kind of track failed, also taken before the stop
    FailedItem     := GetCurrentItem;
    LocalFailIsDSD := Assigned(FailedItem) and IsDSDFile(FailedItem^.FilePath);

    Stop;
    Screen.Cursor := crDefault;

    // The dialogs open from the message loop (ShowEngineErrorAsync),
    // not here inside the UI timer: the timer would keep firing during the modal
    // dialog and run Update and the rest of the UI tick again while this call
    // was still in progress.
    if (LocalErrType = aeSampleRateUnsupported) and RaiseRefusedLowRate(LocalFailRate, LocalFailIsDSD) then
    begin
      // a low rate the device does not take: played again, raised
      FCurrentIndex := FailedIndex;
      AddLog(SafeFormat(FMT_LOG_LOW_RATE_RAISED, [FormatRateKHz(LocalFailRate),
        FormatRateKHz(LowRateTarget(LocalFailRate))]));
      Application.QueueAsyncCall(@ShowEngineErrorAsync, Ord(eedRetryRaised));
    end
    else if LocalErrType = aeSampleRateUnsupported then
    begin
      FCurrentIndex     := FailedIndex;
      FPendingFailRate  := LocalFailRate;
      FPendingFailIsDSD := LocalFailIsDSD;
      Application.QueueAsyncCall(@ShowEngineErrorAsync, Ord(eedSampleRate));
    end
    else
    begin
      AddLog(LOG_PREFIX_ENGINE_FATAL + LocalErrMsg, False, True);
      // Exception class, message and place (unexpected errors only)
      if LocalErrDetail <> '' then
        AddLog(SafeFormat(FMT_LOG_ENGINE_ERROR_DETAIL, [LocalErrDetail]), False, True);
      FPendingErrMsg := LocalErrMsg;
      Application.QueueAsyncCall(@ShowEngineErrorAsync, Ord(eedMessage));
    end;

    Exit;
  end;

  // Bulletproof Gapless Index & UI Update
  if ConsumePendingTrackSwap then
  begin
    UpdateGapless;
  end
  else if FAudioEngine.HasFinished then
  begin
    { the play thread plays a track's last buffers out even while paused:
      the next one then starts paused, not playing }
    WasPaused := FState = psPaused;
    TrackEnded;
    if WasPaused and FOpenPending then FOpenPaused := True;
  end
  // The tag writer has let the next track's file go: it is prepared now
  else if (FGaplessBusyPath <> '') and
          not (Assigned(FileLockRegistry) and FileLockRegistry.IsFileBusy(FGaplessBusyPath)) then
    UpdateGapless;
end;

// Opens the engine error dialog queued by Update, from the message
// loop. FOnSampleRateError is nil during shutdown; Destroy removes a call that
// is still queued.
procedure TPlaybackManager.ShowEngineErrorAsync(Data: PtrInt);
begin
  case TEngineErrorDialog(Data) of
    eedSampleRate:
      if Assigned(FOnSampleRateError) then
        FOnSampleRateError(FPendingFailRate, FPendingFailIsDSD);
    eedMessage:
      ALMessageDlg(TITLE_PLAYBACK_ERROR, FPendingErrMsg, [mbOK], mbOK, mkError);
    eedRetryRaised:
      AttemptPlayCurrent;
  end;
end;

procedure TPlaybackManager.GetQueueSnapshot(Dest: TStrings; out CurrentIdx: Integer);
var
  I: Integer;
  Item: PQueueItem;
begin
  Dest.Clear;
  CurrentIdx := FCurrentIndex;

  for I := 0 to FPlayQueue.Count - 1 do
  begin
    Item := PQueueItem(FPlayQueue[I]);
    Dest.Add(Format('[%d] %s', [I, ExtractFileName(Item^.FilePath)]));
  end;
end;

procedure TPlaybackManager.PrepareEngineForTrack(const AFilePath: string);
var
  Maps    : array of TRateMap;
  I       : Integer;
  ToneCfg : TToneState;
  Dsd44, Dsd48: Integer;
begin
  Maps := nil;

  // another device may take the low rates
  if FLowRaisedDevice <> IntToStr(FConfig.OutputApi) + '|' + FConfig.DeviceID then
  begin
    FLowRaised       := nil;
    FLowRaisedDevice := IntToStr(FConfig.OutputApi) + '|' + FConfig.DeviceID;
  end;
  // ... and a DSD rate it refused is asked of it again when the device or a
  // target rate was changed (the user wants it tried)
  if FDsdCapKey <> SafeFormat('%d|%s|%d|%d', [FConfig.OutputApi, FConfig.DeviceID,
       FConfig.TargetSampleRate44, FConfig.TargetSampleRate48]) then
  begin
    FDsdCap    := 0;
    FDsdCapKey := SafeFormat('%d|%s|%d|%d', [FConfig.OutputApi, FConfig.DeviceID,
      FConfig.TargetSampleRate44, FConfig.TargetSampleRate48]);
  end;

  if FConfig.VolumeLocked then
    FAudioEngine.ReplayGainMode := 0
  else
    FAudioEngine.ReplayGainMode := FConfig.ReplayGainMode;

  FAudioEngine.RGTrackTags       := RG_TAGS_TRACK_GAIN;
  FAudioEngine.RGAlbumTags       := RG_TAGS_ALBUM_GAIN;
  FAudioEngine.RGTrackPeakTags   := RG_TAGS_TRACK_PEAK;
  FAudioEngine.RGAlbumPeakTags   := RG_TAGS_ALBUM_PEAK;

  FAudioEngine.UseDoP            := FConfig.UseDoP;
  FAudioEngine.OutputApi         := FConfig.OutputApi;
  FAudioEngine.AsioNativeDsd     := FConfig.AsioNativeDsd;
  FAudioEngine.ResampleQuality   := FConfig.ResampleQuality;

  FAudioEngine.DisableVolume     := FConfig.VolumeLocked;
  FAudioEngine.PreampDB          := FConfig.PreampDB;
  FAudioEngine.EnableSoftClipping:= FConfig.EnableSoftClipping;
  FAudioEngine.AutoHeadroom      := FConfig.AutoHeadroom;

  FAudioEngine.UpsamplePhase     := FConfig.UpsamplePhase;
  FAudioEngine.DownsamplePhase   := FConfig.DownsamplePhase;

  // Translate the UI Combobox Index into physical float values
  case FConfig.ResampleBandWidthIndex of
    1: FAudioEngine.ResampleBandWidth := VAL_BANDWIDTH_MED;  // Medium Roll-off
    2: FAudioEngine.ResampleBandWidth := VAL_BANDWIDTH_FAST; // Fast Roll-off
    else
      FAudioEngine.ResampleBandWidth := VAL_DEF_BANDWIDTH_FLOAT; // 0 = Slow Roll-off (Default)
  end;

  case FConfig.ResampleAntiAliasIndex of
    1: FAudioEngine.ResampleAntiAlias := VAL_ANTIALIAS_HIGH; // High Suppression
    2: FAudioEngine.ResampleAntiAlias := VAL_ANTIALIAS_STD;  // Standard Suppression
    else
      FAudioEngine.ResampleAntiAlias := VAL_DEF_ANTI_ALIAS_FLOAT; // 0 = Max Suppression (Default)
  end;

  FAudioEngine.UseHighResTimer  := FConfig.UseHighResTimer;
  FAudioEngine.OptimizeAffinity := FConfig.OptimizeAffinity;
  FAudioEngine.EnableMMCSS      := FConfig.EnableMMCSS;
  FAudioEngine.LeadSilenceMs    := FConfig.StartSilenceMs;

  ToneCfg.DirectMode := FConfig.ToneDirect;
  ToneCfg.BassDB     := FConfig.ToneBassDB;
  ToneCfg.LowMidDB      := FConfig.ToneLowMidDB;
  ToneCfg.MidDB      := FConfig.ToneMidDB;
  ToneCfg.HighMidDB      := FConfig.ToneHighMidDB;
  ToneCfg.TrebleDB   := FConfig.ToneTrebleDB;
  ToneCfg.BassHz     := FConfig.ToneBassHz;
  ToneCfg.LowMidHz      := FConfig.ToneLowMidHz;
  ToneCfg.MidHz      := FConfig.ToneMidHz;
  ToneCfg.HighMidHz      := FConfig.ToneHighMidHz;
  ToneCfg.TrebleHz   := FConfig.ToneTrebleHz;
  ToneCfg.LowMidWidth  := FConfig.ToneLowMidWidth;
  ToneCfg.MidWidth     := FConfig.ToneMidWidth;
  ToneCfg.HighMidWidth := FConfig.ToneHighMidWidth;

  FAudioEngine.SetToneControl(ToneForEngine(ToneCfg));
  FAudioEngine.SetEqualizer(FEqProfile, FEqOn);

  if IsDSDFile(AFilePath) then
  begin
    // The DSD buffer only for DSD that goes to the DAC as DSD
    // (DoP, native over ASIO): a dropout there is a pop (the DAC loses the
    // DSD stream). DSD converted to PCM is PCM from then on: the PCM buffer.
    FAudioEngine.BufferSizeMs     := DsdBufferFor(FConfig, AFilePath);
    FAudioEngine.DsdGainDB        := FConfig.DsdToPcmGain;
    FAudioEngine.DsdLowPassFilter := FConfig.DsdLowPassFilter;

    if DsdGoesOutAsDsd(FConfig.UseDoP, AFilePath) then
      FAudioEngine.ResamplePCM := False
    else if FConfig.DisableResampleForDSD then
      FAudioEngine.ResamplePCM := False
    else
      FAudioEngine.ResamplePCM := FConfig.ResamplePCM;
  end
  else
  begin
    FAudioEngine.BufferSizeMs := FConfig.PCMBufferMs;
    FAudioEngine.ResamplePCM  := FConfig.ResamplePCM;
  end;

  SetLength(Maps, 14 + Length(LOW_SOURCE_RATES));

  // 44.1 kHz Family
  Maps[0].InRate := 44100;   Maps[0].OutRate := FConfig.TargetSampleRate44;
  Maps[1].InRate := 88200;   Maps[1].OutRate := FConfig.TargetSampleRate44;
  Maps[2].InRate := 176400;  Maps[2].OutRate := FConfig.TargetSampleRate44;
  Maps[3].InRate := 352800;  Maps[3].OutRate := FConfig.TargetSampleRate44;
  Maps[4].InRate := 705600;  Maps[4].OutRate := FConfig.TargetSampleRate44; // DSD512 Decimated
  Maps[5].InRate := 1411200; Maps[5].OutRate := FConfig.TargetSampleRate44; // DSD1024 Decimated
  Maps[6].InRate := 2822400; Maps[6].OutRate := FConfig.TargetSampleRate44; // DSD64 Raw

  // 48 kHz Family
  Maps[7].InRate  := 48000;   Maps[7].OutRate  := FConfig.TargetSampleRate48;
  Maps[8].InRate  := 96000;   Maps[8].OutRate  := FConfig.TargetSampleRate48;
  Maps[9].InRate  := 192000;  Maps[9].OutRate  := FConfig.TargetSampleRate48;
  Maps[10].InRate := 384000;  Maps[10].OutRate := FConfig.TargetSampleRate48;
  Maps[11].InRate := 768000;  Maps[11].OutRate := FConfig.TargetSampleRate48;
  Maps[12].InRate := 1536000; Maps[12].OutRate := FConfig.TargetSampleRate48;
  Maps[13].InRate := 3072000; Maps[13].OutRate := FConfig.TargetSampleRate48;

  // The rates below 44.1 kHz (MP3 files hold them): none is a multiple of
  // 48 kHz, so they go with the 44.1 kHz setting, as SampleRateFamily says
  for I := 0 to High(LOW_SOURCE_RATES) do
  begin
    Maps[14 + I].InRate  := LOW_SOURCE_RATES[I];
    Maps[14 + I].OutRate := FConfig.TargetSampleRate44;
  end;

  // Never allow an OutRate of 0 Hz in the rate map!
  for I := 0 to High(Maps) do
  begin
    if (Maps[I].OutRate <= 0) or
       ((FConfig.BypassThreshold > 0) and (Maps[I].InRate >= FConfig.BypassThreshold)) then
      Maps[I].OutRate := Maps[I].InRate;
  end;

  // A DSD rate as the target: PCM files are converted to DSD by the engine
  // (ALPcmToDsdSource), at the rate of their family; the rates that are left
  // alone stay PCM. In the rate map such a target means "as it is" (a DSD file
  // converted to PCM is not resampled to it).
  Dsd44 := 0;
  Dsd48 := 0;
  if FConfig.ResamplePCM then
  begin
    Dsd44 := DsdTargetMultiple(FConfig.TargetSampleRate44);
    Dsd48 := DsdTargetMultiple(FConfig.TargetSampleRate48);
  end;
  if FDsdCap > 0 then
  begin
    Dsd44 := Min(Dsd44, FDsdCap - 1);
    Dsd48 := Min(Dsd48, FDsdCap - 1);
  end;
  for I := 0 to High(Maps) do
    if IsDsdTargetRate(Maps[I].OutRate) then
      Maps[I].OutRate := Maps[I].InRate;
  FAudioEngine.PcmToDsd44    := Dsd44;
  FAudioEngine.PcmToDsd48    := Dsd48;
  FAudioEngine.PcmToDsdBelow := FConfig.BypassThreshold;
  // What goes to the DAC as DSD gets the DSD buffer: a dropout there is a pop
  // (ResamplePCM is off here for a DSD file that is sent as DSD or excluded)
  if ((Dsd44 > 0) or (Dsd48 > 0)) and FAudioEngine.ResamplePCM then
    FAudioEngine.BufferSizeMs := Max(FConfig.PCMBufferMs, FConfig.DSDBufferMs);

  // With the resampler off, the low rates this device refused are still
  // raised, and nothing else is: every other rate goes out as it is
  if (not FConfig.ResamplePCM) and (Length(FLowRaised) > 0) and (not IsDSDFile(AFilePath)) then
  begin
    for I := 0 to High(Maps) do
      Maps[I].OutRate := Maps[I].InRate;
    for I := 0 to High(LOW_SOURCE_RATES) do
      if IsLowRateRaised(LOW_SOURCE_RATES[I]) then
        Maps[14 + I].OutRate := LowRateTarget(LOW_SOURCE_RATES[I]);
    FAudioEngine.ResamplePCM := True;
  end;

  FAudioEngine.SetRateMapping(Maps);

  AddLog(SafeFormat(FMT_LOG_OPENING_TRACK, [ExtractFileName(AFilePath)]));
end;

// Lets the owner keep its UI timer fast until the results are in
function TPlaybackManager.HasPendingIO: Boolean;
begin
  Result := FOpenPending or FMetaPending;
end;

function TPlaybackManager.GetSignalInfo: TSignalInfo;
var
  Ch: Integer;
begin
  if Assigned(FAudioEngine) then Result := FAudioEngine.GetSignalInfo
  else Result := Default(TSignalInfo);
  // a DSD rate this device refused is not asked of it again
  if Result.PcmToDsdCap > 0 then FDsdCap := Result.PcmToDsdCap;
  // the equalizer as it was asked for (the engine says whether it works)
  Result.EqWanted   := FEqOn;
  Result.EqName     := FEqName;
  Result.EqPreampDB := FEqProfile.PreampDB;
  { the filters that change the sound at the rate it works at }
  if Result.PcmToDsd then Result.EqFilters := EqWorkingFilters(FEqProfile, PCM_TO_DSD_INPUT_RATE)
  else if Result.OutRate > 0 then Result.EqFilters := EqWorkingFilters(FEqProfile, Result.OutRate)
  else Result.EqFilters := EqFilterCount(FEqProfile);
  { its crossfeed where it changes the sound: two channels of their own (a
    file of one channel made stereo is one sound), a rate it works at }
  Ch := Result.Channels;
  if Result.MonoSource then Ch := 1;
  if Result.PcmToDsd then
    Result.EqCrossfeed := EqCrossfeedFor(FEqProfile.Crossfeed, PCM_TO_DSD_INPUT_RATE, Ch)
  else
    Result.EqCrossfeed := EqCrossfeedFor(FEqProfile.Crossfeed, Result.OutRate, Ch);
end;

function TPlaybackManager.GetEngineStats: TAudioStats;
begin
  Result := Default(TAudioStats);
  if Assigned(FAudioEngine) then
  begin
    Result.IsPlaying         := FAudioEngine.IsPlaying;
    Result.BitDepth          := FAudioEngine.GetBitDepth;
    Result.Channels          := FAudioEngine.GetChannels;
    Result.InputRate         := FAudioEngine.GetInputRate;
    Result.OutputRate        := FAudioEngine.GetOutputRate;
    Result.BufferSizeMs      := FAudioEngine.BufferSizeMs;
    Result.AppliedReplayGain := FAudioEngine.GetAppliedReplayGain;
    Result.IsBitPerfect      := FAudioEngine.IsBitPerfect;
  end;
end;

class procedure TPlaybackManager.EnumerateDevices(List: TStrings; out DefaultIdx: Integer);
begin
  TAudioEngine.EnumerateDevices(List, DefaultIdx);
end;

class function TPlaybackManager.GetDeviceFriendlyName(const DeviceId: string): string;
begin
  Result := TAudioEngine.GetDeviceFriendlyName(DeviceId);
end;

end.
