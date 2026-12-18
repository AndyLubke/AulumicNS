unit uDataBackup;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - uDataBackup
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  A dated copy of the files of the data folder that cannot be made again:
  <data folder>\Backups\<yyyy-mm-dd>\ with the same sub folders as the data
  folder. What belongs to a backup is a list of items the caller gives; this
  unit knows no file of the program by name.

  The rules:
  - One backup a day: a day that has its folder is done.
  - No backup of what the newest backup already holds: when every file is
    byte for byte the one in the newest backup, and that backup holds no
    other file, no folder is made. So the backups kept are the latest
    different states, not simply the latest days.
  - The files are copied into <yyyy-mm-dd>.tmp, and that folder gets its
    name only when every file is there and checked. A folder that ends in
    .tmp never counts and is cleared at the next run.
  - A file is read whole into memory and let go at once, then written: the
    program replaces its files by renaming a new one over them, which
    Windows refuses while anyone holds the file open, whatever its share
    flags - so a save must never meet the backup reading. The copy is
    written through to the disk before it counts.
  - A copy is checked, not its source: a snapshot of a store must load with
    its checksum, a file with a check of its own must pass it. One file that
    fails, or one that is there and cannot be opened, stops the whole backup
    of that day, and nothing older is removed.
  - A stop asked for (ACancel) is looked at between files, in the comparison
    and in the removal of old backups; it leaves no dated folder that is
    not whole.
  - A file that is not there is left out. With nothing to copy no folder is
    made.
  - Only after a good backup the oldest folders go, down to the number to
    keep. Only folders in Backups whose name is a date in the form above are
    ever removed, and never the one just made.

  Nothing in here raises; RunDataBackup may be called from any thread, as
  long as only one call runs for a data folder at a time.
  =============================================================================}

interface

uses
  Windows, Classes, SysUtils;

const
  BACKUP_FOLDER       = 'Backups';
  BACKUP_TEMP_EXT     = '.tmp';
  BACKUP_KEEP_DEFAULT = 7;
  { tries to open a file that is there, 100 ms apart, before it counts as in use }
  BACKUP_OPEN_TRIES   = 5;
  { a file is read whole into memory; larger ones are not taken }
  BACKUP_MAX_FILE_BYTES = 512 * 1024 * 1024;

type
  { whether a copied file is whole (called with the copy's full path) }
  TBackupCheck = function(const AFile: string): Boolean;

  TBackupKind = (
    bkSnapshot,   // a store's snapshot: Rel, checked with Magic
    bkFile,       // one file: Rel, checked with Check when that is set
    bkFolder,     // the files of the folder Rel that match Mask, sub folders too
    bkMarked);    // of every sub folder of Rel that holds the file Marker: Marker and Name

  TBackupItem = record
    Kind: TBackupKind;
    Rel: string;          // below the data folder
    Magic: AnsiString;
    Check: TBackupCheck;
    Mask: string;
    Name, Marker: string;
  end;
  TBackupItems = array of TBackupItem;

  TBackupOutcome = (
    boDone,            // a backup was made
    boAlreadyToday,    // the day has its backup
    boUnchanged,       // every file is as in the newest backup: none made (Folder = that backup)
    boNothingToCopy,   // none of the items is there
    boSourceInUse,     // a file is there and cannot be opened now
    boSourceDamaged,   // a copy failed its check
    boFailed,          // the backup folder cannot be written
    boCancelled);      // the caller asked to stop

  TBackupReport = record
    Outcome: TBackupOutcome;
    Folder: string;     // the day's folder (boDone, boAlreadyToday)
    Files: Integer;
    Bytes: Int64;
    Removed: Integer;   // older backups removed
    Why: string;        // the file and the reason, for the log
  end;

function BackupSnapshot(const ARel: string; const AMagic: AnsiString): TBackupItem;
function BackupFile(const ARel: string; ACheck: TBackupCheck = nil): TBackupItem;
function BackupFolder(const ARel, AMask: string): TBackupItem;
function BackupMarked(const ARel, AName, AMarker: string): TBackupItem;
procedure AddBackupItem(var AItems: TBackupItems; const AItem: TBackupItem);

{ the folder name of a day: yyyy-mm-dd, whatever the PC's date notation }
function BackupFolderName(ADay: TDateTime): string;
{ True for a name BackupFolderName gives (a date that exists) }
function IsBackupFolderName(const AName: string): Boolean;
{ <data folder>\Backups\ }
function BackupRootOf(const ADataDir: string): string;
{ the backups there are, as their folder names, oldest first; the count }
function ListDataBackups(const ADataDir: string; AList: TStrings): Integer;

{ Makes the backup of ADay unless that day has one, then removes the oldest
  beyond AKeep (at least one is kept). True: nothing went wrong (boDone,
  boAlreadyToday, boUnchanged, boNothingToCopy). ACancel (may be nil): once
  it is True the backup stops and leaves nothing half made. }
function RunDataBackup(const ADataDir: string; const AItems: TBackupItems; ADay: TDateTime; AKeep: Integer;
  out AReport: TBackupReport; ACancel: PBoolean = nil): Boolean;

{ one line for the log }
function BackupReportText(const AReport: TBackupReport): string;

var
  { for tests: called on the backup's thread after a file was read and let
    go, and after a copy was written, before it is checked }
  BackupTestAfterRead: procedure(const AFile: string) = nil;
  BackupTestBeforeCheck: procedure(const ACopy: string) = nil;

implementation

uses
  uDbStore, AuAudioTypes;

type
  TCopyResult = (crCopied, crMissing, crInUse, crFailed);

function BackupSnapshot(const ARel: string; const AMagic: AnsiString): TBackupItem;
begin
  Result := Default(TBackupItem);
  Result.Kind := bkSnapshot;
  Result.Rel := ARel;
  Result.Magic := AMagic;
end;

function BackupFile(const ARel: string; ACheck: TBackupCheck): TBackupItem;
begin
  Result := Default(TBackupItem);
  Result.Kind := bkFile;
  Result.Rel := ARel;
  Result.Check := ACheck;
end;

function BackupFolder(const ARel, AMask: string): TBackupItem;
begin
  Result := Default(TBackupItem);
  Result.Kind := bkFolder;
  Result.Rel := ARel;
  Result.Mask := AMask;
end;

function BackupMarked(const ARel, AName, AMarker: string): TBackupItem;
begin
  Result := Default(TBackupItem);
  Result.Kind := bkMarked;
  Result.Rel := ARel;
  Result.Name := AName;
  Result.Marker := AMarker;
end;

procedure AddBackupItem(var AItems: TBackupItems; const AItem: TBackupItem);
begin
  SetLength(AItems, Length(AItems) + 1);
  AItems[High(AItems)] := AItem;
end;

function BackupFolderName(ADay: TDateTime): string;
var
  Y, M, D: Word;
begin
  DecodeDate(ADay, Y, M, D);
  Result := Format('%.4d-%.2d-%.2d', [Y, M, D]);
end;

function IsBackupFolderName(const AName: string): Boolean;
var
  I, Y, M, D: Integer;
  Day: TDateTime;
begin
  Result := False;
  if Length(AName) <> 10 then Exit;
  for I := 1 to 10 do
    if I in [5, 8] then
    begin
      if AName[I] <> '-' then Exit;
    end
    else if not (AName[I] in ['0'..'9']) then Exit;
  Y := StrToIntDef(Copy(AName, 1, 4), 0);
  M := StrToIntDef(Copy(AName, 6, 2), 0);
  D := StrToIntDef(Copy(AName, 9, 2), 0);
  Result := (Y >= 1) and TryEncodeDate(Y, M, D, Day);
end;

function BackupRootOf(const ADataDir: string): string;
begin
  Result := IncludeTrailingPathDelimiter(ADataDir) + BACKUP_FOLDER + PathDelim;
end;

{ The file calls of this unit take LongPath(...): the backup's paths are 23
  characters longer than the data folder's ("Backups\yyyy-mm-dd.tmp\"), so
  a file near the old limit of 260 characters would else stop every backup. }
function LP(const APath: string): string; inline;
begin
  Result := LongPath(APath);
end;

function ListDataBackups(const ADataDir: string; AList: TStrings): Integer;
var
  SR: TSearchRec;
  L: TStringList;
begin
  Result := 0;
  L := TStringList.Create;
  try
    try
      if FindFirst(LP(BackupRootOf(ADataDir) + '*'), faAnyFile, SR) = 0 then
      try
        repeat
          if ((SR.Attr and faDirectory) <> 0) and IsBackupFolderName(SR.Name) then L.Add(SR.Name);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    except
    end;
    { the names sort as their dates do (digits and hyphens only) }
    L.Sort;
    Result := L.Count;
    if AList <> nil then
    begin
      AList.Clear;
      AList.AddStrings(L);
    end;
  finally
    L.Free;
  end;
end;

function Cancelled(ACancel: PBoolean): Boolean; inline;
begin
  Result := (ACancel <> nil) and ACancel^;
end;

{ removes a folder with all it holds; False when something stays or the
  caller asked to stop }
function DeleteTree(const ADir: string; ACancel: PBoolean = nil): Boolean;
var
  SR: TSearchRec;
  P: string;
begin
  Result := True;
  if not DirectoryExists(LP(ADir)) then Exit;
  try
    if FindFirst(LP(IncludeTrailingPathDelimiter(ADir) + '*'), faAnyFile, SR) = 0 then
    try
      repeat
        if Cancelled(ACancel) then Exit(False);
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        P := IncludeTrailingPathDelimiter(ADir) + SR.Name;
        if (SR.Attr and faDirectory) <> 0 then
        begin
          if not DeleteTree(P, ACancel) then Result := False;
        end
        else
        begin
          if (SR.Attr and faReadOnly) <> 0 then FileSetAttr(LP(P), SR.Attr and not faReadOnly);
          if not SysUtils.DeleteFile(LP(P)) then Result := False;
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    if not RemoveDir(LP(ADir)) then Result := False;
  except
    Result := False;
  end;
end;

{ a folder of this unit below the root: a day's, or a day's with .tmp }
function IsOwnFolder(const AName: string): Boolean;
begin
  Result := IsBackupFolderName(AName) or
    ((Length(AName) = 10 + Length(BACKUP_TEMP_EXT)) and SameText(Copy(AName, 11, MaxInt), BACKUP_TEMP_EXT) and
     IsBackupFolderName(Copy(AName, 1, 10)));
end;

procedure ClearTempFolders(const ARoot: string);
var
  SR: TSearchRec;
  L: TStringList;
  I: Integer;
begin
  L := TStringList.Create;
  try
    try
      if FindFirst(LP(ARoot + '*' + BACKUP_TEMP_EXT), faAnyFile, SR) = 0 then
      try
        repeat
          if ((SR.Attr and faDirectory) <> 0) and IsOwnFolder(SR.Name) and not IsBackupFolderName(SR.Name) then
            L.Add(SR.Name);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    except
    end;
    for I := 0 to L.Count - 1 do DeleteTree(ARoot + L[I]);
  finally
    L.Free;
  end;
end;

{ a folder and the folders above it (ForceDirectories takes no \\?\ path) }
function MakeFolders(const ADir: string): Boolean;
var
  Dir, Parent: string;
begin
  Dir := ExcludeTrailingPathDelimiter(ADir);
  if (Dir = '') or DirectoryExists(LP(Dir)) then Exit(True);
  Parent := ExtractFileDir(Dir);
  if (Parent <> '') and (Parent <> Dir) and not MakeFolders(Parent) then Exit(False);
  Result := CreateDirectoryW(PWideChar(UTF8Decode(LP(Dir))), nil) or DirectoryExists(LP(Dir));
end;

function GetFileSizeEx(hFile: THandle; lpFileSize: PInt64): BOOL; stdcall; external 'kernel32.dll';

function GetSizeOfFile(H: THandle; out ASize: Int64): Boolean;
begin
  ASize := 0;
  Result := GetFileSizeEx(H, @ASize);
end;

{ The whole file into memory. The file is held only while it is read (a
  file the program puts in place by renaming over it cannot be replaced
  while anyone holds it open, also with every share flag), and opened so
  that the program may go on reading and writing it meanwhile. A source
  that is there and cannot be opened is tried a few times. }
function ReadWhole(const AFile: string; out ABytes: TBytes; out AWhy: string): TCopyResult;
var
  H: THandle;
  Try_: Integer;
  Size: Int64;
  Got: DWORD;
  Pos: Int64;
  Chunk: DWORD;
begin
  ABytes := nil;
  AWhy := '';
  if not FileExists(LP(AFile)) then Exit(crMissing);
  H := INVALID_HANDLE_VALUE;
  for Try_ := 1 to BACKUP_OPEN_TRIES do
  begin
    H := CreateFileW(PWideChar(UTF8Decode(LP(AFile))), GENERIC_READ,
      FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
    if H <> INVALID_HANDLE_VALUE then Break;
    AWhy := SysErrorMessage(GetLastError);
    if not FileExists(LP(AFile)) then Exit(crMissing);
    if Try_ < BACKUP_OPEN_TRIES then Sleep(100);
  end;
  if H = INVALID_HANDLE_VALUE then Exit(crInUse);
  try
    Size := 0;
    if not GetSizeOfFile(H, Size) then
    begin
      AWhy := SysErrorMessage(GetLastError);
      Exit(crFailed);
    end;
    if (Size < 0) or (Size > BACKUP_MAX_FILE_BYTES) then
    begin
      AWhy := 'the file is too large for a backup';
      Exit(crFailed);
    end;
    SetLength(ABytes, Size);
    Pos := 0;
    while Pos < Size do
    begin
      Chunk := 1024 * 1024;
      if Size - Pos < Chunk then Chunk := Size - Pos;
      Got := 0;
      if not ReadFile(H, ABytes[Pos], Chunk, Got, nil) then
      begin
        AWhy := SysErrorMessage(GetLastError);
        Exit(crFailed);
      end;
      if Got = 0 then Break;      // shorter than it was a moment ago
      Inc(Pos, Got);
    end;
    SetLength(ABytes, Pos);
    Result := crCopied;
  finally
    CloseHandle(H);
  end;
  if Assigned(BackupTestAfterRead) then BackupTestAfterRead(AFile);
end;

{ ASource into ATarget (its folder is made), written through to the disk
  before it counts }
function CopyOne(const ASource, ATarget: string; out ABytes: Int64; out AWhy: string): TCopyResult;
var
  Bytes: TBytes;
  Dst: TFileStream;
begin
  ABytes := 0;
  Result := ReadWhole(ASource, Bytes, AWhy);
  if Result <> crCopied then Exit;
  try
    if not MakeFolders(ExtractFileDir(ATarget)) then
    begin
      AWhy := 'the folder ' + ExtractFileDir(ATarget) + ' cannot be made';
      Exit(crFailed);
    end;
    Dst := TFileStream.Create(LP(ATarget), fmCreate);
    try
      if Length(Bytes) > 0 then Dst.WriteBuffer(Bytes[0], Length(Bytes));
      { what a power cut a moment later would else leave as zeros }
      FlushFileBuffers(Dst.Handle);
      ABytes := Dst.Size;
    finally
      Dst.Free;
    end;
    AWhy := '';
    Result := crCopied;
  except
    on E: Exception do
    begin
      AWhy := E.Message;
      Result := crFailed;
    end;
  end;
end;

function MatchesMask(const AName, AMask: string): Boolean;
var
  Ext: string;
begin
  if (AMask = '') or (AMask = '*') or (AMask = '*.*') then Exit(True);
  { only the form *.ext is used }
  if (Length(AMask) > 2) and (AMask[1] = '*') and (AMask[2] = '.') then
  begin
    Ext := Copy(AMask, 2, MaxInt);
    Result := SameText(ExtractFileExt(AName), Ext);
  end
  else
    Result := SameText(AName, AMask);
end;

{ the files below ADir (relative to it) that match the mask }
procedure CollectFolder(const ADir, ARelDir, AMask: string; AList: TStrings; ADepth: Integer);
var
  SR: TSearchRec;
begin
  if ADepth > 8 then Exit;
  try
    if FindFirst(LP(ADir + '*'), faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        if (SR.Attr and faDirectory) <> 0 then
          CollectFolder(ADir + SR.Name + PathDelim, ARelDir + SR.Name + PathDelim, AMask, AList, ADepth + 1)
        else if MatchesMask(SR.Name, AMask) then
          AList.Add(ARelDir + SR.Name);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  except
  end;
end;

procedure CollectMarked(const ADir, ARelDir, AName, AMarker: string; AList: TStrings);
var
  SR: TSearchRec;
  Sub: string;
begin
  try
    if FindFirst(LP(ADir + '*'), faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') or ((SR.Attr and faDirectory) = 0) then Continue;
        Sub := ADir + SR.Name + PathDelim;
        if FileExists(LP(Sub + AMarker)) then
        begin
          AList.Add(ARelDir + SR.Name + PathDelim + AMarker);
          if FileExists(LP(Sub + AName)) then AList.Add(ARelDir + SR.Name + PathDelim + AName);
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  except
  end;
end;

{ the files of the data folder the items name, as they are there now }
procedure CollectSources(const AData: string; const AItems: TBackupItems; AList: TStrings);
var
  I: Integer;
begin
  AList.Clear;
  for I := 0 to High(AItems) do
    case AItems[I].Kind of
      bkSnapshot, bkFile:
        if FileExists(LP(AData + AItems[I].Rel)) then AList.Add(AItems[I].Rel);
      bkFolder:
        CollectFolder(AData + IncludeTrailingPathDelimiter(AItems[I].Rel),
          IncludeTrailingPathDelimiter(AItems[I].Rel), AItems[I].Mask, AList, 0);
      bkMarked:
        CollectMarked(AData + IncludeTrailingPathDelimiter(AItems[I].Rel),
          IncludeTrailingPathDelimiter(AItems[I].Rel), AItems[I].Name, AItems[I].Marker, AList);
    end;
end;

function CountFiles(const ADir: string; ADepth: Integer = 0): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if ADepth > 10 then Exit;
  try
    if FindFirst(LP(IncludeTrailingPathDelimiter(ADir) + '*'), faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        if (SR.Attr and faDirectory) <> 0 then
          Inc(Result, CountFiles(IncludeTrailingPathDelimiter(ADir) + SR.Name, ADepth + 1))
        else
          Inc(Result);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  except
  end;
end;

{ byte for byte the same; a file that cannot be read is not the same. The
  source is read whole first and let go, as for a copy. }
function SameFiles(const ASource, ACopy: string): Boolean;
var
  A, B: TBytes;
  Why: string;
begin
  Result := False;
  if not FileExists(LP(ACopy)) then Exit;
  if ReadWhole(ASource, A, Why) <> crCopied then Exit;
  if ReadWhole(ACopy, B, Why) <> crCopied then Exit;
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

type
  TSameResult = (srSame, srDiffers, srCancelled);

{ every file the items name is in ABackupDir with the same bytes, and that
  folder holds no other file }
function SameAsBackup(const AData: string; const AItems: TBackupItems; const ABackupDir: string;
  ACancel: PBoolean): TSameResult;
var
  L: TStringList;
  I: Integer;
begin
  Result := srDiffers;
  L := TStringList.Create;
  try
    CollectSources(AData, AItems, L);
    if (L.Count = 0) or (CountFiles(ABackupDir) <> L.Count) then Exit;
    for I := 0 to L.Count - 1 do
    begin
      if Cancelled(ACancel) then Exit(srCancelled);
      if not SameFiles(AData + L[I], IncludeTrailingPathDelimiter(ABackupDir) + L[I]) then Exit;
    end;
    Result := srSame;
  finally
    L.Free;
  end;
end;

type
  TCheckResult = (ckWhole, ckInUse, ckDamaged);

function CheckSnapshot(const AFile: string; const AMagic: AnsiString; out AWhy: string): TCheckResult;
var
  Gen: QWord;
  Body: TBytes;
begin
  Body := nil;
  AWhy := '';
  try
    case LoadSnapshotEx(LP(AFile), AMagic, Gen, Body, AWhy, BACKUP_OPEN_TRIES) of
      dlLoaded: Result := ckWhole;
      dlInUse: Result := ckInUse;
    else
      Result := ckDamaged;
    end;
  except
    on E: Exception do
    begin
      AWhy := E.Message;
      Result := ckDamaged;
    end;
  end;
  if (Result = ckDamaged) and (AWhy = '') then AWhy := 'not a whole file of its kind';
  if (Result = ckInUse) and (AWhy = '') then AWhy := 'the copy is in use';
end;

function RunDataBackup(const ADataDir: string; const AItems: TBackupItems; ADay: TDateTime; AKeep: Integer;
  out AReport: TBackupReport; ACancel: PBoolean): Boolean;
var
  Data, Root, Final, Temp, Why: string;
  Names, Days: TStringList;
  I, K: Integer;
  Stop: Boolean;

  { one file of the data folder into the temporary folder; False: stop }
  function Take(const ARel: string; const AItem: TBackupItem; AChecked: Boolean): Boolean;
  var
    N: Int64;
    Ok: TCheckResult;
  begin
    Result := True;
    if Cancelled(ACancel) then
    begin
      AReport.Outcome := boCancelled;
      Exit(False);
    end;
    case CopyOne(Data + ARel, Temp + PathDelim + ARel, N, Why) of
      crMissing: Exit;
      crInUse:
        begin
          AReport.Outcome := boSourceInUse;
          AReport.Why := ARel + ': ' + Why;
          Exit(False);
        end;
      crFailed:
        begin
          AReport.Outcome := boFailed;
          AReport.Why := ARel + ': ' + Why;
          Exit(False);
        end;
    end;
    if Assigned(BackupTestBeforeCheck) then BackupTestBeforeCheck(Temp + PathDelim + ARel);
    if AChecked then
    begin
      Why := '';
      if AItem.Kind = bkSnapshot then
        Ok := CheckSnapshot(Temp + PathDelim + ARel, AItem.Magic, Why)
      else
      begin
        try
          if (not Assigned(AItem.Check)) or AItem.Check(LP(Temp + PathDelim + ARel)) then Ok := ckWhole
          else Ok := ckDamaged;
        except
          Ok := ckDamaged;
        end;
        if Ok = ckDamaged then Why := 'it did not pass its check';
      end;
      if Ok = ckInUse then
      begin
        AReport.Outcome := boSourceInUse;
        AReport.Why := ARel + ': ' + Why;
        Exit(False);
      end;
      if Ok = ckDamaged then
      begin
        AReport.Outcome := boSourceDamaged;
        AReport.Why := ARel + ': ' + Why;
        Exit(False);
      end;
    end;
    Inc(AReport.Files);
    Inc(AReport.Bytes, N);
  end;

begin
  AReport := Default(TBackupReport);
  AReport.Outcome := boFailed;
  Result := False;
  try
    Data := IncludeTrailingPathDelimiter(ADataDir);
    Root := BackupRootOf(ADataDir);
    Final := Root + BackupFolderName(ADay);
    Temp := Final + BACKUP_TEMP_EXT;
    if DirectoryExists(LP(Final)) then
    begin
      AReport.Outcome := boAlreadyToday;
      AReport.Folder := Final;
      Exit(True);
    end;
    if not DirectoryExists(LP(ADataDir)) then
    begin
      AReport.Outcome := boNothingToCopy;
      Exit(True);
    end;
    ClearTempFolders(Root);
    { what the newest backup already holds is not copied again }
    Days := TStringList.Create;
    try
      if ListDataBackups(ADataDir, Days) > 0 then
        case SameAsBackup(Data, AItems, Root + Days[Days.Count - 1], ACancel) of
          srSame:
            begin
              AReport.Outcome := boUnchanged;
              AReport.Folder := Root + Days[Days.Count - 1];
              Exit(True);
            end;
          srCancelled:
            begin
              AReport.Outcome := boCancelled;
              Exit(False);
            end;
        end;
    finally
      FreeAndNil(Days);
    end;
    Names := TStringList.Create;
    try
      Stop := False;
      for I := 0 to High(AItems) do
      begin
        case AItems[I].Kind of
          bkSnapshot, bkFile:
            Stop := not Take(AItems[I].Rel, AItems[I], True);
          bkFolder, bkMarked:
            begin
              Names.Clear;
              if AItems[I].Kind = bkFolder then
                CollectFolder(Data + IncludeTrailingPathDelimiter(AItems[I].Rel),
                  IncludeTrailingPathDelimiter(AItems[I].Rel), AItems[I].Mask, Names, 0)
              else
                CollectMarked(Data + IncludeTrailingPathDelimiter(AItems[I].Rel),
                  IncludeTrailingPathDelimiter(AItems[I].Rel), AItems[I].Name, AItems[I].Marker, Names);
              for K := 0 to Names.Count - 1 do
                if not Take(Names[K], AItems[I], False) then
                begin
                  Stop := True;
                  Break;
                end;
            end;
        end;
        if Stop then Break;
      end;
    finally
      Names.Free;
    end;
    if Stop then
    begin
      DeleteTree(Temp);
      Exit(False);
    end;
    if AReport.Files = 0 then
    begin
      DeleteTree(Temp);
      AReport.Outcome := boNothingToCopy;
      Exit(True);
    end;
    if not RenameFile(LP(Temp), LP(Final)) then
    begin
      AReport.Outcome := boFailed;
      AReport.Why := 'the folder ' + Temp + ' could not get its name';
      DeleteTree(Temp);
      Exit(False);
    end;
    AReport.Outcome := boDone;
    AReport.Folder := Final;
    Result := True;
    { the oldest go, never the one just made; a stop asked for ends the
      removal (what is left goes at the next backup) }
    if AKeep < 1 then AKeep := 1;
    Days := TStringList.Create;
    try
      ListDataBackups(ADataDir, Days);
      I := 0;
      while (Days.Count - AReport.Removed > AKeep) and (I < Days.Count) and not Cancelled(ACancel) do
      begin
        { renamed first: a removal stopped half way leaves a .tmp folder,
          which never counts and goes at the next run, not a dated folder
          with some of its files }
        if (Days[I] <> BackupFolderName(ADay)) and IsBackupFolderName(Days[I]) then
          if RenameFile(LP(Root + Days[I]), LP(Root + Days[I] + BACKUP_TEMP_EXT)) then
          begin
            Inc(AReport.Removed);
            DeleteTree(Root + Days[I] + BACKUP_TEMP_EXT, ACancel);
          end
          else Break;
        Inc(I);
      end;
    finally
      Days.Free;
    end;
  except
    on E: Exception do
    begin
      if AReport.Outcome = boDone then Exit(True);
      AReport.Outcome := boFailed;
      AReport.Why := E.Message;
      Result := False;
    end;
  end;
end;

function BackupReportText(const AReport: TBackupReport): string;
var
  Fmt: TFormatSettings;
begin
  { the log is kept: a point, whatever the PC's notation }
  Fmt := DefaultFormatSettings;
  Fmt.DecimalSeparator := '.';
  Fmt.ThousandSeparator := #0;
  case AReport.Outcome of
    boDone:
      begin
        Result := Format('[Backup] Data backed up to %s (%d files, %.1f MB)',
          [AReport.Folder, AReport.Files, AReport.Bytes / (1024 * 1024)], Fmt);
        if AReport.Removed = 1 then Result := Result + '; 1 older backup removed'
        else if AReport.Removed > 1 then Result := Result + Format('; %d older backups removed', [AReport.Removed]);
      end;
    boAlreadyToday: Result := '[Backup] Today''s backup is there: ' + AReport.Folder;
    boUnchanged: Result := '[Backup] Nothing changed since the backup in ' + AReport.Folder;
    boNothingToCopy: Result := '[Backup] No data to back up yet';
    boSourceInUse: Result := '[Backup] No backup today, a file is in use: ' + AReport.Why;
    boSourceDamaged: Result := '[Backup] No backup today, a file is not whole: ' + AReport.Why +
      '. The older backups are kept.';
    boCancelled: Result := '[Backup] The backup was stopped; nothing was left behind';
  else
    Result := '[Backup] The backup could not be written: ' + AReport.Why;
  end;
end;

end.
