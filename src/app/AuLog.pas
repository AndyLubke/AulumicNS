unit AuLog;

{ ==============================================================================
  AulumicNS - AuLog
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The application log of AulumicNS, without a
  window: the lines ("hh:nn:ss - [INFO]  ..."), the separate error
  history, the purge of old lines (the startup block stays), the engine's
  log events (WM_AUDIO_ENGINE_LOG) and the saved log: AulumicNSLog.txt when
  errors were logged, or at every exit when "Always save the log" is on, and
  beside it AulumicNSLog_errors_<date>_<time>.txt for each session that
  logged an error (a later session writes over the first file, never over
  these; the newest few are kept). The Log window (AuLogForm) shows Lines
  and listens to OnChanged.

  Threads: a line may be added from any thread (Add, AddWarning, AddMeasure,
  AddDetail, AddRawLine and the AddLog procedures). The lists belong to the
  main thread: a line from another thread waits in a list of its own, under
  the log's lock, until the main thread takes it - at its next call into the
  log, or from its message loop. OnChanged only ever comes on the main
  thread, and every other call (reading, saving, Clear, EngineMessage) is
  for the main thread alone. The lock is a leaf: nothing is called while it
  is held.
  =============================================================================}

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, Windows, uAppConsts;

const
  WM_AUDIO_ENGINE_LOG = WM_USER + 100;

type
  { the log events the audio engine posts }
  TAudioLogEvent = (
    alUnknown,
    alRecoveryTriggered,
    alWasapiInitFailed,
    alDeviceGhostTimeout,
    alBufferInvalidated,
    alEngineStarting,
    alEngineStopping,
    alGaplessLoadFailed,
    alWasapiFormatAccepted,
    alWasapiFormatDoP,
    alDeviceReopened,
    alStreamSource,          // source note for the next format line
    alPlayThreadStopTimeout, // see TAudioEngine.Stop (LParam = ms)
    // TPlayThread.CheckOutputHealth / LogStreamSummary (packed
    // 64-bit LParams, formatted in EngineMessage)
    alOutputDropout,
    alOutputStats,
    alOutputBufferShorter,   // LParam: asked ms (low 16 bits), taken ms (high 16 bits)
    alOutputNativeDsd,       // as alWasapiFormatDoP: native DSD over ASIO
    alOutputCloseSlow,       // LParam: ms Output.Close took (>= 500)
    alAsioTiedWindows,       // LParam: tied to the main thread (low 16 bits), others (high 16 bits)
    alTrackEndedEarly,       // packed 64-bit LParam: reached s (0..19), length s (20..39)
    alPcmToDsdLowered,       // LParam: the DSD rate PCM is converted to now, as a multiple of 44.1 kHz (0 = it stays PCM)
    alDamagedAudio           // packed 64-bit LParam: damaged frames so far (0..19), the second in the track (20..39)
  );

  TLogEventDef = record
    LogText: string;
    NeedsFormat: Boolean;
    IsError: Boolean;
  end;

const
  AUDIO_LOG_DEFS: array[TAudioLogEvent] of TLogEventDef = (
    (LogText: 'Unknown Event'; NeedsFormat: False; IsError: False),
    (LogText: 'Engine Recovery Sequence Started.'; NeedsFormat: False; IsError: True),
    (LogText: 'Output Init Failed. %s (HRESULT: %x)'; NeedsFormat: True; IsError: True),
    (LogText: 'CRITICAL: DAC stopped requesting data (Ghost Timeout).'; NeedsFormat: False; IsError: True),
    (LogText: 'Output Buffer Invalidated. %s (HRESULT: %x)'; NeedsFormat: True; IsError: True),
    (LogText: 'Output Engine Started.'; NeedsFormat: False; IsError: False),
    (LogText: 'Output Engine Stopped.'; NeedsFormat: False; IsError: False),
    (LogText: 'Gapless Load Failed: The next track is invalid or corrupted.'; NeedsFormat: False; IsError: True),
    (LogText: 'Output to DAC (PCM)'; NeedsFormat: False; IsError: False),
    (LogText: 'Output to DAC (DoP)'; NeedsFormat: False; IsError: False),
    (LogText: 'Audio device available again, playback resumed (after %d ms).'; NeedsFormat: True; IsError: False),
    (LogText: 'Stream source'; NeedsFormat: False; IsError: False),
    (LogText: 'The previous track did not stop within %d ms (drive or audio driver not responding). It was set aside; playback goes on.'; NeedsFormat: True; IsError: True),
    (LogText: 'Dropout at about %s in the track: the output buffer ran empty (%d in this stream).'; NeedsFormat: True; IsError: True),
    (LogText: 'Stream closed: %d dropout(s), at least %s buffered ahead, longest buffer fill %s.'; NeedsFormat: True; IsError: False),
    (LogText: 'The device does not take a buffer of %d ms at this rate; it plays with %d ms.'; NeedsFormat: True; IsError: False),
    (LogText: 'Output to DAC (native DSD)'; NeedsFormat: False; IsError: False),
    (LogText: 'Closing the output took %d ms (the audio driver let go of the device slowly).'; NeedsFormat: True; IsError: False),
    (LogText: 'The ASIO driver made windows on threads of its own: %d tied to the main window, %d to its host window.'; NeedsFormat: True; IsError: False),
    (LogText: 'The track ended at %s of %s: the file is incomplete or damaged.'; NeedsFormat: True; IsError: False),
    (LogText: 'The device refused the DSD rate: PCM is converted to %s instead.'; NeedsFormat: True; IsError: False),
    (LogText: 'Damaged audio at about %s in the track: played as silence (%d damaged part(s) in this file so far).'; NeedsFormat: True; IsError: True)
  );

const
  { the kind of a line (kept as the line's object in Lines) }
  LK_NORMAL = 0;      // shown and saved
  LK_DETAIL = 1;      // a measurement: saved; shown with LogDetailed
  LK_PLAIN  = 2;      // the plain form of a measurement: shown without LogDetailed, never saved

type
  { what the Log window shows of the log, besides the Detailed choice (the
    log itself and the file it is saved to are not touched by it) }
  TLogLevelFilter = (lfAll, lfWarnings, lfErrors);

  { TAppLog }

  { a finished line on its way into the log }
  TLogEntry = record
    DateLine: string;              // '' or the date line that goes in front
    Line: string;
    Kind: Integer;                 // LK_*
    IsError: Boolean;
    Raw: Boolean;                  // the line as it is: no kind, no purge
  end;

  TAppLog = class
  private
    FLines: TStringList;
    FErrors: TStringList;
    FHeadCount: Integer;
    { lines added on another thread than the main one wait here, under FLock,
      until the main thread takes them into FLines / FErrors }
    FLock: TRTLCriticalSection;
    FPending: array of TLogEntry;
    FTakeQueued: Boolean;          // the main thread has been told to take them
    FShown: TStringList;           // the lines the Log window shows (Shown)
    FVersion, FShownVersion: Integer;
    FShownDetailed: Boolean;
    FShownOf: Integer;             // the lines there would be without the filter
    FLevel: TLogLevelFilter;
    FPendingSourceNote: string;
    FOnChanged: TNotifyEvent;
    FErrorFile, FErrorDir: string; // the error log of this session, once it was saved
    function ErrorLogFile(const ADir: string): string;
    procedure PruneErrorLogs(const ADir: string);
    procedure Changed;
    procedure SetLevel(AValue: TLogLevelFilter);
    function GetLines: TStringList;
    procedure AddLine(const AMessage: string; ShowDate, IsError, IsWarning: Boolean; AKind: Integer);
    procedure Put(const AEntry: TLogEntry);
    procedure Store(const AEntry: TLogEntry);
    procedure TakePending(ATell: Boolean = True);
    procedure PendingArrived;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(const AMessage: string; ShowDate: Boolean = False; IsError: Boolean = False);
    procedure AddTimed(const AMessage: string; StartTick: QWord; ShowDate: Boolean = False; IsError: Boolean = False);
    procedure AddWarning(const AMessage: string; ShowDate: Boolean = False);
    procedure AddDetail(const AMessage: string);
    { a measurement: ADetailed is kept and saved always and shown in the Log
      window with LogDetailed; APlain ('' = nothing) is shown there without }
    procedure AddMeasure(const ADetailed: string; const APlain: string = '');
    { the lines for the Log window (see LogDetailed); Lines holds them all }
    function Shown: TStringList;
    { how many lines Shown would hold without the filter }
    function ShownOf: Integer;
    function FilterActive: Boolean;
    property Level: TLogLevelFilter read FLevel write SetLevel;
    { LogDetailed changed: the Log window reads its lines again }
    procedure ViewChanged;
    procedure AddRawLine(const ALine: string);
    procedure MarkHead;
    procedure Clear;
    function HasErrors: Boolean;
    function SaveToFileEx(const AFileName: string; out AErrorMsg: string): Boolean;
    { The saved log of this session in ADir. A session that logged an error
      writes two files: its own error log (a dated name, the same for every
      save of the session; the newest LOG_ERROR_FILES_KEPT of them stay) and
      LOG_FILE_NAME, the log of the latest save. A session without an error
      writes LOG_FILE_NAME alone, and nothing with AOnlyIfErrors. False when
      a file could not be written. }
    function SaveSession(const ADir: string; AOnlyIfErrors: Boolean): Boolean;
    { a message of the audio engine (WM_AUDIO_ENGINE_LOG: event, code) }
    procedure EngineMessage(AEvent: PtrInt; ACode: PtrInt);
    function FormatOutputLine(AEvent: TAudioLogEvent; ACode: Cardinal): string;
    { every line (main thread only, as everything that reads the log) }
    property Lines: TStringList read GetLines;
    property OnChanged: TNotifyEvent read FOnChanged write FOnChanged;
  end;

var
  { the Log window shows the measurements too: the summary of a stream that
    played without a dropout, pauses, the times of saving the library and of
    the start (Preferences > System). The log itself always holds
    them, and so does the file it is saved to. }
  LogDetailed: Boolean = False;

const
  LOG_FILE_NAME = 'AulumicNSLog.txt';   // the log of the latest save
  LOG_ERROR_FILES_KEPT = 10;            // error logs of sessions kept beside it

{ the name of a session's error log (AulumicNSLog_errors_<date>_<time>.txt);
  a log saved from the Log window has another name and is never taken for one }
function IsErrorLogName(const AName: string): Boolean;

{ a line that begins with a time (not an indented line, a date or a notice) }
function LogLineIsHead(const ALine: string): Boolean;
{ 0 information, 1 a warning, 2 an error }
function LogLineLevel(const ALine: string): Integer;

{ the procedures the other units call }
procedure AddLog(const AMessage: string; ShowDate: Boolean = False; IsError: Boolean = False); overload;
procedure AddLog(const AMessage: string; StartTick: QWord; ShowDate: Boolean = False; IsError: Boolean = False); overload;
procedure AddWarning(const AMessage: string; ShowDate: Boolean = False);
procedure AddLogDetail(const AMessage: string);
procedure AddLogMeasure(const ADetailed: string; const APlain: string = '');
procedure MarkLogHead;
{ writes the log next to the data (only when errors were logged, by default):
  TAppLog.SaveSession }
procedure SaveLog(OnlyIfErrors: Boolean = True);
function AppLog: TAppLog;
procedure FreeAppLog;

implementation

uses
  uAppStrings, uAudioUtils, uOSUtils;

var
  GLog: TAppLog = nil;

function AppLog: TAppLog;
begin
  if GLog = nil then GLog := TAppLog.Create;
  Result := GLog;
end;

procedure FreeAppLog;
begin
  FreeAndNil(GLog);
end;

procedure AddLog(const AMessage: string; ShowDate: Boolean; IsError: Boolean);
begin
  AppLog.Add(AMessage, ShowDate, IsError);
end;

procedure AddLog(const AMessage: string; StartTick: QWord; ShowDate: Boolean; IsError: Boolean);
begin
  AppLog.AddTimed(AMessage, StartTick, ShowDate, IsError);
end;

procedure AddWarning(const AMessage: string; ShowDate: Boolean);
begin
  AppLog.AddWarning(AMessage, ShowDate);
end;

procedure AddLogDetail(const AMessage: string);
begin
  AppLog.AddDetail(AMessage);
end;

procedure AddLogMeasure(const ADetailed: string; const APlain: string);
begin
  AppLog.AddMeasure(ADetailed, APlain);
end;

procedure MarkLogHead;
begin
  AppLog.MarkHead;
end;

procedure SaveLog(OnlyIfErrors: Boolean);
begin
  if GLog = nil then Exit;
  GLog.SaveSession(AppLogDir, OnlyIfErrors);
end;

const
  LOG_ERROR_PREFIX = 'AulumicNSLog_errors_';
  LOG_ERROR_STAMP  = 'yyyymmdd_hhnnss';
  LOG_ERROR_EXT    = '.txt';

function IsErrorLogName(const AName: string): Boolean;
var
  Stamp: string;
  I: Integer;
begin
  Result := False;
  if Length(AName) <> Length(LOG_ERROR_PREFIX) + Length(LOG_ERROR_STAMP) + Length(LOG_ERROR_EXT) then Exit;
  if not SameText(Copy(AName, 1, Length(LOG_ERROR_PREFIX)), LOG_ERROR_PREFIX) then Exit;
  if not SameText(Copy(AName, Length(AName) - Length(LOG_ERROR_EXT) + 1, Length(LOG_ERROR_EXT)), LOG_ERROR_EXT) then Exit;
  Stamp := Copy(AName, Length(LOG_ERROR_PREFIX) + 1, Length(LOG_ERROR_STAMP));
  for I := 1 to Length(Stamp) do
    if I = 9 then
    begin
      if Stamp[I] <> '_' then Exit;
    end
    else if not (Stamp[I] in ['0'..'9']) then Exit;
  Result := True;
end;

{ The error log of this session in ADir: one name for the whole session,
  taken at its first save. The names sort by age: a session that starts
  within the second of the newest log there (or after the clock was set
  back a little) takes the first second after it. }
function TAppLog.ErrorLogFile(const ADir: string): string;
var
  T: TDateTime;
  I: Integer;
  Name, Newest: string;
  SR: TSearchRec;
begin
  if (FErrorFile = '') or not SameText(FErrorDir, ADir) then
  begin
    Newest := '';
    if FindFirst(ADir + LOG_ERROR_PREFIX + '*' + LOG_ERROR_EXT, faAnyFile, SR) = 0 then
    begin
      try
        repeat
          if IsErrorLogName(SR.Name) and (CompareText(SR.Name, Newest) > 0) then Newest := SR.Name;
        until FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
    T := Now;
    Name := '';
    for I := 0 to 3600 do
    begin
      Name := LOG_ERROR_PREFIX + FormatDateTime(LOG_ERROR_STAMP, T + I / SecsPerDay) + LOG_ERROR_EXT;
      if CompareText(Name, Newest) > 0 then Break;
    end;
    FErrorFile := Name;
    FErrorDir := ADir;
  end;
  Result := ADir + FErrorFile;
end;

{ Deletes the oldest error logs in ADir beyond LOG_ERROR_FILES_KEPT (their
  names sort by age); never the one of this session. }
procedure TAppLog.PruneErrorLogs(const ADir: string);
var
  SR: TSearchRec;
  Names: TStringList;
  I, Extra: Integer;
begin
  Names := TStringList.Create;
  try
    if FindFirst(ADir + LOG_ERROR_PREFIX + '*' + LOG_ERROR_EXT, faAnyFile, SR) = 0 then
    begin
      try
        repeat
          if ((SR.Attr and faDirectory) = 0) and IsErrorLogName(SR.Name) and
             not SameText(SR.Name, FErrorFile) then
            Names.Add(SR.Name);
        until FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
    Names.Sort;
    { this session's own file is one of those kept }
    Extra := Names.Count - (LOG_ERROR_FILES_KEPT - 1);
    for I := 0 to Extra - 1 do
      SysUtils.DeleteFile(ADir + Names[I]);
  finally
    Names.Free;
  end;
end;

function TAppLog.SaveSession(const ADir: string; AOnlyIfErrors: Boolean): Boolean;
var
  Err: string;
begin
  Result := True;
  if HasErrors then
  begin
    Result := SaveToFileEx(ErrorLogFile(ADir), Err);
    if Result then
    try
      PruneErrorLogs(ADir);
    except
      // an old log that cannot be listed or deleted stays
    end;
  end
  else if AOnlyIfErrors then
    Exit;
  if not SaveToFileEx(ADir + LOG_FILE_NAME, Err) then Result := False;
end;

{ ---- TAppLog ---- }

constructor TAppLog.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FLines := TStringList.Create;
  FErrors := TStringList.Create;
end;

destructor TAppLog.Destroy;
begin
  { the notice a line from another thread left in the main thread's queue }
  TThread.RemoveQueuedEvents(@PendingArrived);
  FShown.Free;
  FLines.Free;
  FErrors.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TAppLog.GetLines: TStringList;
begin
  TakePending;
  Result := FLines;
end;

{ A finished line goes into the lists (main thread) or waits for the main
  thread (any other). The lock is held only while the waiting list is
  changed: nothing is called and nothing waits inside it. }
procedure TAppLog.Put(const AEntry: TLogEntry);
var
  Tell: Boolean;
begin
  if GetCurrentThreadId = MainThreadID then
  begin
    TakePending(False);
    Store(AEntry);
    Changed;
    Exit;
  end;
  EnterCriticalSection(FLock);
  try
    SetLength(FPending, Length(FPending) + 1);
    FPending[High(FPending)] := AEntry;
    Tell := not FTakeQueued;
    FTakeQueued := True;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Tell then TThread.Queue(nil, @PendingArrived);
end;

procedure TAppLog.PendingArrived;
begin
  TakePending;
end;

{ The lines other threads added go into the lists. Main thread only; on
  another thread nothing happens. }
procedure TAppLog.TakePending(ATell: Boolean);
var
  Taken: array of TLogEntry;
  I: Integer;
begin
  if GetCurrentThreadId <> MainThreadID then Exit;
  EnterCriticalSection(FLock);
  try
    Taken := FPending;
    FPending := nil;
    FTakeQueued := False;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Length(Taken) = 0 then Exit;
  for I := 0 to High(Taken) do Store(Taken[I]);
  if ATell then Changed;
end;

procedure TAppLog.Store(const AEntry: TLogEntry);
const
  MAX_LOG_LINES = 5000;      // about half a MB; the startup block is never purged
  PURGE_AMOUNT = 500;
  MAX_ERROR_LINES = 1000;
begin
  if AEntry.Raw then
  begin
    FLines.Add(AEntry.Line);
    Exit;
  end;
  if FLines.Count > MAX_LOG_LINES then
  begin
    if (FHeadCount < 0) or (FHeadCount > FLines.Count div 2) then FHeadCount := 0;
    while FLines.Count > MAX_LOG_LINES - PURGE_AMOUNT do FLines.Delete(FHeadCount);
    FLines.Insert(FHeadCount, LOG_PURGED_NOTICE);
  end;
  if AEntry.DateLine <> '' then FLines.Add(AEntry.DateLine);
  FLines.AddObject(AEntry.Line, TObject(PtrInt(AEntry.Kind)));
  if AEntry.IsError then
  begin
    FErrors.Add(AEntry.Line);
    if FErrors.Count > MAX_ERROR_LINES then FErrors.Delete(0);
  end;
end;

procedure TAppLog.Changed;
begin
  Inc(FVersion);
  if Assigned(FOnChanged) then FOnChanged(Self);
end;

procedure TAppLog.ViewChanged;
begin
  Changed;
end;

function LogLineIsHead(const ALine: string): Boolean;
begin
  Result := (Length(ALine) > 11) and (ALine[3] = ':') and (ALine[6] = ':') and (Copy(ALine, 9, 3) = ' - ');
end;

function LogLineLevel(const ALine: string): Integer;
begin
  Result := 0;
  if not LogLineIsHead(ALine) then Exit;
  if Copy(ALine, 12, 7) = '[ERROR]' then Result := 2
  else if Copy(ALine, 12, 9) = '[WARNING]' then Result := 1;
end;

procedure TAppLog.SetLevel(AValue: TLogLevelFilter);
begin
  if AValue = FLevel then Exit;
  FLevel := AValue;
  ViewChanged;
end;

function TAppLog.FilterActive: Boolean;
begin
  Result := FLevel <> lfAll;
end;

{ The lines of the window: first what the Detailed choice leaves, then the
  level. A line and the indented lines under it are one block, kept or left
  out together. }
function TAppLog.Shown: TStringList;
var
  I, K, Lev: Integer;
  Keep: Boolean;
begin
  TakePending(False);
  if (FShown = nil) or (FShownVersion <> FVersion) or (FShownDetailed <> LogDetailed) then
  begin
    if FShown = nil then FShown := TStringList.Create;
    FShown.Clear;
    FShownOf := 0;
    Keep := True;
    for I := 0 to FLines.Count - 1 do
    begin
      K := Integer(PtrInt(FLines.Objects[I]));
      if not ((K = LK_NORMAL) or ((K = LK_DETAIL) and LogDetailed) or ((K = LK_PLAIN) and not LogDetailed)) then
        Continue;
      Inc(FShownOf);
      { an indented line follows the line above it; any other decides anew }
      if not ((FLines[I] <> '') and (FLines[I][1] = ' ')) then
      begin
        Lev := LogLineLevel(FLines[I]);
        Keep := (FLevel = lfAll) or ((FLevel = lfWarnings) and (Lev >= 1)) or ((FLevel = lfErrors) and (Lev >= 2));
      end;
      if Keep then FShown.Add(FLines[I]);
    end;
    FShownVersion := FVersion;
    FShownDetailed := LogDetailed;
  end;
  Result := FShown;
end;
function TAppLog.ShownOf: Integer;
begin
  Shown;
  Result := FShownOf;
end;

procedure TAppLog.AddMeasure(const ADetailed: string; const APlain: string);
begin
  AddLine(ADetailed, False, False, False, LK_DETAIL);
  if APlain <> '' then
    AddLine(APlain, False, False, False, LK_PLAIN);
end;

procedure TAppLog.MarkHead;
begin
  TakePending;
  FHeadCount := FLines.Count;
end;

procedure TAppLog.Clear;
begin
  EnterCriticalSection(FLock);
  try
    FPending := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
  FLines.Clear;
  FHeadCount := 0;
  Changed;
end;

function TAppLog.HasErrors: Boolean;
begin
  TakePending;
  Result := FErrors.Count > 0;
end;

{ width of 'hh:nn:ss - [INFO]  ' plus 2: the text starts below the message }
procedure TAppLog.AddDetail(const AMessage: string);
begin
  AddRawLine(StringOfChar(' ', 21) + AMessage);
end;

procedure TAppLog.AddRawLine(const ALine: string);
var
  E: TLogEntry;
begin
  E := Default(TLogEntry);
  E.Line := ALine;
  E.Raw := True;
  Put(E);
end;

procedure TAppLog.AddWarning(const AMessage: string; ShowDate: Boolean);
begin
  AddLine(AMessage, ShowDate, False, True, LK_NORMAL);
end;

procedure TAppLog.Add(const AMessage: string; ShowDate: Boolean; IsError: Boolean);
begin
  AddLine(AMessage, ShowDate, IsError, False, LK_NORMAL);
end;

{ The line gets its time and its level on the thread that adds it }
procedure TAppLog.AddLine(const AMessage: string; ShowDate, IsError, IsWarning: Boolean; AKind: Integer);
var
  Severity: string;
  E: TLogEntry;
begin
  E := Default(TLogEntry);
  if ShowDate then E.DateLine := FormatDateTime('--- dddddd ---', Now);
  if IsError then Severity := '[ERROR] '
  else if IsWarning then Severity := '[WARNING] '
  else Severity := '[INFO]  ';
  E.Line := FormatDateTime('hh:nn:ss', Now) + ' - ' + Severity + AMessage;
  E.Kind := AKind;
  E.IsError := IsError;
  Put(E);
end;

procedure TAppLog.AddTimed(const AMessage: string; StartTick: QWord; ShowDate: Boolean; IsError: Boolean);
var
  Ms, H, M, S, R: QWord;
  T: string;
begin
  Ms := GetTickCount64 - StartTick;
  H := Ms div 3600000;
  M := (Ms mod 3600000) div 60000;
  S := (Ms mod 60000) div 1000;
  R := Ms mod 1000;
  if H > 0 then T := Format('%s (duration: %dh %dm %ds)', [AMessage, H, M, S])
  else if M > 0 then T := Format('%s (duration: %dm %ds)', [AMessage, M, S])
  else if S > 0 then T := Format('%s (duration: %d.%.3ds)', [AMessage, S, R])
  else T := Format('%s (duration: %d ms)', [AMessage, R]);
  Add(T, ShowDate, IsError);
end;

function TAppLog.SaveToFileEx(const AFileName: string; out AErrorMsg: string): Boolean;
var
  Out_: TStringList;
  I: Integer;
begin
  Result := False;
  AErrorMsg := '';
  TakePending(False);
  try
    Out_ := TStringList.Create;
    try
      if FLines.Count > 0 then
      begin
        Out_.Add('=== RECENT APPLICATION LOG ===');
        { every measurement in its detailed form; not the plain forms shown
          in the window in their place }
        for I := 0 to FLines.Count - 1 do
          if Integer(PtrInt(FLines.Objects[I])) <> LK_PLAIN then Out_.Add(FLines[I]);
      end;
      if FErrors.Count > 0 then
      begin
        Out_.Add('');
        Out_.Add('=== ACCUMULATED ERROR HISTORY ===');
        Out_.AddStrings(FErrors);
      end;
      if Out_.Count > 0 then
      begin
        ForceDirectories(ExtractFilePath(AFileName));
        Result := SaveStringsAtomic(Out_, AFileName, AErrorMsg);
      end
      else
        AErrorMsg := ERR_LOG_EMPTY;
    finally
      Out_.Free;
    end;
  except
    on E: Exception do AErrorMsg := E.Message;
  end;
end;

{ "Output to DAC: ..." from the packed code of the audio thread
  (rate shl 12 or container bits shl 6 or valid bits, see PackFormatCode) }
function TAppLog.FormatOutputLine(AEvent: TAudioLogEvent; ACode: Cardinal): string;
var
  Rate, Bits, Valid: Cardinal;
  BitsText, DsdName, MHz, Frac: string;
begin
  Rate := ACode shr 12;
  Bits := (ACode shr 6) and $3F;
  Valid := ACode and $3F;
  if (Valid = 0) or (Valid > Bits) then Valid := Bits;
  if AEvent in [alWasapiFormatDoP, alOutputNativeDsd] then
  begin
    { DoP carries 16 DSD bits per PCM frame: a 176.4 kHz carrier = DSD64
      (both DSD families, DsdRateName) }
    if Rate > 0 then DsdName := DsdRateName(Integer(Rate * 16))
    else DsdName := 'DSD';
    MHz := IntToStr((Rate * 16) div 1000000);
    Frac := IntToStr(((Rate * 16) mod 1000000) div 100);
    while Length(Frac) < 4 do Frac := '0' + Frac;
    while (Frac <> '') and (Frac[Length(Frac)] = '0') do Delete(Frac, Length(Frac), 1);
    if Frac <> '' then MHz := MHz + '.' + Frac;
    if AEvent = alOutputNativeDsd then Result := Format(FMT_LOG_OUT_NATIVE_DSD, [DsdName, MHz])
    else Result := Format(FMT_LOG_OUT_DOP, [DsdName, MHz]);
  end
  else
  begin
    if Valid < Bits then BitsText := Format(FMT_LOG_OUT_BITS_CONTAINER, [Integer(Valid), Integer(Bits)])
    else BitsText := Format(FMT_LOG_OUT_BITS, [Integer(Bits)]);
    Result := Format(FMT_LOG_OUT_PCM, [FormatRateKHz(Rate), BitsText, FPendingSourceNote]);
  end;
end;

procedure TAppLog.EngineMessage(AEvent: PtrInt; ACode: PtrInt);
var
  Ev: TAudioLogEvent;
  Def: TLogEventDef;
  Code: Cardinal;
  S, LeastText: string;
  Q, Secs, Least, Work: Int64;
  Kind: Integer;
begin
  if (AEvent >= Ord(Low(TAudioLogEvent))) and (AEvent <= Ord(High(TAudioLogEvent))) then
    Ev := TAudioLogEvent(AEvent)
  else
    Ev := alUnknown;
  Def := AUDIO_LOG_DEFS[Ev];
  { the source note is kept for the "Output to DAC" line that follows }
  if Ev = alStreamSource then
  begin
    Code := Cardinal(ACode and $FFFFFFFF);
    case Code and 3 of
      1: FPendingSourceNote := Format(FMT_LOG_OUT_RESAMPLED, [FormatRateKHz(Code shr 2)]);
      2: FPendingSourceNote := LOG_OUT_FROM_DSD;
    else
      FPendingSourceNote := '';
    end;
    Exit;
  end;
  if Ev in [alWasapiFormatAccepted, alWasapiFormatDoP, alOutputNativeDsd] then
  begin
    Add('[Audio Engine] ' + FormatOutputLine(Ev, Cardinal(ACode and $FFFFFFFF)), False, False);
    FPendingSourceNote := '';
    Exit;
  end;
  if Ev = alPcmToDsdLowered then
  begin
    Code := Cardinal(ACode and $FFFFFFFF);
    if Code = 0 then AddWarning('[Audio Engine] The device refused the DSD rate: PCM is played as PCM instead.')
    else AddWarning('[Audio Engine] ' + Format(Def.LogText, ['DSD' + IntToStr(Code)]));
    Exit;
  end;
  if Ev = alOutputBufferShorter then
  begin
    Code := Cardinal(ACode and $FFFFFFFF);
    AddWarning('[Audio Engine] ' + Format(Def.LogText, [Integer(Code and $FFFF), Integer(Code shr 16)]));
    Exit;
  end;
  if Ev = alAsioTiedWindows then
  begin
    Code := Cardinal(ACode and $FFFFFFFF);
    Add('[Audio Engine] ' + Format(Def.LogText, [Integer(Code and $FFFF), Integer(Code shr 16)]),
      False, (Code and $FFFF) > 0);
    Exit;
  end;
  { count (bits 0..19), the second in the track (20..39) }
  if Ev = alTrackEndedEarly then
  begin
    Q := Int64(ACode);
    Secs := Q and $FFFFF;
    Least := (Q shr 20) and $FFFFF;
    AddWarning('[Audio Engine] ' + Format(Def.LogText, [Format('%d:%.2d', [Secs div 60, Secs mod 60]),
      Format('%d:%.2d', [Least div 60, Least mod 60])]));
    Exit;
  end;
  if Ev = alDamagedAudio then
  begin
    Q := Int64(ACode);
    Secs := (Q shr 20) and $FFFFF;
    AddWarning('[Audio Engine] ' + Format(Def.LogText, [Format('%d:%.2d', [Secs div 60, Secs mod 60]),
      Integer(Q and $FFFFF)]));
    Exit;
  end;
  if Ev = alOutputDropout then
  begin
    Q := Int64(ACode);
    Secs := (Q shr 20) and $FFFFF;
    Add('[Audio Engine] ' + Format(Def.LogText, [Format('%d:%.2d', [Secs div 60, Secs mod 60]),
      Integer(Q and $FFFFF)]), False, True);
    Exit;
  end;
  { dropouts (0..19), least buffered ms + 1 (20..39; 0 = not
    known), the longest fill in 10 us (40..59); a stream with dropouts is
    logged as an error (the log file is written) }
  if Ev = alOutputStats then
  begin
    Q := Int64(ACode);
    Least := (Q shr 20) and $FFFFF;
    if Least = 0 then LeastText := '?' else LeastText := IntToStr(Least - 1) + ' ms';
    Work := (Q shr 40) and $FFFFF;
    { a stream without a dropout: a measurement, nothing to report }
    if (Q and $FFFFF) = 0 then Kind := LK_DETAIL else Kind := LK_NORMAL;
    AddLine('[Audio Engine] ' + Format(Def.LogText, [Integer(Q and $FFFFF), LeastText,
      Format('%d.%.2d ms', [Work div 100, Work mod 100])]), False, (Q and $FFFFF) > 0, False, Kind);
    Exit;
  end;
  if Def.NeedsFormat then
  begin
    if Ev in [alWasapiInitFailed, alBufferInvalidated] then
      S := Format(Def.LogText, [GetWasapiErrorString(HRESULT(ACode)), Int64(ACode and $FFFFFFFF)])
    else
      S := Format(Def.LogText, [ACode]);
  end
  else
    S := Def.LogText;
  Add('[Audio Engine] ' + S, False, Def.IsError);
end;

end.
