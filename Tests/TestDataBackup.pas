unit TestDataBackup;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestDataBackup
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The dated backup of the data folder (uDataBackup), in a scratch folder: a
  backup holds every file as it was and nothing else; one a day; a damaged
  snapshot, a file that fails its check and a file in use stop the day's
  backup and leave the older ones; the newest are kept and no foreign name
  is touched; nothing to copy makes no folder; a leftover temporary folder
  never counts; a backup folder that cannot be written; the folder names.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uDataBackup, uDbStore;

type
  TTestDataBackup = class(TTestCase)
  private
    FDir, FData: string;
    function Items: TBackupItems;
    procedure MakeData;
    procedure WriteText(const ARel, AText: string);
    procedure WriteSnapshot(const ARel: string; const AMagic: AnsiString; ASize: Integer; ASeed: Byte);
    function Bytes(const AFile: string): TBytes;
    function Same(const A, B: string): Boolean;
    function Day(AIndex: Integer): TDateTime;
    function BackupOf(AIndex: Integer): string;
    function Back(AIndex: Integer; AKeep: Integer = BACKUP_KEEP_DEFAULT): TBackupReport;
    function RunAt(AIndex: Integer): TBackupReport;
    function CountIn(const ADir: string): Integer;
    function Days: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ABackupHoldsEveryFileAsItWas;
    procedure ASecondRunTheSameDayDoesNothing;
    procedure ADamagedSnapshotStopsTheDayAndKeepsTheOlderOnes;
    procedure AFileThatFailsItsCheckStopsTheDay;
    procedure AFileInUseStopsTheDay;
    procedure OnlyTheNewestAreKept;
    procedure NoForeignNameIsTouched;
    procedure NothingToCopyMakesNoFolder;
    procedure ALeftoverTemporaryFolderNeverCounts;
    procedure ABackupFolderThatCannotBeWritten;
    procedure TheFolderNames;
    procedure TheLineForTheLog;
    procedure ADayWithoutAChangeGetsNoBackup;
    procedure TheBackupsKeptAreTheLatestDifferentStates;
    procedure ABackupAskedToStopLeavesNothing;
    procedure ASaveWhileTheBackupReadsIsNotRefused;
    procedure ALongPathIsBackedUp;
    procedure AStopDuringTheComparisonEndsIt;
    procedure ACopyHeldDuringItsCheckIsInUseNotDamaged;
    procedure TheProgramsOwnItems;
    procedure TheThreadMakesTheBackupOfTheProgramsFiles;
    procedure TheSettingIsOnUnlessSwitchedOff;
  end;

implementation

uses
  TestHelpers, uAppBackup, uSettingsManager;

const
  MAGIC_A: AnsiString = 'TESTSTAT';
  MAGIC_B: AnsiString = 'TESTPLST';
  MAGIC_C: AnsiString = 'TESTLIBR';
  INI_GOOD = '[Main]' + #13#10 + 'SettingsOfBuild=33' + #13#10 + '[End]' + #13#10 + 'Complete=1' + #13#10;

{ the check of the settings file, as the program's own would be given }
function EndsComplete(const AFile: string): Boolean;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.LoadFromFile(AFile);
    Result := (SL.Count > 0) and (SL[SL.Count - 1] = 'Complete=1');
  finally
    SL.Free;
  end;
end;

procedure TTestDataBackup.SetUp;
begin
  FDir := CreateTestDir;
  FData := FDir + 'Data' + PathDelim;
  ForceDirectories(FData);
end;

procedure TTestDataBackup.TearDown;
begin
  RemoveTestTree(FDir);
end;

function TTestDataBackup.Items: TBackupItems;
begin
  Result := nil;
  AddBackupItem(Result, BackupSnapshot('Library' + PathDelim + 'stats.adb', MAGIC_A));
  AddBackupItem(Result, BackupFile('Library' + PathDelim + 'stats.jnl'));
  AddBackupItem(Result, BackupSnapshot('Playlists' + PathDelim + 'playlists.adb', MAGIC_B));
  AddBackupItem(Result, BackupSnapshot('Library' + PathDelim + 'library.adb', MAGIC_C));
  AddBackupItem(Result, BackupFile('Settings.ini', @EndsComplete));
  AddBackupItem(Result, BackupFolder('Equalizer', '*.txt'));
  AddBackupItem(Result, BackupMarked('MusicInfo', 'artist_bio.txt', 'artist_bio.user'));
end;

procedure TTestDataBackup.WriteText(const ARel, AText: string);
var
  B: TBytes;
begin
  ForceDirectories(ExtractFileDir(FData + ARel));
  B := nil;
  SetLength(B, Length(AText));
  if AText <> '' then Move(AText[1], B[0], Length(AText));
  WriteFileBytes(FData + ARel, B);
end;

procedure TTestDataBackup.WriteSnapshot(const ARel: string; const AMagic: AnsiString; ASize: Integer; ASeed: Byte);
var
  Body: TBytes;
  I: Integer;
  Why: string;
begin
  ForceDirectories(ExtractFileDir(FData + ARel));
  Body := nil;
  Why := '';
  SetLength(Body, ASize);
  for I := 0 to ASize - 1 do Body[I] := Byte(I * 7 + ASeed);
  AssertTrue('The test snapshot is written: ' + Why, SaveSnapshot(FData + ARel, AMagic, 5, Body, Why));
end;

procedure TTestDataBackup.MakeData;
begin
  WriteSnapshot('Library' + PathDelim + 'stats.adb', MAGIC_A, 3000, 1);
  WriteText('Library' + PathDelim + 'stats.jnl', 'journal bytes');
  WriteSnapshot('Playlists' + PathDelim + 'playlists.adb', MAGIC_B, 800, 2);
  WriteSnapshot('Library' + PathDelim + 'library.adb', MAGIC_C, 50000, 3);
  WriteText('Settings.ini', INI_GOOD);
  WriteText('Equalizer' + PathDelim + 'Sundara.txt', 'Preamp: -6 dB');
  WriteText('Equalizer' + PathDelim + 'Originals' + PathDelim + 'Sundara.txt', 'Preamp: -5 dB');
  WriteText('Equalizer' + PathDelim + 'notes.doc', 'not a profile');
  { an own biography, and a downloaded one }
  WriteText('MusicInfo' + PathDelim + 'Own Artist' + PathDelim + 'artist_bio.txt', 'written by hand');
  WriteText('MusicInfo' + PathDelim + 'Own Artist' + PathDelim + 'artist_bio.user', '');
  WriteText('MusicInfo' + PathDelim + 'Own Artist' + PathDelim + 'artist_image.jpg', 'picture');
  WriteText('MusicInfo' + PathDelim + 'Fetched Artist' + PathDelim + 'artist_bio.txt', 'downloaded');
  { what no item names }
  WriteText('AppLog.txt', 'a log');
  WriteText('Library' + PathDelim + 'headroom.adb', 'peaks');
end;

function TTestDataBackup.Bytes(const AFile: string): TBytes;
begin
  Result := ReadFileBytes(AFile);
end;

function TTestDataBackup.Same(const A, B: string): Boolean;
var
  X, Y: TBytes;
begin
  if not (FileExists(A) and FileExists(B)) then Exit(False);
  X := Bytes(A);
  Y := Bytes(B);
  Result := (Length(X) = Length(Y)) and ((Length(X) = 0) or CompareMem(@X[0], @Y[0], Length(X)));
end;

function TTestDataBackup.Day(AIndex: Integer): TDateTime;
begin
  Result := EncodeDate(2026, 12, 1) + AIndex;
end;

function TTestDataBackup.BackupOf(AIndex: Integer): string;
begin
  Result := BackupRootOf(FData) + BackupFolderName(Day(AIndex)) + PathDelim;
end;

{ the backup of a day on which something changed (a profile of that day) }
function TTestDataBackup.Back(AIndex: Integer; AKeep: Integer): TBackupReport;
begin
  WriteText('Equalizer' + PathDelim + 'Changed.txt', 'Preamp: -' + IntToStr(AIndex) + ' dB');
  RunDataBackup(FData, Items, Day(AIndex), AKeep, Result);
end;

{ the backup of a day with the data as it is }
function TTestDataBackup.RunAt(AIndex: Integer): TBackupReport;
begin
  RunDataBackup(FData, Items, Day(AIndex), BACKUP_KEEP_DEFAULT, Result);
end;

function TTestDataBackup.CountIn(const ADir: string): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then Inc(Result, CountIn(IncludeTrailingPathDelimiter(ADir) + SR.Name))
      else Inc(Result);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

function TTestDataBackup.Days: string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ListDataBackups(FData, L);
    L.Delimiter := ' ';
    L.StrictDelimiter := True;
    Result := L.DelimitedText;
  finally
    L.Free;
  end;
end;

procedure TTestDataBackup.ABackupHoldsEveryFileAsItWas;
const
  COPIED: array[0..8] of string = (
    'Library\stats.adb', 'Library\stats.jnl', 'Playlists\playlists.adb', 'Library\library.adb', 'Settings.ini',
    'Equalizer\Sundara.txt', 'Equalizer\Originals\Sundara.txt', 'MusicInfo\Own Artist\artist_bio.txt',
    'MusicInfo\Own Artist\artist_bio.user');
var
  R: TBackupReport;
  I: Integer;
  Total: Int64;
begin
  MakeData;
  AssertTrue(RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals('Done', Ord(boDone), Ord(R.Outcome));
  AssertEquals('The folder of the day', ExcludeTrailingPathDelimiter(BackupOf(0)), R.Folder);
  AssertEquals('2026-12-01', ExtractFileName(R.Folder));
  Total := 0;
  for I := 0 to High(COPIED) do
  begin
    AssertTrue(COPIED[I] + ' is there, byte for byte', Same(FData + COPIED[I], BackupOf(0) + COPIED[I]));
    Inc(Total, Length(Bytes(FData + COPIED[I])));
  end;
  AssertEquals('The files counted', Length(COPIED), R.Files);
  AssertEquals('The bytes counted', Total, R.Bytes);
  AssertEquals('Nothing else in the backup', Length(COPIED), CountIn(BackupOf(0)));
  AssertFalse('No downloaded biography', DirectoryExists(BackupOf(0) + 'MusicInfo\Fetched Artist'));
  AssertFalse('No picture', FileExists(BackupOf(0) + 'MusicInfo\Own Artist\artist_image.jpg'));
  AssertFalse('No file of another kind', FileExists(BackupOf(0) + 'Equalizer\notes.doc'));
  AssertFalse('Nothing that no item names', FileExists(BackupOf(0) + 'AppLog.txt'));
  AssertFalse('No temporary folder left', DirectoryExists(ExcludeTrailingPathDelimiter(BackupOf(0)) + BACKUP_TEMP_EXT));
  AssertEquals('Nothing removed', 0, R.Removed);
  AssertEquals('2026-12-01', Days);
  { the data itself is as it was }
  AssertTrue(FileExists(FData + 'AppLog.txt'));
  AssertEquals(14, CountIn(FData) - CountIn(BackupRootOf(FData)));
end;

procedure TTestDataBackup.ASecondRunTheSameDayDoesNothing;
var
  R: TBackupReport;
  Before: TBytes;
begin
  MakeData;
  Back(0);
  Before := Bytes(BackupOf(0) + 'Settings.ini');
  WriteText('Settings.ini', '[Main]' + #13#10 + 'Changed=1' + #13#10 + 'Complete=1');
  WriteSnapshot('Library' + PathDelim + 'stats.adb', MAGIC_A, 100, 9);
  AssertTrue(RunDataBackup(FData, Items, Day(0) + 0.9, 7, R));
  AssertEquals('The day has its backup', Ord(boAlreadyToday), Ord(R.Outcome));
  AssertEquals(0, R.Files);
  AssertEquals(Length(Before), Length(Bytes(BackupOf(0) + 'Settings.ini')));
  AssertFalse('The backup keeps the morning''s file', Same(FData + 'Library\stats.adb', BackupOf(0) + 'Library\stats.adb'));
  { the next day is a new one, with the files as they are then }
  R := Back(1);
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertTrue(Same(FData + 'Library\stats.adb', BackupOf(1) + 'Library\stats.adb'));
  AssertEquals('2026-12-01 2026-12-02', Days);
end;

procedure TTestDataBackup.ADamagedSnapshotStopsTheDayAndKeepsTheOlderOnes;
var
  R: TBackupReport;
  B: TBytes;
  I: Integer;
begin
  MakeData;
  for I := 0 to 6 do Back(I);
  AssertEquals(7, ListDataBackups(FData, nil));
  { one byte of the playlists turns }
  B := Bytes(FData + 'Playlists\playlists.adb');
  B[Length(B) div 2] := B[Length(B) div 2] xor $40;
  WriteFileBytes(FData + 'Playlists\playlists.adb', B);
  AssertFalse(RunDataBackup(FData, Items, Day(7), 7, R));
  AssertEquals('Not whole', Ord(boSourceDamaged), Ord(R.Outcome));
  AssertTrue('The file is named: ' + R.Why, Pos('playlists.adb', R.Why) > 0);
  AssertFalse('No folder for the day', DirectoryExists(BackupOf(7)));
  AssertFalse('No temporary folder', DirectoryExists(ExcludeTrailingPathDelimiter(BackupOf(7)) + BACKUP_TEMP_EXT));
  AssertEquals('All seven older ones stay', 7, ListDataBackups(FData, nil));
  AssertTrue('The oldest too', DirectoryExists(BackupOf(0)));
  AssertEquals(0, R.Removed);
  { a file of another kind under a store's name }
  WriteSnapshot('Playlists' + PathDelim + 'playlists.adb', MAGIC_A, 800, 2);
  AssertFalse(RunDataBackup(FData, Items, Day(7), 7, R));
  AssertEquals('Another kind of file', Ord(boSourceDamaged), Ord(R.Outcome));
  { cut off }
  WriteSnapshot('Playlists' + PathDelim + 'playlists.adb', MAGIC_B, 800, 2);
  B := Bytes(FData + 'Playlists\playlists.adb');
  SetLength(B, Length(B) - 10);
  WriteFileBytes(FData + 'Playlists\playlists.adb', B);
  AssertFalse(RunDataBackup(FData, Items, Day(7), 7, R));
  AssertEquals('Cut off', Ord(boSourceDamaged), Ord(R.Outcome));
  AssertEquals(7, ListDataBackups(FData, nil));
  { whole again (and changed): the day gets its backup and the oldest goes }
  WriteSnapshot('Playlists' + PathDelim + 'playlists.adb', MAGIC_B, 800, 77);
  AssertTrue(RunDataBackup(FData, Items, Day(7), 7, R));
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertEquals(1, R.Removed);
  AssertFalse(DirectoryExists(BackupOf(0)));
end;

procedure TTestDataBackup.AFileThatFailsItsCheckStopsTheDay;
var
  R: TBackupReport;
begin
  MakeData;
  Back(0);
  WriteText('Settings.ini', '[Main]' + #13#10 + 'SettingsOfBuild=33' + #13#10 + '[En');
  AssertFalse(RunDataBackup(FData, Items, Day(1), 7, R));
  AssertEquals(Ord(boSourceDamaged), Ord(R.Outcome));
  AssertTrue(R.Why, Pos('Settings.ini', R.Why) > 0);
  AssertFalse(DirectoryExists(BackupOf(1)));
  AssertEquals('2026-12-01', Days);
  AssertTrue('The good one of yesterday is there', Same(BackupOf(0) + 'Settings.ini', BackupOf(0) + 'Settings.ini') and
    (Length(Bytes(BackupOf(0) + 'Settings.ini')) = Length(INI_GOOD)));
end;

procedure TTestDataBackup.AFileInUseStopsTheDay;
var
  R: TBackupReport;
  Held: TFileStream;
begin
  MakeData;
  Back(0);
  WriteText('Settings.ini', '[Main]' + #13#10 + 'Changed=1' + #13#10 + 'Complete=1');
  Held := TFileStream.Create(FData + 'Library' + PathDelim + 'stats.adb', fmOpenReadWrite or fmShareExclusive);
  try
    AssertFalse(RunDataBackup(FData, Items, Day(1), 7, R));
    AssertEquals('In use', Ord(boSourceInUse), Ord(R.Outcome));
    AssertTrue(R.Why, Pos('stats.adb', R.Why) > 0);
    AssertFalse(DirectoryExists(BackupOf(1)));
    AssertFalse(DirectoryExists(ExcludeTrailingPathDelimiter(BackupOf(1)) + BACKUP_TEMP_EXT));
    AssertEquals('2026-12-01', Days);
  finally
    Held.Free;
  end;
  { let go: the same day gets its backup }
  AssertTrue(RunDataBackup(FData, Items, Day(1), 7, R));
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  { a file another program only reads is copied }
  WriteText('Settings.ini', '[Main]' + #13#10 + 'Changed=2' + #13#10 + 'Complete=1');
  Held := TFileStream.Create(FData + 'Library' + PathDelim + 'stats.adb', fmOpenRead or fmShareDenyNone);
  try
    AssertTrue(RunDataBackup(FData, Items, Day(2), 7, R));
    AssertEquals(Ord(boDone), Ord(R.Outcome));
  finally
    Held.Free;
  end;
  { nothing changed since, but a file cannot be read: that is not "unchanged" }
  Held := TFileStream.Create(FData + 'Library' + PathDelim + 'stats.adb', fmOpenReadWrite or fmShareExclusive);
  try
    AssertFalse(RunDataBackup(FData, Items, Day(3), 7, R));
    AssertEquals('A file that cannot be read is not known to be the same', Ord(boSourceInUse), Ord(R.Outcome));
  finally
    Held.Free;
  end;
  AssertTrue(RunDataBackup(FData, Items, Day(3), 7, R));
  AssertEquals('Readable again: unchanged', Ord(boUnchanged), Ord(R.Outcome));
end;

procedure TTestDataBackup.OnlyTheNewestAreKept;
var
  R: TBackupReport;
  I: Integer;
begin
  MakeData;
  for I := 0 to 8 do
  begin
    R := Back(I);
    AssertEquals(Ord(boDone), Ord(R.Outcome));
    if I < 7 then AssertEquals(0, R.Removed) else AssertEquals('One goes for the one that comes', 1, R.Removed);
  end;
  AssertEquals('2026-12-03 2026-12-04 2026-12-05 2026-12-06 2026-12-07 2026-12-08 2026-12-09', Days);
  { fewer to keep: the oldest go at the next backup }
  R := Back(9, 3);
  AssertEquals(5, R.Removed);
  AssertEquals('2026-12-08 2026-12-09 2026-12-10', Days);
  { none to keep is one: the one just made }
  R := Back(10, 0);
  AssertEquals('2026-12-11', Days);
  R := Back(11, -5);
  AssertEquals('2026-12-12', Days);
  { a day earlier than what is there (the clock was set back): it is made
    and is not the one that goes at once }
  R := Back(12, 2);
  R := Back(5, 2);
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertTrue('The one just made stays', DirectoryExists(BackupOf(5)));
  AssertEquals(2, ListDataBackups(FData, nil));
end;

procedure TTestDataBackup.NoForeignNameIsTouched;
var
  Root: string;
  I: Integer;
begin
  MakeData;
  Root := BackupRootOf(FData);
  ForceDirectories(Root + 'mine');
  WriteText('Backups\mine\keep.txt', 'x');
  ForceDirectories(Root + '2026-11-01 copy');
  WriteText('Backups\2026-11-01 copy\keep.txt', 'x');
  ForceDirectories(Root + '2026-13-45');
  ForceDirectories(Root + '26-11-01');
  ForceDirectories(Root + '2026-11-01.old');
  WriteText('Backups\2026-11-02', 'a file with a date for a name');
  WriteText('Backups\notes.txt', 'x');
  for I := 0 to 9 do Back(I, 2);
  AssertEquals('2026-12-09 2026-12-10', Days);
  AssertTrue(FileExists(Root + 'mine\keep.txt'));
  AssertTrue(FileExists(Root + '2026-11-01 copy\keep.txt'));
  AssertTrue(DirectoryExists(Root + '2026-13-45'));
  AssertTrue(DirectoryExists(Root + '26-11-01'));
  AssertTrue(DirectoryExists(Root + '2026-11-01.old'));
  AssertTrue(FileExists(Root + '2026-11-02'));
  AssertTrue(FileExists(Root + 'notes.txt'));
end;

procedure TTestDataBackup.NothingToCopyMakesNoFolder;
var
  R: TBackupReport;
begin
  AssertTrue(RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals(Ord(boNothingToCopy), Ord(R.Outcome));
  AssertFalse(DirectoryExists(BackupOf(0)));
  AssertEquals(0, ListDataBackups(FData, nil));
  { a data folder that is not there }
  AssertTrue(RunDataBackup(FDir + 'Nowhere', Items, Day(0), 7, R));
  AssertEquals(Ord(boNothingToCopy), Ord(R.Outcome));
  AssertFalse(DirectoryExists(FDir + 'Nowhere'));
  { no items at all }
  MakeData;
  AssertTrue(RunDataBackup(FData, nil, Day(0), 7, R));
  AssertEquals(Ord(boNothingToCopy), Ord(R.Outcome));
  { one file alone is a backup }
  DeleteFile(FData + 'Library\stats.adb');
  DeleteFile(FData + 'Library\library.adb');
  DeleteFile(FData + 'Playlists\playlists.adb');
  AssertTrue(RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertFalse('A missing file is left out', FileExists(BackupOf(0) + 'Library\stats.adb'));
  AssertTrue(FileExists(BackupOf(0) + 'Settings.ini'));
end;

procedure TTestDataBackup.ALeftoverTemporaryFolderNeverCounts;
var
  Root: string;
  R: TBackupReport;
begin
  MakeData;
  Root := BackupRootOf(FData);
  WriteText('Backups\2026-11-20.tmp\Library\stats.adb', 'half a copy');
  WriteText('Backups\2026-12-02.tmp\Settings.ini', 'half a copy of the day to come');
  AssertEquals('Not a backup', 0, ListDataBackups(FData, nil));
  R := Back(1);
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertFalse('The old one is cleared', DirectoryExists(Root + '2026-11-20.tmp'));
  AssertFalse('The day''s own is used up', DirectoryExists(Root + '2026-12-02.tmp'));
  AssertTrue('The day holds the real file', Same(FData + 'Settings.ini', BackupOf(1) + 'Settings.ini'));
  AssertEquals('2026-12-02', Days);
end;

procedure TTestDataBackup.ABackupFolderThatCannotBeWritten;
var
  R: TBackupReport;
begin
  MakeData;
  { a file where the backups' folder should be }
  WriteText('Backups', 'in the way');
  AssertFalse(RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals(Ord(boFailed), Ord(R.Outcome));
  AssertTrue('A reason is given', R.Why <> '');
  AssertTrue('The file in the way stays', FileExists(FData + 'Backups'));
  AssertTrue('The data is untouched', FileExists(FData + 'Settings.ini') and FileExists(FData + 'Library\stats.adb'));
end;

procedure TTestDataBackup.TheFolderNames;
const
  GOOD: array[0..3] of string = ('2026-12-17', '2024-02-29', '0001-01-01', '9999-12-31');
  BAD: array[0..11] of string = ('', '2026-12-1', '2026-1-17', '26-12-17', '2026-13-01', '2026-02-30', '2025-02-29',
    '2026/12/17', '2026-12-17 ', '2026-12-17.tmp', 'abcd-ef-gh', '0000-01-01');
var
  S: string;
begin
  AssertEquals('2026-12-17', BackupFolderName(EncodeDate(2026, 12, 17)));
  AssertEquals('The time of day does not count', '2026-01-05', BackupFolderName(EncodeDate(2026, 1, 5) + 0.999));
  for S in GOOD do AssertTrue('"' + S + '" is a day', IsBackupFolderName(S));
  for S in BAD do AssertFalse('"' + S + '" is none', IsBackupFolderName(S));
  AssertEquals(IncludeTrailingPathDelimiter(FData) + 'Backups' + PathDelim, BackupRootOf(FData));
  AssertEquals('With or without the last delimiter', BackupRootOf(FData), BackupRootOf(ExcludeTrailingPathDelimiter(FData)));
end;

procedure TTestDataBackup.TheLineForTheLog;
var
  R: TBackupReport;
begin
  R := Default(TBackupReport);
  R.Outcome := boDone;
  R.Folder := 'D:\Data\Backups\2026-12-17';
  R.Files := 9;
  R.Bytes := 16 * 1024 * 1024 + 512 * 1024;
  AssertEquals('[Backup] Data backed up to D:\Data\Backups\2026-12-17 (9 files, 16.5 MB)', BackupReportText(R));
  R.Removed := 1;
  AssertTrue(Pos('; 1 older backup removed', BackupReportText(R)) > 0);
  R.Removed := 3;
  AssertTrue(Pos('; 3 older backups removed', BackupReportText(R)) > 0);
  R.Outcome := boSourceDamaged;
  R.Why := 'Library\stats.adb: checksum';
  AssertTrue(Pos('not whole: Library\stats.adb: checksum', BackupReportText(R)) > 0);
  AssertTrue(Pos('older backups are kept', BackupReportText(R)) > 0);
  R.Outcome := boSourceInUse;
  AssertTrue(Pos('in use', BackupReportText(R)) > 0);
  R.Outcome := boFailed;
  AssertTrue(Pos('could not be written', BackupReportText(R)) > 0);
  R.Outcome := boAlreadyToday;
  AssertTrue(Pos('Today''s backup is there', BackupReportText(R)) > 0);
  R.Outcome := boNothingToCopy;
  AssertTrue(Pos('No data', BackupReportText(R)) > 0);
end;

{ Every file as in the newest backup: no folder for the day, nothing
  removed. Any change makes a backup: a byte in a file, a file more, a file
  less, a file that is no longer whole stops the day as before. }
procedure TTestDataBackup.ADayWithoutAChangeGetsNoBackup;
var
  R: TBackupReport;
  B: TBytes;
begin
  MakeData;
  AssertTrue(RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertTrue(RunDataBackup(FData, Items, Day(1), 7, R));
  AssertEquals('Nothing changed', Ord(boUnchanged), Ord(R.Outcome));
  AssertEquals('The backup that holds it', ExcludeTrailingPathDelimiter(BackupOf(0)), R.Folder);
  AssertEquals(0, R.Files);
  AssertFalse(DirectoryExists(BackupOf(1)));
  AssertFalse(DirectoryExists(ExcludeTrailingPathDelimiter(BackupOf(1)) + BACKUP_TEMP_EXT));
  AssertEquals('2026-12-01', Days);
  { what no item names may change without a backup }
  WriteText('AppLog.txt', 'another log');
  WriteText('MusicInfo' + PathDelim + 'Fetched Artist' + PathDelim + 'artist_bio.txt', 'downloaded again');
  AssertTrue(RunDataBackup(FData, Items, Day(1), 7, R));
  AssertEquals(Ord(boUnchanged), Ord(R.Outcome));
  { one byte of a small file }
  WriteText('Library' + PathDelim + 'stats.jnl', 'journal bytez');
  AssertTrue(RunDataBackup(FData, Items, Day(1), 7, R));
  AssertEquals('A changed byte', Ord(boDone), Ord(R.Outcome));
  AssertTrue(Same(FData + 'Library\stats.jnl', BackupOf(1) + 'Library\stats.jnl'));
  { a file more }
  AssertEquals(Ord(boUnchanged), Ord(RunAt(2).Outcome));
  WriteText('Equalizer' + PathDelim + 'New.txt', 'Preamp: 0 dB');
  AssertEquals('A file more', Ord(boDone), Ord(RunAt(2).Outcome));
  { a file less }
  AssertEquals(Ord(boUnchanged), Ord(RunAt(3).Outcome));
  DeleteFile(FData + 'Equalizer' + PathDelim + 'New.txt');
  AssertEquals('A file less', Ord(boDone), Ord(RunAt(3).Outcome));
  AssertFalse(FileExists(BackupOf(3) + 'Equalizer\New.txt'));
  { the same length, other bytes, deep in the largest file }
  AssertEquals(Ord(boUnchanged), Ord(RunAt(4).Outcome));
  WriteSnapshot('Library' + PathDelim + 'library.adb', MAGIC_C, 50000, 4);
  AssertEquals('Other bytes of the same length', Ord(boDone), Ord(RunAt(4).Outcome));
  { a file that is not whole is still a stopped day, not "unchanged" or a copy }
  B := Bytes(FData + 'Playlists\playlists.adb');
  B[Length(B) div 2] := B[Length(B) div 2] xor 1;
  WriteFileBytes(FData + 'Playlists\playlists.adb', B);
  AssertEquals(Ord(boSourceDamaged), Ord(RunAt(5).Outcome));
  AssertEquals('2026-12-01 2026-12-02 2026-12-03 2026-12-04 2026-12-05', Days);
end;

{ days without a change do not push the older states out }
procedure TTestDataBackup.TheBackupsKeptAreTheLatestDifferentStates;
var
  I: Integer;
  R: TBackupReport;
begin
  MakeData;
  Back(0, 3);
  Back(1, 3);
  Back(2, 3);
  AssertEquals('2026-12-01 2026-12-02 2026-12-03', Days);
  { a month in which nothing changes }
  for I := 3 to 30 do
  begin
    AssertTrue(RunDataBackup(FData, Items, Day(I), 3, R));
    AssertEquals(Ord(boUnchanged), Ord(R.Outcome));
    AssertEquals(0, R.Removed);
  end;
  AssertEquals('All three states are still there', '2026-12-01 2026-12-02 2026-12-03', Days);
  { the next change is the next state }
  R := Back(31, 3);
  AssertEquals(Ord(boDone), Ord(R.Outcome));
  AssertEquals(1, R.Removed);
  AssertEquals('2026-12-02 2026-12-03 2027-01-01', Days);
end;

var
  SaveTarget: string;      // the file the hook saves over
  SaveTries, SaveFails: Integer;
  HeldCopy: TFileStream;   // a copy the hook holds during its check

{ the program saves its store while the backup has just read it }
procedure SaveOverTheSource(const AFile: string);
var
  Body: TBytes;
  Why: string;
begin
  if not SameText(AFile, SaveTarget) then Exit;
  Body := nil;
  SetLength(Body, 4000);
  FillChar(Body[0], Length(Body), 7);
  Inc(SaveTries);
  if not SaveSnapshot(AFile, 'TESTSTAT', 6, Body, Why) then Inc(SaveFails);
end;

procedure HoldTheCopy(const ACopy: string);
begin
  if (HeldCopy = nil) and SameText(ExtractFileName(ACopy), 'stats.adb') then
    HeldCopy := TFileStream.Create(ACopy, fmOpenReadWrite or fmShareExclusive);
end;

{ The program replaces a file by renaming a new one over it, which Windows
  refuses while anyone holds the file open: the backup reads a file whole
  and lets it go before anything else, so a save that meets the backup -
  in the copy and in the comparison - goes through }
procedure TTestDataBackup.ASaveWhileTheBackupReadsIsNotRefused;
var
  R: TBackupReport;
begin
  MakeData;
  SaveTarget := FData + 'Library' + PathDelim + 'stats.adb';
  SaveTries := 0;
  SaveFails := 0;
  BackupTestAfterRead := @SaveOverTheSource;
  try
    { the copy }
    AssertTrue(RunDataBackup(FData, Items, Day(0), 7, R));
    AssertEquals(Ord(boDone), Ord(R.Outcome));
    AssertTrue('The save was tried', SaveTries > 0);
    AssertEquals('No save was refused while copying', 0, SaveFails);
    { the comparison of an unchanged day (the hook changes the file: the
      next day is then a backup, not "unchanged" - either way no save fails) }
    SaveTries := 0;
    RunDataBackup(FData, Items, Day(1), 7, R);
    AssertTrue('The save was tried', SaveTries > 0);
    AssertEquals('No save was refused while comparing', 0, SaveFails);
  finally
    BackupTestAfterRead := nil;
  end;
end;

{ a source near the old limit of 260 characters: its copy is 23 longer }
procedure TTestDataBackup.ALongPathIsBackedUp;
var
  R: TBackupReport;
  Artist, Rel: string;
begin
  MakeData;
  Artist := StringOfChar('a', 250 - Length(FData + 'MusicInfo\\artist_bio.user'));
  Rel := 'MusicInfo' + PathDelim + Artist + PathDelim;
  AssertTrue('The source is below 260', Length(FData + Rel + 'artist_bio.user') < 260);
  AssertTrue('The copy is above 260', Length(BackupOf(0) + '.tmp\\' + Rel + 'artist_bio.user') > 260);
  ForceDirectories(FData + Rel);
  WriteText(Rel + 'artist_bio.txt', 'by hand');
  WriteText(Rel + 'artist_bio.user', '');
  AssertTrue(RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals(R.Why, Ord(boDone), Ord(R.Outcome));
  AssertTrue(FileExists('\\?\' + BackupOf(0) + Rel + 'artist_bio.txt'));
  { and it goes again with its backup }
  AssertTrue(RunDataBackup(FData, Items, Day(1), 7, R));
  AssertEquals('Unchanged, the long one compared too', Ord(boUnchanged), Ord(R.Outcome));
  Back(2, 1);
  Back(3, 1);
  AssertFalse('The old backup with the long path is gone', DirectoryExists(BackupOf(0)));
end;

procedure TTestDataBackup.AStopDuringTheComparisonEndsIt;
var
  R: TBackupReport;
  Stop: Boolean;
begin
  MakeData;
  Back(0);
  Stop := True;
  AssertFalse(RunDataBackup(FData, Items, Day(1), 7, R, @Stop));
  AssertEquals('Stopped, not compared to the end', Ord(boCancelled), Ord(R.Outcome));
  AssertEquals('2026-12-01', Days);
end;

{ a copy held for a moment by another program (a virus scanner) while it is
  checked is "in use", not "not whole" }
procedure TTestDataBackup.ACopyHeldDuringItsCheckIsInUseNotDamaged;
var
  R: TBackupReport;
begin
  MakeData;
  HeldCopy := nil;
  BackupTestBeforeCheck := @HoldTheCopy;
  try
    AssertFalse(RunDataBackup(FData, Items, Day(0), 7, R));
    AssertNotNull('The copy was held', HeldCopy);
    AssertEquals('In use', Ord(boSourceInUse), Ord(R.Outcome));
  finally
    BackupTestBeforeCheck := nil;
    FreeAndNil(HeldCopy);
  end;
  AssertTrue('Let go: the day gets its backup', RunDataBackup(FData, Items, Day(0), 7, R));
  AssertEquals(Ord(boDone), Ord(R.Outcome));
end;

procedure TTestDataBackup.ABackupAskedToStopLeavesNothing;
var
  R: TBackupReport;
  Stop: Boolean;
begin
  MakeData;
  Back(0);
  WriteText('Settings.ini', '[Main]' + #13#10 + 'Changed=3' + #13#10 + 'Complete=1');
  Stop := True;
  AssertFalse(RunDataBackup(FData, Items, Day(1), 7, R, @Stop));
  AssertEquals('Stopped', Ord(boCancelled), Ord(R.Outcome));
  AssertFalse(DirectoryExists(BackupOf(1)));
  AssertFalse(DirectoryExists(ExcludeTrailingPathDelimiter(BackupOf(1)) + BACKUP_TEMP_EXT));
  AssertEquals('2026-12-01', Days);
  Stop := False;
  AssertTrue(RunDataBackup(FData, Items, Day(1), 7, R, @Stop));
  AssertEquals(Ord(boDone), Ord(R.Outcome));
end;

{ what the program hands over: each store's journal in front of its
  snapshot, the settings with their check, the profiles, the own biographies }
procedure TTestDataBackup.TheProgramsOwnItems;
var
  It: TBackupItems;
  I, Jnl, Snap: Integer;

  function IndexOf(const ARel: string): Integer;
  var
    K: Integer;
  begin
    Result := -1;
    for K := 0 to High(It) do
      if SameText(It[K].Rel, ARel) then Exit(K);
  end;

const
  STORES: array[0..2] of string = ('Library\stats', 'Playlists\playlists', 'Library\library');
  MAGICS: array[0..2] of string = ('AUNSSTAT', 'AUNSPLST', 'AUNSLIBR');
begin
  It := AppBackupItems;
  for I := 0 to High(STORES) do
  begin
    Jnl := IndexOf(STORES[I] + '.jnl');
    Snap := IndexOf(STORES[I] + '.adb');
    AssertTrue(STORES[I] + ': both are there', (Jnl >= 0) and (Snap >= 0));
    AssertTrue(STORES[I] + ': the journal comes first', Jnl < Snap);
    AssertEquals(Ord(bkSnapshot), Ord(It[Snap].Kind));
    AssertEquals(MAGICS[I], string(It[Snap].Magic));
    AssertEquals(Ord(bkFile), Ord(It[Jnl].Kind));
  end;
  I := IndexOf('AulumicNS.ini');
  AssertTrue('The settings', I >= 0);
  AssertTrue('With their check', Assigned(It[I].Check));
  I := IndexOf('Equalizer');
  AssertTrue('The profiles', (I >= 0) and (It[I].Kind = bkFolder) and (It[I].Mask = '*.txt'));
  I := IndexOf('MusicInfo');
  AssertTrue('The own biographies', (I >= 0) and (It[I].Kind = bkMarked) and (It[I].Name = 'artist_bio.txt') and
    (It[I].Marker = 'artist_bio.user'));
  I := -1;
  for Jnl := 0 to High(It) do
    if (It[Jnl].Kind = bkMarked) and (It[Jnl].Name = 'artist_image.jpg') then I := Jnl;
  AssertTrue('The artist pictures set by hand', (I >= 0) and (It[I].Rel = 'MusicInfo') and
    (It[I].Marker = 'artist_image.user'));
  I := IndexOf('TagBackups');
  AssertTrue('The copies of tags before a repair', (I >= 0) and (It[I].Kind = bkFolder) and (It[I].Mask = '*'));
  AssertEquals('Nothing else', 11, Length(It));
  AssertEquals(7, APP_BACKUP_KEEP);
end;

procedure TTestDataBackup.TheThreadMakesTheBackupOfTheProgramsFiles;
var
  T: TAppBackupThread;
  R: TBackupReport;
  Root: string;
begin
  WriteSnapshot('Library\stats.adb', 'AUNSSTAT', 2000, 1);
  WriteText('Library\stats.jnl', 'journal');
  WriteSnapshot('Playlists\playlists.adb', 'AUNSPLST', 500, 2);
  WriteSnapshot('Library\library.adb', 'AUNSLIBR', 9000, 3);
  WriteText('AulumicNS.ini', INI_GOOD);
  WriteText('Equalizer\Sundara.txt', 'Preamp: -6 dB');
  WriteText('MusicInfo\Own\artist_bio.txt', 'by hand');
  WriteText('MusicInfo\Own\artist_bio.user', '');
  WriteText('MusicInfo\Own\artist_image.jpg', 'a picture chosen by hand');
  WriteText('MusicInfo\Own\artist_image.user', '');
  WriteText('MusicInfo\Fetched\artist_image.jpg', 'a downloaded picture');
  WriteText('TagBackups\index.txt', 'one line');
  WriteText('TagBackups\0001.tag', 'old tag bytes');
  WriteText('Library\headroom.adb', 'peaks');
  AssertFalse(AppBackupMadeOn(FData, Day(3)));
  T := TAppBackupThread.Create(FData, Day(3));
  try
    T.WaitFor;
    AssertTrue(T.Done);
    R := T.Report;
  finally
    T.Free;
  end;
  AssertEquals(R.Why, Ord(boDone), Ord(R.Outcome));
  AssertEquals(12, R.Files);
  AssertTrue(Same(FData + 'MusicInfo\Own\artist_image.jpg', BackupOf(3) + 'MusicInfo\Own\artist_image.jpg'));
  AssertFalse('No downloaded picture', FileExists(BackupOf(3) + 'MusicInfo\Fetched\artist_image.jpg'));
  AssertTrue(Same(FData + 'TagBackups\0001.tag', BackupOf(3) + 'TagBackups\0001.tag'));
  AssertTrue(Same(FData + 'TagBackups\index.txt', BackupOf(3) + 'TagBackups\index.txt'));
  Root := BackupOf(3);
  AssertTrue(Same(FData + 'Library\stats.adb', Root + 'Library\stats.adb'));
  AssertTrue(Same(FData + 'Library\stats.jnl', Root + 'Library\stats.jnl'));
  AssertTrue(Same(FData + 'Playlists\playlists.adb', Root + 'Playlists\playlists.adb'));
  AssertTrue(Same(FData + 'Library\library.adb', Root + 'Library\library.adb'));
  AssertTrue(Same(FData + 'AulumicNS.ini', Root + 'AulumicNS.ini'));
  AssertTrue(Same(FData + 'Equalizer\Sundara.txt', Root + 'Equalizer\Sundara.txt'));
  AssertTrue(Same(FData + 'MusicInfo\Own\artist_bio.txt', Root + 'MusicInfo\Own\artist_bio.txt'));
  AssertFalse('The peaks are learned again', FileExists(Root + 'Library\headroom.adb'));
  AssertTrue(AppBackupMadeOn(FData, Day(3)));
  { a settings file cut off: the real check refuses it }
  WriteText('AulumicNS.ini', '[Main]' + #13#10 + 'SettingsOfBuild=33' + #13#10 + 'Volu');
  T := TAppBackupThread.Create(FData, Day(4));
  try
    T.WaitFor;
    R := T.Report;
  finally
    T.Free;
  end;
  AssertEquals('The settings file is not whole', Ord(boSourceDamaged), Ord(R.Outcome));
  AssertFalse(AppBackupMadeOn(FData, Day(4)));
  { stopped before it began }
  WriteText('AulumicNS.ini', INI_GOOD);
  T := TAppBackupThread.Create(FData, Day(4));
  try
    T.Cancel;
    T.WaitFor;
    AssertTrue('Done or stopped, and nothing half', T.Done and
      (T.Report.Outcome in [boDone, boCancelled, boUnchanged]) and
      not DirectoryExists(ExcludeTrailingPathDelimiter(BackupOf(4)) + BACKUP_TEMP_EXT));
  finally
    T.Free;
  end;
end;

procedure TTestDataBackup.TheSettingIsOnUnlessSwitchedOff;
var
  S: TAppSettings;
  Ini: string;
begin
  Ini := FDir + 'Set.ini';
  S := TAppSettings.CreateFor(Ini);
  try
    S.Load;
    AssertTrue('On in a new settings file', S.Data.BackupData);
    S.Data.BackupData := False;
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  S := TAppSettings.CreateFor(Ini);
  try
    S.Load;
    AssertFalse('Off stays off', S.Data.BackupData);
  finally
    S.Free;
  end;
  { the switch "Always save the log" is gone (the log is saved at every
    exit): a settings file that has its key loses it at the next save }
  WriteText('..' + PathDelim + 'Old.ini', '[Advanced]' + #13#10 + 'AlwaysSaveLog=1' + #13#10);
  S := TAppSettings.CreateFor(FDir + 'Old.ini');
  try
    S.Load;
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  AssertEquals('The key is taken out', 0, Pos('AlwaysSaveLog', string(TEncoding.UTF8.GetString(ReadFileBytes(FDir + 'Old.ini')))));
end;

initialization
  RegisterTest(TTestDataBackup);

end.
