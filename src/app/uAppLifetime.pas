unit uAppLifetime;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - uAppLifetime
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The one place where the global objects are freed at the end of the program.
  Used by AulumicNS.lpr (normal exit and the early exits) and by the test
  program, so all of them free in the same order.

  The global objects are created by unit initializations:
    AppSettings      (uSettingsManager)
    AppStateManager  (uEngineStateManager)
    GlobalRegistry   (uFileLockRegistry)
    GlobalCPUMonitor (uOSUtils)
    the log          (AuLog)
  and the threads set aside because they did not end in time (uDriveKeepAlive).
  There are no audio DLLs to unload (FLAC, resampler and ReplayGain are built
  in), and the GUI library keeps no global objects that need freeing.
  EndProcessIfThreadsLeft is the last call of AulumicNS.lpr: when such a
  thread (or a play thread) is still running, the process ends there, without
  the runtime's own final cleanup (a thread that ends during it can deadlock).
  =============================================================================}

interface

{ frees the global objects listed above; safe to call more than once }
procedure FreeAppSingletons;

procedure EndProcessIfThreadsLeft;

{ The data folder at the start, once a message window can be shown and before
  anything is written: its place goes into the log; a folder that cannot be
  written is said (Start anyway / Quit); the folder's lock is taken, and when
  another copy holds it - another Windows user, another PC on a shared folder -
  that is said (Try again / Quit). Quit raises EQuitAtStart.
  The tool modes (ErrorBoxesOff) show no window and go on, without the lock
  when another copy holds it. The debug build's --test-in-use=quit / retry
  answers the second message without the window. }
procedure CheckDataFolderAtStart;

{ The settings file at the start, once a message window can be shown: when
  another program held it while the settings were read, that is said (Try
  again / Quit) until the file could be read. True then: the settings are
  those of the file now, and the caller puts to work again what it took from
  them. Quit raises EQuitAtStart.
  The tool modes (ErrorBoxesOff) show no window and go on with the default
  settings; nothing is written into the file. The debug build's
  --test-in-use=quit / retry answers without the window. }
function CheckSettingsFileAtStart: Boolean;

implementation

uses
  Windows, SysUtils, Controls, Dialogs, Forms, uSettingsManager, uEngineStateManager, uFileLockRegistry, uOSUtils,
  uCrashTracer, ALAudioEngine, uAppConsts, uAppStrings, uDriveKeepAlive, AuLog, AuSettings, AuDialogs;

const
  { a copy that is ending holds the lock for a moment after its mutex is gone }
  DATA_LOCK_WAIT_MS = 2000;

procedure CheckDataFolderAtStart;
var
  Folder: TDataFolder;
begin
  Folder := AppDataFolder;
  if Folder.Kind = dfkPortable then
    AddLog(SafeFormat(FMT_LOG_DATA_FOLDER, [Folder.Data, LOG_DATA_FOLDER_PORTABLE]))
  else
    AddLog(SafeFormat(FMT_LOG_DATA_FOLDER, [Folder.Data, LOG_DATA_FOLDER_ROAMING]));
  if not Folder.Writable then
  begin
    AddLog(LOG_DATA_NOT_WRITABLE, False, True);
    if (not ErrorBoxesOff) and
       (ALMessageDlg(TITLE_DATA_NOT_WRITABLE, SafeFormat(FMT_MSG_DATA_NOT_WRITABLE, [Folder.Data]),
          BTN_START_ANYWAY, BTN_QUIT, False, mbYes, mkWarning) <> mrYes) then
      raise EQuitAtStart.Create('');
  end;
  repeat
    case LockAppData(DATA_LOCK_WAIT_MS) of
      dlkTaken: Exit;
      dlkFailed:
        begin
          { a folder that cannot be written has been said above }
          if Folder.Writable then AddLog(LOG_DATA_LOCK_FAILED, False, True);
          Exit;
        end;
    end;
    {$IFDEF DEBUG}
    if Application.HasOption('test-in-use') then
    begin
      AddLog(LOG_DATA_IN_USE, False, True);
      if Application.GetOptionValue('test-in-use') <> 'retry' then raise EQuitAtStart.Create('');
      Continue;
    end;
    {$ENDIF}
    if ErrorBoxesOff then
    begin
      AddLog(LOG_DATA_IN_USE_TOOL, False, True);
      Exit;
    end;
    AddLog(LOG_DATA_IN_USE, False, True);
    if ALMessageDlg(TITLE_DATA_IN_USE, SafeFormat(FMT_MSG_DATA_IN_USE, [Folder.Data]),
         BTN_TRY_AGAIN, BTN_QUIT, False, mbYes, mkWarning) <> mrYes then
      raise EQuitAtStart.Create('');
  until False;
end;

function CheckSettingsFileAtStart: Boolean;
begin
  Result := False;
  if (AppSettings = nil) or not AppSettings.FileInUse then Exit;
  repeat
    {$IFDEF DEBUG}
    if Application.HasOption('test-in-use') then
    begin
      AddLog(SafeFormat(FMT_LOG_SETTINGS_IN_USE, [AppSettings.IniPath]), False, True);
      if Application.GetOptionValue('test-in-use') <> 'retry' then raise EQuitAtStart.Create('');
    end
    else
    {$ENDIF}
    if ErrorBoxesOff then
    begin
      AddLog(LOG_SETTINGS_IN_USE_TOOL, False, True);
      Exit;
    end
    else
    begin
      AddLog(SafeFormat(FMT_LOG_SETTINGS_IN_USE, [AppSettings.IniPath]), False, True);
      if ALMessageDlg(TITLE_FILE_IN_USE, SafeFormat(FMT_MSG_FILE_IN_USE, [FILE_IN_USE_SETTINGS, AppSettings.IniPath]),
           BTN_TRY_AGAIN, BTN_QUIT, False, mbYes, mkWarning) <> mrYes then
        raise EQuitAtStart.Create('');
    end;
    { (waits up to a second for the file itself) }
    AppSettings.ReadFileAgain;
  until not AppSettings.FileInUse;
  AppSettings.Load;
  Result := True;
end;

procedure FreeAppSingletons;
begin
  WriteShutDownTrace('Freeing Global App Settings & Singletons');

  { a thread set aside (a cancelled drive wake, a playback worker blocked by
    its drive) may still wait for its drive: a short wait, then it is freed
    (or, still blocked, left to Windows) }
  FinishSetAsideThreads(DRIVE_WAKE_EXIT_WAIT_MS);

  if Assigned(AppSettings) then
  begin
    FreeAndNil(AppSettings);
    WriteShutDownTrace('* [uSettingsManager] AppSettings destroyed.');
  end;

  if Assigned(AppStateManager) then
  begin
    FreeAndNil(AppStateManager);
    WriteShutDownTrace('* [uEngineStateManager] AppStateManager destroyed.');
  end;

  FreeFileLockRegistry;
  FreeOSUtilsSingletons;
  FreeAppLog;
end;

procedure EndProcessIfThreadsLeft;
begin
  if not (SetAsideThreadsRunning or PlayThreadsStillRunning) then
    Exit;
  { a note: the trace is written, so a stuck thread at exit is on record }
  WriteShutDownNote('A thread is still running: the process ends now, ' +
                    'without the final runtime cleanup (no memory report).');
  TerminateProcess(GetCurrentProcess, ExitCode);
end;

end.
