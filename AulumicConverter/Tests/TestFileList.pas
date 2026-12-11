unit TestFileList;

{ ==============================================================================
  Aulumic Converter tests - TestFileList
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The list of the files to convert: what is taken, what is left out, the order
  of a folder's files, the text file that lists paths, removing rows.

  The files are small, valid WAV files in a scratch folder under %TEMP%, made
  by each test and deleted after it.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACFileList;

type

  { TTestFileList }

  TTestFileList = class(TTestCase)
  private
    FDir: string;
    FList: TConvertList;
    procedure MakeWav(const ARelName: string);
    procedure MakeText(const ARelName, AText: string);
    procedure DeleteTree(const ADir: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AMusicFileIsTakenOnce;
    procedure WhatIsNotThereOrNoMusicIsCounted;
    procedure AFolderGivesItsFilesThenItsSubFolders;
    procedure AFileBeingWrittenIsLeftOut;
    procedure ATextFileListsFilesAndFolders;
    procedure ATextFileThatIsNotThereIsReported;
    procedure RemovedRowsCanBeAddedAgain;
    procedure ATrackOfACueSheetIsTakenByItsPath;
    procedure NamesInOtherAlphabetsAreKept;
  end;

implementation

uses
  LazUTF8, AuAudioTypes;

const
  { 44 bytes of header and four frames of silence: 16 bit, stereo, 44.1 kHz }
  WAV_BYTES: array[0..59] of Byte = (
    $52, $49, $46, $46, $34, $00, $00, $00, $57, $41, $56, $45, $66, $6D, $74, $20,
    $10, $00, $00, $00, $01, $00, $02, $00, $44, $AC, $00, $00, $10, $B1, $02, $00,
    $04, $00, $10, $00, $64, $61, $74, $61, $10, $00, $00, $00,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);

procedure TTestFileList.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('AulumicConverterTests-%d', [GetProcessID]) + PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
  FList := TConvertList.Create;
end;

procedure TTestFileList.TearDown;
begin
  FList.Free;
  DeleteTree(FDir);
end;

procedure TTestFileList.DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  D: string;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  if not DirectoryExists(D) then Exit;
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then DeleteTree(D + SR.Name)
      else SysUtils.DeleteFile(D + SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

procedure TTestFileList.MakeWav(const ARelName: string);
var
  F: TFileStream;
begin
  ForceDirectories(ExtractFilePath(FDir + ARelName));
  F := TFileStream.Create(FDir + ARelName, fmCreate);
  try
    F.WriteBuffer(WAV_BYTES, SizeOf(WAV_BYTES));
  finally
    F.Free;
  end;
end;

procedure TTestFileList.MakeText(const ARelName, AText: string);
var
  F: TFileStream;
begin
  ForceDirectories(ExtractFilePath(FDir + ARelName));
  F := TFileStream.Create(FDir + ARelName, fmCreate);
  try
    if AText <> '' then F.WriteBuffer(AText[1], Length(AText));
  finally
    F.Free;
  end;
end;

procedure TTestFileList.AMusicFileIsTakenOnce;
begin
  MakeWav('One.wav');
  AssertTrue('taken', FList.AddFile(FDir + 'One.wav'));
  AssertFalse('the same file again', FList.AddFile(FDir + 'One.wav'));
  AssertFalse('the same file in other letters', FList.AddFile(UTF8UpperCase(FDir + 'One.wav')));
  AssertEquals(1, FList.Count);
  AssertEquals('One.wav', FList[0].Name);
  AssertEquals('WAV', FList[0].Format);
  AssertEquals(ExcludeTrailingPathDelimiter(FDir), FList[0].Folder);
  AssertEquals('a file in the list twice is not counted as left out', 0, FList.Skipped);
end;

procedure TTestFileList.WhatIsNotThereOrNoMusicIsCounted;
begin
  MakeText('Notes.txt', 'text');
  AssertFalse(FList.AddFile(FDir + 'Gone.wav'));
  AssertFalse(FList.AddFile(FDir + 'Notes.txt'));
  AssertEquals(0, FList.AddPath(FDir + 'No such folder'));
  AssertEquals(0, FList.Count);
  AssertEquals(3, FList.Skipped);
  FList.ResetSkipped;
  AssertEquals(0, FList.Skipped);
end;

procedure TTestFileList.AFolderGivesItsFilesThenItsSubFolders;
begin
  MakeWav('Album\02 Second.wav');
  MakeWav('Album\01 First.wav');
  MakeWav('Album\CD2\01 Third.wav');
  MakeWav('Album\CD1\01 Other.wav');
  MakeText('Album\cover.txt', 'no music');
  AssertEquals(4, FList.AddPath(FDir + 'Album'));
  AssertEquals('01 First.wav', FList[0].Name);
  AssertEquals('02 Second.wav', FList[1].Name);
  AssertEquals('01 Other.wav', FList[2].Name);
  AssertEquals('01 Third.wav', FList[3].Name);
  AssertEquals(FDir + 'Album\CD2', FList[3].Folder);
  AssertEquals('the other files of a folder are not counted', 0, FList.Skipped);
  AssertEquals('the folder again adds nothing', 0, FList.AddPath(FDir + 'Album\'));
end;

procedure TTestFileList.AFileBeingWrittenIsLeftOut;
begin
  MakeWav('Album\01 First.wav');
  MakeWav('Album\01 First.~.tmp.wav');
  AssertEquals(1, FList.AddPath(FDir + 'Album'));
  AssertFalse(FList.AddFile(FDir + 'Album\01 First.~.tmp.wav'));
  AssertEquals(1, FList.Count);
end;

procedure TTestFileList.ATextFileListsFilesAndFolders;
begin
  MakeWav('One.wav');
  MakeWav('Album\01 First.wav');
  MakeWav('Album\02 Second.wav');
  MakeText('list.txt', #$EF#$BB#$BF + FDir + 'One.wav'#13#10#13#10 + '  ' + FDir + 'Album  '#10 +
    FDir + 'Gone.wav'#13#10 + FDir + 'One.wav');
  AssertEquals(3, FList.AddListFile(FDir + 'list.txt'));
  AssertEquals('One.wav', FList[0].Name);
  AssertEquals('01 First.wav', FList[1].Name);
  AssertEquals('02 Second.wav', FList[2].Name);
  AssertEquals(1, FList.Skipped);
end;

procedure TTestFileList.ATextFileThatIsNotThereIsReported;
begin
  AssertEquals(-1, FList.AddListFile(FDir + 'nothing.txt'));
  MakeText('empty.txt', '');
  AssertEquals(0, FList.AddListFile(FDir + 'empty.txt'));
end;

procedure TTestFileList.RemovedRowsCanBeAddedAgain;
begin
  MakeWav('A.wav');
  MakeWav('B.wav');
  MakeWav('C.wav');
  MakeWav('D.wav');
  AssertEquals(4, FList.AddPath(FDir));
  FList.Remove([2, 0, 2, 17, -1]);
  AssertEquals(2, FList.Count);
  AssertEquals('B.wav', FList[0].Name);
  AssertEquals('D.wav', FList[1].Name);
  AssertTrue('a removed file is taken again', FList.AddFile(FDir + 'A.wav'));
  AssertFalse('one that stayed is not', FList.AddFile(FDir + 'D.wav'));
  AssertEquals('A.wav', FList[2].Name);
  FList.Clear;
  AssertEquals(0, FList.Count);
  AssertEquals(4, FList.AddPath(FDir));
end;

procedure TTestFileList.ATrackOfACueSheetIsTakenByItsPath;
var
  P: string;
begin
  MakeWav('Album.wav');
  P := CueTrackPath(FDir + 'Album.wav', 3);
  AssertTrue('a track of a file that is there', FList.AddFile(P));
  AssertTrue('another track of it', FList.AddFile(CueTrackPath(FDir + 'Album.wav', 4)));
  AssertTrue('and the file itself', FList.AddFile(FDir + 'Album.wav'));
  AssertFalse('a track of a file that is not there', FList.AddFile(CueTrackPath(FDir + 'Gone.wav', 1)));
  AssertEquals(3, FList.Count);
  AssertEquals(P, FList[0].Path);
  AssertEquals('Album.wav (track 3)', FList[0].Name);
  AssertEquals('WAV', FList[0].Format);
  AssertEquals(ExcludeTrailingPathDelimiter(FDir), FList[0].Folder);
end;

procedure TTestFileList.NamesInOtherAlphabetsAreKept;
const
  NAME = 'Ärger Ünder Größe - Шостакович.wav';
begin
  MakeWav(NAME);
  MakeText('list.txt', FDir + NAME);
  AssertEquals(1, FList.AddListFile(FDir + 'list.txt'));
  AssertEquals(NAME, FList[0].Name);
  AssertFalse('the same name in capitals', FList.AddFile(FDir + UTF8UpperCase(NAME)));
end;

initialization
  RegisterTest(TTestFileList);

end.
