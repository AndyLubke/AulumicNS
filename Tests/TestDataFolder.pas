unit TestDataFolder;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestDataFolder
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Where the program keeps its data (AuSettings.ChooseDataFolder, with the
  program folder and the roaming folder as scratch folders of the test):
  a Data folder next to the program that already holds the settings or the
  library is the data folder, whatever the write test says - the answer then
  says that it cannot be written; a program folder without data that cannot
  be written leads to the roaming folder; the write test of one copy does not
  meet that of another; the roaming folder keeps letters outside the code
  page of the PC.

  The lock of a data folder (TakeDataLock): a second one on the same folder
  is refused while the first is held, and the lock file can still be read.
  =============================================================================}

interface

uses
  Classes, SysUtils, Windows, fpcunit, testregistry, AuSettings, TestHelpers;

type
  TTestDataFolder = class(TTestCase)
  private
    FDir, FBase, FRoaming: string;
    procedure WriteFile(const APath: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheWriteTestOfAnotherCopyIsNotInTheWay;
    procedure ADataFolderWithSettingsIsUsedWhileItsWriteTestIsHeld;
    procedure ADataFolderWithDataIsNeverLeftWithoutAWord;
    procedure TheLibraryAloneCountsAsData;
    procedure AProgramFolderWithoutDataThatCannotBeWrittenLeadsToTheRoamingFolder;
    procedure DataInTheRoamingFolderWinsOverDataThatCannotBeWritten;
    procedure WhenNoFolderCanBeWrittenTheAnswerSaysSo;
    procedure AFreshProgramFolderIsPortable;
    procedure TheRoamingFolderKeepsLettersOutsideTheCodePage;
    procedure ASecondCopyOnTheSameDataFolderIsRefused;
  end;

implementation

const
  OLD_PROBE = '~aulumicns-write-test.tmp';

var
  { the folders the made-up write test refuses (each ends with a delimiter) }
  Refused: array of string;

function FakeWritable(const Dir: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Refused) do
    if SameText(Refused[I], Dir) then Exit(False);
  Result := ForceDirectories(Dir);
end;

procedure Refuse(const ADirs: array of string);
var
  I: Integer;
begin
  SetLength(Refused, Length(ADirs));
  for I := 0 to High(ADirs) do Refused[I] := ADirs[I];
end;

procedure TTestDataFolder.SetUp;
begin
  FDir := CreateTestDir;
  FBase := FDir + 'Program' + PathDelim;
  FRoaming := FDir + 'Roaming' + PathDelim + 'AulumicNS' + PathDelim;
  ForceDirectories(FBase);
  ForceDirectories(FDir + 'Roaming');
  Refused := nil;
end;

procedure TTestDataFolder.TearDown;
begin
  Refused := nil;
  RemoveTestTree(FDir);
end;

procedure TTestDataFolder.WriteFile(const APath: string);
var
  S: TFileStream;
begin
  ForceDirectories(ExtractFilePath(APath));
  S := TFileStream.Create(APath, fmCreate);
  try
    S.WriteBuffer(PChar('[Window]')^, 8);
  finally
    S.Free;
  end;
end;

{ Several copies start at the same moment (several files opened from the
  file manager): the write test of one must not fail because another holds
  its test file }
procedure TTestDataFolder.TheWriteTestOfAnotherCopyIsNotInTheWay;
var
  Held: TFileStream;
begin
  ForceDirectories(FBase + 'Data');
  Held := TFileStream.Create(FBase + 'Data' + PathDelim + OLD_PROBE, fmCreate or fmShareExclusive);
  try
    AssertTrue('The folder can be written', DirWritable(FBase + 'Data' + PathDelim));
  finally
    Held.Free;
  end;
end;

procedure TTestDataFolder.ADataFolderWithSettingsIsUsedWhileItsWriteTestIsHeld;
var
  Held: TFileStream;
  F: TDataFolder;
begin
  WriteFile(FBase + 'Data' + PathDelim + 'AulumicNS.ini');
  Held := TFileStream.Create(FBase + 'Data' + PathDelim + OLD_PROBE, fmCreate or fmShareExclusive);
  try
    F := ChooseDataFolder(FBase, FRoaming);
    AssertEquals('The Data folder next to the program', FBase + 'Data' + PathDelim, F.Data);
    AssertTrue('And it can be written', F.Writable);
  finally
    Held.Free;
  end;
  AssertFalse('Nothing was made in the roaming folder', DirectoryExists(FRoaming));
end;

{ The Data folder holds the settings and cannot be written (rights, a
  read-only medium): it stays the data folder, and the answer says that it
  cannot be written - never an empty start from the roaming folder }
procedure TTestDataFolder.ADataFolderWithDataIsNeverLeftWithoutAWord;
var
  F: TDataFolder;
begin
  WriteFile(FBase + 'Data' + PathDelim + 'AulumicNS.ini');
  Refuse([FBase + 'Data' + PathDelim]);
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertEquals('The Data folder next to the program', FBase + 'Data' + PathDelim, F.Data);
  AssertEquals('Its cache', FBase + 'Cache' + PathDelim, F.Cache);
  AssertTrue(F.Kind = dfkPortable);
  AssertFalse('The answer says that it cannot be written', F.Writable);
  AssertFalse('Nothing was made in the roaming folder', DirectoryExists(FRoaming));
end;

procedure TTestDataFolder.TheLibraryAloneCountsAsData;
var
  F: TDataFolder;
begin
  WriteFile(FBase + 'Data' + PathDelim + 'Library' + PathDelim + 'library.adb');
  Refuse([FBase + 'Data' + PathDelim]);
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertEquals(FBase + 'Data' + PathDelim, F.Data);
  AssertFalse(F.Writable);
end;

{ As under Program Files: no data next to the program and no right to write
  there. The roaming folder is the data folder, without a word }
procedure TTestDataFolder.AProgramFolderWithoutDataThatCannotBeWrittenLeadsToTheRoamingFolder;
var
  F: TDataFolder;
begin
  Refuse([FBase + 'Data' + PathDelim]);
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertEquals(FRoaming, F.Data);
  AssertEquals(FRoaming + 'Cache' + PathDelim, F.Cache);
  AssertTrue(F.Kind = dfkRoaming);
  AssertTrue(F.Writable);
  { an empty Data folder is no data either }
  ForceDirectories(FBase + 'Data');
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertEquals('An empty Data folder', FRoaming, F.Data);
end;

{ The roaming folder already holds the data this person works with, and a
  Data folder next to the program holds some too but cannot be written (left
  by a start with other rights): the roaming folder stays the data folder }
procedure TTestDataFolder.DataInTheRoamingFolderWinsOverDataThatCannotBeWritten;
var
  F: TDataFolder;
begin
  WriteFile(FBase + 'Data' + PathDelim + 'AulumicNS.ini');
  WriteFile(FRoaming + 'AulumicNS.ini');
  Refuse([FBase + 'Data' + PathDelim]);
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertEquals(FRoaming, F.Data);
  AssertTrue(F.Kind = dfkRoaming);
  AssertTrue(F.Writable);
  { with a Data folder that can be written, that one is the data folder }
  Refused := nil;
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertEquals(FBase + 'Data' + PathDelim, F.Data);
end;

procedure TTestDataFolder.WhenNoFolderCanBeWrittenTheAnswerSaysSo;
var
  F: TDataFolder;
begin
  Refuse([FBase + 'Data' + PathDelim, FRoaming]);
  F := ChooseDataFolder(FBase, FRoaming, @FakeWritable);
  AssertFalse('Roaming folder refused', F.Writable);
  AssertEquals('The roaming folder is named', FRoaming, F.Data);
  { no roaming folder at all }
  F := ChooseDataFolder(FBase, '', @FakeWritable);
  AssertFalse('No roaming folder', F.Writable);
  AssertEquals(FBase + 'Data' + PathDelim, F.Data);
end;

procedure TTestDataFolder.AFreshProgramFolderIsPortable;
var
  F: TDataFolder;
begin
  F := ChooseDataFolder(FBase, FRoaming);
  AssertEquals(FBase + 'Data' + PathDelim, F.Data);
  AssertEquals(FBase + 'Cache' + PathDelim, F.Cache);
  AssertTrue(F.Kind = dfkPortable);
  AssertTrue(F.Writable);
  AssertTrue('The folder was made', DirectoryExists(FBase + 'Data'));
end;

{ A profile folder with letters that the code page of the PC does not have }
procedure TTestDataFolder.TheRoamingFolderKeepsLettersOutsideTheCodePage;
var
  Kept: UnicodeString;
  Profile, Got: string;
begin
  Profile := FDir + 'Αθήνα Москва 東京';
  AssertTrue(ForceDirectories(Profile));
  Kept := SysUtils.GetEnvironmentVariable(UnicodeString('APPDATA'));
  AssertTrue(SetEnvironmentVariableW('APPDATA', PWideChar(UTF8Decode(Profile))));
  try
    Got := RoamingDataDir;
  finally
    SetEnvironmentVariableW('APPDATA', PWideChar(Kept));
  end;
  AssertEquals(Profile + PathDelim + 'AulumicNS' + PathDelim, Got);
  AssertTrue('The folder it lies in is found', DirectoryExists(ExtractFilePath(ExcludeTrailingPathDelimiter(Got))));
  AssertTrue('And it can be written', DirWritable(Got));
end;

{ Two copies on one data folder (two people signed in on the PC, or a
  folder on a network drive) would each write the whole files at their end:
  the second is refused while the first runs }
procedure TTestDataFolder.ASecondCopyOnTheSameDataFolderIsRefused;
var
  First, Second, Other: THandle;
  Seen: TFileStream;
begin
  ForceDirectories(FBase + 'Data');
  ForceDirectories(FBase + 'Other');
  AssertTrue('The first copy', TakeDataLock(FBase + 'Data' + PathDelim, First) = dlkTaken);
  try
    AssertTrue('The second copy is refused', TakeDataLock(FBase + 'Data' + PathDelim, Second) = dlkInUse);
    AssertTrue('Another data folder is free', TakeDataLock(FBase + 'Other' + PathDelim, Other) = dlkTaken);
    ReleaseDataLock(Other);
    { a backup program can still read the folder }
    Seen := TFileStream.Create(FBase + 'Data' + PathDelim + DATA_LOCK_FILE, fmOpenRead or fmShareDenyNone);
    Seen.Free;
  finally
    ReleaseDataLock(First);
  end;
  AssertTrue('After the first copy has ended', TakeDataLock(FBase + 'Data' + PathDelim, Second) = dlkTaken);
  ReleaseDataLock(Second);
  AssertTrue('A folder that does not exist', TakeDataLock(FBase + 'None' + PathDelim, Second) = dlkFailed);
end;

initialization
  RegisterTest(TTestDataFolder);

end.
