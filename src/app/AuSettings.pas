unit AuSettings;

{ ==============================================================================
  AulumicNS - AuSettings
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Where AulumicNS keeps its data (portable):
    <exe>\Data\    settings (AulumicNS.ini), library, playlists, artist info, log
    <exe>\Cache\   thumbnails, cover cache
  When the folder of the exe holds no data and cannot be written (e.g. under
  Program Files):
    %APPDATA%\AulumicNS\ (and its Cache sub folder).
  A Data folder that already holds the settings or the library stays the data
  folder when it cannot be written: the choice then says so (Writable), and
  the start tells the person - a start from the other, empty folder would
  look like lost data. The one exception: the roaming folder holds data too
  and can be written; it is then the folder this person has worked with.

  The data folder is used by one copy of the program at a time: a copy holds
  the lock file in it open for as long as it runs (LockAppData). Two copies
  would each write the whole files at their end, the later over the earlier.

  The settings themselves are TAppSettings (uSettingsManager);
  uAppConsts builds its paths from here.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  { LazUTF8 first: the texts of this unit are UTF-8 from its first call on }
  LazUTF8, SysUtils, Windows;

type
  TDataFolderKind = (dfkPortable, dfkRoaming);
  { the write test of ChooseDataFolder (a test hands in its own) }
  TDirWritableFunc = function(const Dir: string): Boolean;

  TDataFolder = record
    Data, Cache: string;      // each ends with a path delimiter
    Kind: TDataFolderKind;
    Writable: Boolean;        // False: nothing can be saved in Data
  end;

  TDataLock = (dlkTaken, dlkInUse, dlkFailed);

const
  DATA_LOCK_FILE = 'AulumicNS.lock';

{ True when a file can be made in Dir (the folder is made when it is missing).
  The test file is named after the process, so copies that start at the same
  moment do not meet each other's, and a create that fails is tried once more. }
function DirWritable(const Dir: string): Boolean;
{ %APPDATA%\AulumicNS\ ('' without that variable); nothing is made }
function RoamingDataDir: string;
{ The data folder for a program in ABaseDir with the roaming folder
  ARoamingDir (both end with a delimiter; '' = no roaming folder) }
function ChooseDataFolder(const ABaseDir, ARoamingDir: string; AWritable: TDirWritableFunc = nil): TDataFolder;
{ Takes the lock of the data folder ADir: dlkInUse when another copy holds it
  (after waiting up to AWaitMs for it to let go), dlkFailed when the lock file
  cannot be made. The file can be read by others while it is held. }
function TakeDataLock(const ADir: string; out AHandle: THandle; AWaitMs: Cardinal = 0): TDataLock;
procedure ReleaseDataLock(var AHandle: THandle);

function AppDataDir: string;
function CacheDir: string;
{ the choice of this start }
function AppDataFolder: TDataFolder;
{ the lock of this program's data folder, held until the program ends }
function LockAppData(AWaitMs: Cardinal): TDataLock;

implementation

var
  GFolder: TDataFolder;
  GResolved: Boolean = False;
  GLock: THandle = 0;

const
  AppFolderName = 'AulumicNS';
  { what makes a folder a data folder in use: the settings file or the
    library (the names uAppConsts gives them) }
  DATA_SETTINGS_FILE = 'AulumicNS.ini';
  DATA_LIBRARY_FILE = 'Library' + PathDelim + 'library.adb';
  PROBE_TRIES = 2;
  PROBE_RETRY_MS = 100;
  LOCK_RETRY_MS = 100;
  LOCK_TEXT: AnsiString = 'Aulumic keeps this file open while it runs: one copy at a time uses this data folder.'#13#10;

function DirWritable(const Dir: string): Boolean;
var
  Probe: UnicodeString;
  H: THandle;
  Attempt: Integer;
begin
  Result := False;
  if not ForceDirectories(Dir) then Exit;
  Probe := UTF8Decode(Dir + Format('~aulumicns-write-test-%d.tmp', [GetCurrentProcessId]));
  for Attempt := 1 to PROBE_TRIES do
  begin
    if Attempt > 1 then Sleep(PROBE_RETRY_MS);
    { gone again when the handle is closed }
    H := CreateFileW(PWideChar(Probe), GENERIC_WRITE, 0, nil, CREATE_ALWAYS,
      FILE_ATTRIBUTE_TEMPORARY or FILE_FLAG_DELETE_ON_CLOSE, 0);
    if H <> INVALID_HANDLE_VALUE then
    begin
      CloseHandle(H);
      Exit(True);
    end;
  end;
end;

function RoamingDataDir: string;
begin
  { the wide form: the plain one gives the name in the code page of the PC,
    and a profile folder with other letters could then not be found }
  Result := UTF8Encode(SysUtils.GetEnvironmentVariable(UnicodeString('APPDATA')));
  if Result <> '' then Result := IncludeTrailingPathDelimiter(Result) + AppFolderName + PathDelim;
end;

function HoldsData(const ADir: string): Boolean;
begin
  Result := (ADir <> '') and (FileExists(ADir + DATA_SETTINGS_FILE) or FileExists(ADir + DATA_LIBRARY_FILE));
end;

function ChooseDataFolder(const ABaseDir, ARoamingDir: string; AWritable: TDirWritableFunc): TDataFolder;
var
  Portable: string;

  procedure Take(AKind: TDataFolderKind; AIsWritable: Boolean);
  begin
    Result.Kind := AKind;
    Result.Writable := AIsWritable;
    if AKind = dfkPortable then
    begin
      Result.Data := Portable;
      Result.Cache := ABaseDir + 'Cache' + PathDelim;
    end
    else
    begin
      Result.Data := ARoamingDir;
      Result.Cache := ARoamingDir + 'Cache' + PathDelim;
    end;
  end;

begin
  Result := Default(TDataFolder);
  if AWritable = nil then AWritable := @DirWritable;
  Portable := ABaseDir + 'Data' + PathDelim;
  if HoldsData(Portable) then
  begin
    if AWritable(Portable) then Take(dfkPortable, True)
    else if HoldsData(ARoamingDir) and AWritable(ARoamingDir) then Take(dfkRoaming, True)
    else Take(dfkPortable, False);
  end
  else if AWritable(Portable) then Take(dfkPortable, True)
  else if ARoamingDir <> '' then Take(dfkRoaming, AWritable(ARoamingDir))
  else Take(dfkPortable, False);
end;

function TakeDataLock(const ADir: string; out AHandle: THandle; AWaitMs: Cardinal): TDataLock;
var
  Name: UnicodeString;
  H: THandle;
  T0: QWord;
  Written: DWORD;
begin
  AHandle := 0;
  Name := UTF8Decode(ADir + DATA_LOCK_FILE);
  T0 := GetTickCount64;
  repeat
    { write access that lets others read: a second copy asks for the same and
      is refused, a backup program can still copy the folder }
    H := CreateFileW(PWideChar(Name), GENERIC_READ or GENERIC_WRITE, FILE_SHARE_READ, nil, OPEN_ALWAYS,
      FILE_ATTRIBUTE_NORMAL, 0);
    if H <> INVALID_HANDLE_VALUE then
    begin
      Written := 0;
      WriteFile(H, PAnsiChar(LOCK_TEXT)^, Length(LOCK_TEXT), Written, nil);
      SetEndOfFile(H);
      AHandle := H;
      Exit(dlkTaken);
    end;
    if GetLastError <> ERROR_SHARING_VIOLATION then Exit(dlkFailed);
    { a copy that is ending lets go in a moment }
    if GetTickCount64 - T0 >= AWaitMs then Exit(dlkInUse);
    Sleep(LOCK_RETRY_MS);
  until False;
end;

procedure ReleaseDataLock(var AHandle: THandle);
begin
  if AHandle <> 0 then CloseHandle(AHandle);
  AHandle := 0;
end;

procedure ResolveDirs;
begin
  GFolder := ChooseDataFolder(ExtractFilePath(ParamStr(0)), RoamingDataDir);
  GResolved := True;
end;

function AppDataDir: string;
begin
  if not GResolved then ResolveDirs;
  Result := GFolder.Data;
end;

function CacheDir: string;
begin
  if not GResolved then ResolveDirs;
  Result := GFolder.Cache;
end;

function AppDataFolder: TDataFolder;
begin
  if not GResolved then ResolveDirs;
  Result := GFolder;
end;

function LockAppData(AWaitMs: Cardinal): TDataLock;
begin
  if GLock <> 0 then Exit(dlkTaken);
  Result := TakeDataLock(AppDataDir, GLock, AWaitMs);
end;

finalization
  if GLock <> 0 then
  begin
    ReleaseDataLock(GLock);
    { fails, as it should, when the next copy holds the file already }
    DeleteFileW(PWideChar(UTF8Decode(GFolder.Data + DATA_LOCK_FILE)));
  end;

end.
