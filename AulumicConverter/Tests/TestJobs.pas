unit TestJobs;

{ ==============================================================================
  Aulumic Converter tests - TestJobs
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The job: where the new files go and what they are called, many files on
  several threads, an album among single files, Cancel, a file that fails,
  the report.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACConvert, ACJobs, ACWriters, ACAlbumRows;

type
  TTestJobs = class(TTestCase)
  private
    FDir: string;
    FSet: TJobSettings;
    { ALoud: a square wave that rises above full scale when it is resampled }
    procedure WriteWav(const AName: string; AFirst, AFrames: Integer; ALoud: Boolean = False);
    { ACount files of AFrames in a folder below the test's; their paths are added to AList }
    procedure MakeFolder(const AFolder: string; ACount, AFrames: Integer; var AList: TStringArray);
    function FileBytes(const AFile: string): TBytes;
    function FilesBelow(const ADir, AMask: string): Integer;
    function RunJob(const ASources: array of string): TConvertJob;
    function Failures(AJob: TConvertJob): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheTracksOfAnAlbumAreWrittenOneAfterTheOther;
    procedure AnAlbumMadeAgainIsShown;
    procedure TheNewFilesGoBesideTheirSources;
    procedure OneFolderKeepsTheSubFolders;
    procedure SourcesThatShareNothingKeepTheirPaths;
    procedure TheSameNameTwiceIsNumbered;
    procedure ASubFolderBesideEachFile;
    procedure AFolderNameIsMadeUsable;
    procedure FilesGoIntoTheSubFolder;
    procedure ANewFileNeverTakesTheNameOfASource;
    procedure ReplaceNeverReplacesASource;
    procedure ManyFilesAreConverted;
    procedure AnAlbumStaysOneStreamAmongSingleFiles;
    procedure OneThreadAndEightGiveTheSameFiles;
    procedure AFileThatFailsDoesNotStopTheOthers;
    procedure AFileThatIsThereIsLeft;
    procedure CancelLeavesNoHalfFile;
    procedure AJobThatIsFreedWhileItRunsStops;
    procedure AJobWithoutFilesEnds;
    procedure TheReportNamesEveryFile;
    procedure TheThreadsAreFromOneToEight;
  end;

implementation

uses
  AuAudioTypes, ALCueSheet, uOSUtils;

procedure DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  D: string;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  if not DirectoryExists(D) then Exit;
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then DeleteTree(D + SR.Name)
      else DeleteFile(D + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

procedure TTestJobs.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-jobs-' +
    IntToStr(GetProcessID) + PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
  ForgetCueSheets;
  FSet := DefaultJobSettings;
  FSet.Options.Target := ctFlac;
  FSet.Place := opFolder;
  FSet.Folder := FDir + 'out';
  FSet.Threads := 4;
end;

procedure TTestJobs.TearDown;
begin
  DeleteTree(FDir);
  ForgetCueSheets;
end;

{ stereo, 16 bit, 44.1 kHz: a piece of two tones that begins AFirst frames in }
procedure TTestJobs.WriteWav(const AName: string; AFirst, AFrames: Integer; ALoud: Boolean);
var
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
  I, C, V: Integer;
begin
  Buf := nil;
  SetLength(Buf, AFrames * 4);
  for I := 0 to AFrames - 1 do
    for C := 0 to 1 do
    begin
      if ALoud then
      begin
        if ((AFirst + I) and 2) = 0 then V := 32400 else V := -32400;
      end
      else
        V := Round(32767 * (0.4 * Sin(2 * Pi * 997 * (AFirst + I) / 44100 + C) +
          0.1 * Sin(2 * Pi * 5003 * (AFirst + I) / 44100 + 2 * C)));
      Buf[(I * 2 + C) * 2] := V and $FF;
      Buf[(I * 2 + C) * 2 + 1] := (V shr 8) and $FF;
    end;
  ForceDirectories(ExtractFilePath(FDir + AName));
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TWavWriter.Create(F, 44100, 2, 16, 0, Length(Buf));
    try
      W.Write(@Buf[0], Length(Buf));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestJobs.MakeFolder(const AFolder: string; ACount, AFrames: Integer; var AList: TStringArray);
var
  I: Integer;
  Name: string;
begin
  for I := 1 to ACount do
  begin
    Name := Format('%s\%.2d track.wav', [AFolder, I]);
    WriteWav(Name, (I - 1) * AFrames, AFrames);
    SetLength(AList, Length(AList) + 1);
    AList[High(AList)] := FDir + Name;
  end;
end;

function TTestJobs.FileBytes(const AFile: string): TBytes;
var
  F: TFileStream;
begin
  Result := nil;
  F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then F.ReadBuffer(Result[0], F.Size);
  finally
    F.Free;
  end;
end;

{ files below a folder whose names hold AMask ('': every file) }
function TTestJobs.FilesBelow(const ADir, AMask: string): Integer;
var
  SR: TSearchRec;
  D: string;
begin
  Result := 0;
  D := IncludeTrailingPathDelimiter(ADir);
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then Inc(Result, FilesBelow(D + SR.Name, AMask))
      else if (AMask = '') or (Pos(AMask, SR.Name) > 0) then Inc(Result);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
end;

function TTestJobs.RunJob(const ASources: array of string): TConvertJob;
begin
  Result := TConvertJob.Create(ASources, FSet);
  Result.Start;
  Result.WaitFor;
end;

{ the lines of the files that failed }
function TTestJobs.Failures(AJob: TConvertJob): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to AJob.Count - 1 do
    if AJob.FileAt(I).State = jsFailed then Result := Result + ' [' + AJob.FileLine(I) + ']';
end;

procedure TTestJobs.TheNewFilesGoBesideTheirSources;
var
  T: TStringArray;
begin
  FSet.Place := opBeside;
  PlanTargets(['C:\Music\A\01 One.wav', 'C:\Music\B\Two.ape', CueTrackPath('C:\Music\C\Album.flac', 3)], FSet, T);
  AssertEquals('C:\Music\A\01 One.flac', T[0]);
  AssertEquals('C:\Music\B\Two.flac', T[1]);
  AssertEquals('a track of a cue sheet goes beside its file', 'C:\Music\C\', ExtractFilePath(T[2]));
  AssertEquals('.flac', ExtractFileExt(T[2]));
  FSet.Options.Target := ctDsf;
  PlanTargets(['C:\Music\A\01 One.wav'], FSet, T);
  AssertEquals('C:\Music\A\01 One.dsf', T[0]);
end;

procedure TTestJobs.OneFolderKeepsTheSubFolders;
var
  T: TStringArray;
begin
  FSet.Folder := 'D:\New';
  PlanTargets(['C:\Music\Artist\Album 1\01.wav', 'C:\Music\Artist\Album 1\02.wav',
    'C:\Music\Artist\Album 2\CD1\01.wav', 'c:\music\artist\Single.wav'], FSet, T);
  AssertEquals('D:\New\Album 1\01.flac', T[0]);
  AssertEquals('D:\New\Album 1\02.flac', T[1]);
  AssertEquals('D:\New\Album 2\CD1\01.flac', T[2]);
  AssertEquals('D:\New\Single.flac', T[3]);
  { one folder alone: its files lie in the new folder itself }
  PlanTargets(['C:\Music\Artist\Album 1\01.wav', 'C:\Music\Artist\Album 1\02.wav'], FSet, T);
  AssertEquals('D:\New\01.flac', T[0]);
  { a folder whose name begins as another's is not inside it }
  PlanTargets(['C:\Music\Album\01.wav', 'C:\Music\Album 2\01.wav'], FSet, T);
  AssertEquals('D:\New\Album\01.flac', T[0]);
  AssertEquals('D:\New\Album 2\01.flac', T[1]);
end;

procedure TTestJobs.SourcesThatShareNothingKeepTheirPaths;
var
  T: TStringArray;
begin
  FSet.Folder := 'D:\New';
  PlanTargets(['C:\Music\A\01.wav', 'E:\More\B\01.wav', 'C:\01.wav'], FSet, T);
  AssertEquals('D:\New\C\Music\A\01.flac', T[0]);
  AssertEquals('D:\New\E\More\B\01.flac', T[1]);
  AssertEquals('D:\New\C\01.flac', T[2]);
end;

procedure TTestJobs.TheSameNameTwiceIsNumbered;
var
  T: TStringArray;
begin
  FSet.Place := opBeside;
  PlanTargets(['C:\Music\Song.wav', 'C:\Music\song.ape', 'C:\Music\SONG.aiff', 'C:\Other\Song.wav'], FSet, T);
  AssertEquals('C:\Music\Song.flac', T[0]);
  AssertEquals('C:\Music\song (2).flac', T[1]);
  AssertEquals('C:\Music\SONG (3).flac', T[2]);
  AssertEquals('another folder', 'C:\Other\Song.flac', T[3]);
end;

procedure TTestJobs.ASubFolderBesideEachFile;
var
  T: TStringArray;
begin
  FSet.Place := opSubFolder;
  FSet.SubFolder := 'FLAC files';
  PlanTargets(['C:\Music\A\01 One.wav', 'C:\Music\B\Two.ape', CueTrackPath('C:\Music\C\Album.wav', 2)], FSet, T);
  AssertEquals('C:\Music\A\FLAC files\01 One.flac', T[0]);
  AssertEquals('C:\Music\B\FLAC files\Two.flac', T[1]);
  AssertEquals('a track of a cue sheet: beside its file', 'C:\Music\C\FLAC files\', ExtractFilePath(T[2]));
  { no name: the standard one; a name that is no name is made one }
  FSet.SubFolder := '';
  PlanTargets(['C:\Music\A\01 One.wav'], FSet, T);
  AssertEquals('C:\Music\A\Converted\01 One.flac', T[0]);
  FSet.SubFolder := '..\..\Windows';
  PlanTargets(['C:\Music\A\01 One.wav'], FSet, T);
  AssertEquals('never out of the folder', 'C:\Music\A\Windows\01 One.flac', T[0]);
  { the same format: no clash with the source, so no number }
  FSet.SubFolder := 'New';
  PlanTargets(['C:\Music\A\Song.flac'], FSet, T);
  AssertEquals('C:\Music\A\New\Song.flac', T[0]);
end;

procedure TTestJobs.AFolderNameIsMadeUsable;
begin
  AssertEquals('FLAC 24-96', CleanFolderName('  FLAC 24-96  '));
  AssertEquals('ab', CleanFolderName('a\b'));
  AssertEquals('abc', CleanFolderName('a:b*c?'));
  AssertEquals('name', CleanFolderName('<name>|"'));
  AssertEquals('no dots at the end', 'new', CleanFolderName('new. . .'));
  AssertEquals('Converted', CleanFolderName(''));
  AssertEquals('Converted', CleanFolderName(' .. '));
  AssertEquals('Converted', CleanFolderName('\/'));
  AssertEquals('Für später', CleanFolderName('Für später'));
end;

procedure TTestJobs.FilesGoIntoTheSubFolder;
var
  S: TStringArray;
  Job: TConvertJob;
begin
  S := nil;
  MakeFolder('in\A', 3, 6000, S);
  MakeFolder('in\B', 2, 6000, S);
  FSet.Place := opSubFolder;
  FSet.SubFolder := 'New files';
  Job := RunJob(S);
  try
    AssertEquals('done' + Failures(Job), 5, Job.Counts.Done);
    AssertTrue(FileExists(FDir + 'in\A\New files\02 track.flac'));
    AssertTrue(FileExists(FDir + 'in\B\New files\01 track.flac'));
    AssertEquals('three sources and three new files below A', 6, FilesBelow(FDir + 'in\A', ''));
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.ANewFileNeverTakesTheNameOfASource;
var
  T: TStringArray;
begin
  FSet.Place := opBeside;
  FSet.Options.Target := ctWav;
  PlanTargets(['C:\Music\X.flac', 'C:\Music\x.WAV', 'C:\Music\Y.wav'], FSet, T);
  AssertEquals('X.wav is a source', 'C:\Music\X (2).wav', T[0]);
  AssertEquals('its own name is a source too', 'C:\Music\x (3).wav', T[1]);
  AssertEquals('C:\Music\Y (2).wav', T[2]);
  { a track of a cue sheet: its music file is the source }
  FSet.Options.Target := ctFlac;
  PlanTargets([CueTrackPath('C:\Music\Album.flac', 1), 'C:\Music\Album.wav'], FSet, T);
  AssertEquals('C:\Music\Album (2).flac', T[1]);
end;

{ X.aiff and X.wav beside each other into WAV with "Replace it": the new file
  of X.aiff must not take the place of the source X.wav }
procedure TTestJobs.ReplaceNeverReplacesASource;
var
  Job: TConvertJob;
  One: TConvertResult;
  Before, After: TBytes;
  O: TConvertOptions;
begin
  WriteWav('in\X.wav', 0, 9000);
  WriteWav('in\other.wav', 5000, 4000);
  O := DefaultConvertOptions;
  O.Target := ctAiff;
  AssertTrue(One.Message, ConvertFile(FDir + 'in\other.wav', FDir + 'in\X.aiff', O, nil, One));
  DeleteFile(FDir + 'in\other.wav');
  Before := FileBytes(FDir + 'in\X.wav');
  FSet.Place := opBeside;
  FSet.Options.Target := ctWav;
  FSet.Options.IfExists := ieReplace;
  Job := RunJob([FDir + 'in\X.aiff', FDir + 'in\X.wav']);
  try
    AssertEquals('both made' + Failures(Job), 2, Job.Counts.Done);
    After := FileBytes(FDir + 'in\X.wav');
    AssertEquals('the source has its size', Length(Before), Length(After));
    AssertTrue('the source has its bytes', CompareMem(@Before[0], @After[0], Length(Before)));
    AssertEquals('the new file of X.aiff', FDir + 'in\X (2).wav', Job.FileAt(0).Target);
    AssertEquals('its length', 4000, Job.FileAt(0).Res.Frames);
    AssertEquals('the new file of X.wav', FDir + 'in\X (3).wav', Job.FileAt(1).Target);
    AssertEquals('two sources and two new files', 4, FilesBelow(FDir + 'in', ''));
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.ManyFilesAreConverted;
var
  S: TStringArray;
  Job: TConvertJob;
  C: TJobCounts;
  I: Integer;
begin
  S := nil;
  MakeFolder('in\A', 10, 6000, S);
  MakeFolder('in\B', 10, 6000, S);
  MakeFolder('in\C\Deep', 10, 6000, S);
  Job := RunJob(S);
  try
    C := Job.Counts;
    AssertEquals('all', 30, C.Total);
    AssertEquals('done' + Failures(Job), 30, C.Done);
    AssertEquals('none waits or runs', 0, C.Waiting + C.Running);
    AssertTrue('finished', Job.Finished);
    AssertEquals('to the end', 1.0, Job.Progress);
    AssertEquals('threads', 4, Job.ThreadCount);
    for I := 0 to 29 do
    begin
      AssertTrue('its file is there: ' + Job.FileAt(I).Target, FileExists(Job.FileAt(I).Target));
      AssertEquals('its length', 6000, Job.FileAt(I).Res.Frames);
    end;
    AssertEquals('in their folders', FDir + 'out\C\Deep\03 track.flac', Job.FileAt(22).Target);
    AssertEquals('thirty new files and nothing else', 30, FilesBelow(FDir + 'out', ''));
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.AnAlbumStaysOneStreamAmongSingleFiles;
var
  S: TStringArray;
  Job: TConvertJob;
  One: TConvertResult;
  I, Len: Integer;
  A, B: TBytes;
begin
  S := nil;
  MakeFolder('in\Single 1', 1, 9000, S);
  MakeFolder('in\Album', 4, 9001, S);
  MakeFolder('in\Single 2', 1, 9000, S);
  FSet.Options.Target := ctWav;
  FSet.Options.SampleRate := 96000;
  Job := RunJob(S);
  try
    AssertEquals('done', 6, Job.Counts.Done);
    AssertFalse('a file on its own', Job.FileAt(0).Res.Joined);
    for I := 1 to 4 do AssertTrue('a track of the album', Job.FileAt(I).Res.Joined);
    AssertFalse('a file on its own', Job.FileAt(5).Res.Joined);
    { the four new files are the album as one file }
    WriteWav('whole.wav', 0, 4 * 9001);
    AssertTrue(One.Message, ConvertFile(FDir + 'whole.wav', FDir + 'whole-out.wav', FSet.Options, nil, One));
    A := FileBytes(FDir + 'whole-out.wav');
    Len := 0;
    for I := 1 to 4 do Inc(Len, Job.FileAt(I).Res.Frames);
    AssertEquals('the frames of all four', One.Frames, Int64(Len));
    { the sound of the last track ends both files }
    B := FileBytes(Job.FileAt(4).Target);
    Len := Job.FileAt(4).Res.Frames * 4;
    AssertTrue('the end of the album', CompareMem(@A[Length(A) - Len], @B[Length(B) - Len], Len));
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.OneThreadAndEightGiveTheSameFiles;
var
  S: TStringArray;
  Job: TConvertJob;
  I, Pass: Integer;
  First: array of TBytes;
  B: TBytes;
begin
  S := nil;
  MakeFolder('in\A', 5, 7000, S);
  MakeFolder('in\B', 1, 7000, S);
  MakeFolder('in\C', 6, 7003, S);
  FSet.Options.SampleRate := 48000;
  First := nil;
  SetLength(First, Length(S));
  for Pass := 0 to 1 do
  begin
    if Pass = 0 then FSet.Threads := 1 else FSet.Threads := 8;
    FSet.Folder := FDir + Format('out%d', [Pass]);
    Job := RunJob(S);
    try
      AssertEquals('done', Length(S), Job.Counts.Done);
      for I := 0 to High(S) do
      begin
        B := FileBytes(Job.FileAt(I).Target);
        if Pass = 0 then First[I] := B
        else
        begin
          AssertEquals(Format('file %d: its size', [I]), Length(First[I]), Length(B));
          AssertTrue(Format('file %d: its bytes', [I]), CompareMem(@First[I][0], @B[0], Length(B)));
        end;
      end;
    finally
      Job.Free;
    end;
  end;
end;

procedure TTestJobs.AFileThatFailsDoesNotStopTheOthers;
var
  S: TStringArray;
  Job: TConvertJob;
  C: TJobCounts;
begin
  S := nil;
  MakeFolder('in\A', 3, 6000, S);
  SetLength(S, 6);
  S[3] := FDir + 'in\A\not there.wav';
  S[4] := FDir + 'in\nowhere\gone.flac';
  WriteWav('in\B\last.wav', 0, 6000);
  S[5] := FDir + 'in\B\last.wav';
  Job := RunJob(S);
  try
    C := Job.Counts;
    AssertEquals('done' + Failures(Job), 4, C.Done);
    AssertEquals('failed', 2, C.Failed);
    AssertTrue('the file that is not there', Job.FileAt(3).State = jsFailed);
    AssertTrue('it says why', Job.FileAt(3).Res.Message <> '');
    AssertTrue('the one after it', Job.FileAt(5).State = jsDone);
    AssertEquals('four new files', 4, FilesBelow(FDir + 'out', ''));
    AssertTrue(Job.Summary, Pos('4 files converted', Job.Summary) = 1);
    AssertTrue(Job.Summary, Pos('2 failed', Job.Summary) > 0);
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.AFileThatIsThereIsLeft;
var
  S: TStringArray;
  Job: TConvertJob;
  Before: TBytes;
begin
  S := nil;
  MakeFolder('in\A', 3, 6000, S);
  Job := RunJob(S);
  Job.Free;
  Before := FileBytes(FDir + 'out\02 track.flac');
  DeleteFile(FDir + 'out\03 track.flac');
  Job := RunJob(S);
  try
    AssertEquals('one new file', 1, Job.Counts.Done);
    AssertEquals('two left', 2, Job.Counts.Left);
    AssertTrue('left', Job.FileAt(1).State = jsLeft);
    AssertTrue('made', Job.FileAt(2).State = jsDone);
    AssertEquals('as it was', Length(Before), Length(FileBytes(FDir + 'out\02 track.flac')));
    AssertTrue(Job.Summary, Pos('2 left', Job.Summary) > 0);
    AssertTrue(Job.FileLine(1), Pos('Left: ', Job.FileLine(1)) = 1);
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.CancelLeavesNoHalfFile;
var
  S: TStringArray;
  Job: TConvertJob;
  C: TJobCounts;
  I, There: Integer;
begin
  S := nil;
  MakeFolder('in\A', 12, 60000, S);
  MakeFolder('in\B', 12, 60000, S);
  MakeFolder('in\C', 12, 60000, S);
  FSet.Options.SampleRate := 192000;
  FSet.Threads := 3;
  Job := TConvertJob.Create(S, FSet);
  try
    Job.Start;
    { well into the work }
    while (Job.Progress < 0.1) and not Job.Finished do Sleep(1);
    Job.Cancel;
    Job.WaitFor;
    C := Job.Counts;
    AssertTrue('cancelled', Job.Cancelled);
    AssertEquals('none waits or runs', 0, C.Waiting + C.Running);
    AssertEquals('every file is one or the other' + Failures(Job), 36, C.Done + C.Cancelled);
    AssertTrue(Format('some were not made (%d)', [C.Cancelled]), C.Cancelled > 0);
    There := 0;
    for I := 0 to 35 do
      if Job.FileAt(I).State = jsDone then
      begin
        AssertTrue('a file that is done is there', FileExists(Job.FileAt(I).Target));
        Inc(There);
      end
      else
        AssertFalse('a file that was cancelled is not', FileExists(Job.FileAt(I).Target));
    AssertEquals('nothing else in the folder', There, FilesBelow(FDir + 'out', ''));
    AssertEquals('no temporary file', 0, FilesBelow(FDir, '.~.'));
    AssertTrue(Job.Summary, Pos('Cancelled: ', Job.Summary) = 1);
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.AJobThatIsFreedWhileItRunsStops;
var
  S: TStringArray;
  Job: TConvertJob;
begin
  S := nil;
  MakeFolder('in\A', 12, 60000, S);
  FSet.Options.SampleRate := 192000;
  Job := TConvertJob.Create(S, FSet);
  Job.Start;
  while (Job.Progress < 0.05) and not Job.Finished do Sleep(1);
  Job.Free;
  AssertEquals('no temporary file', 0, FilesBelow(FDir, '.~.'));
  { one that never started }
  Job := TConvertJob.Create(S, FSet);
  AssertFalse('not finished: not started', Job.Finished);
  Job.Free;
end;

procedure TTestJobs.AJobWithoutFilesEnds;
var
  Job: TConvertJob;
begin
  Job := RunJob([]);
  try
    AssertTrue('finished', Job.Finished);
    AssertEquals(0, Job.Count);
    AssertEquals(1.0, Job.Progress);
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.TheReportNamesEveryFile;
var
  S: TStringArray;
  Job: TConvertJob;
  L: TStringList;
  I, C, V: Integer;
  Loud: string;
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
begin
  S := nil;
  MakeFolder('in\A', 2, 6000, S);
  { a file that does not fit once it is resampled }
  Loud := FDir + 'in\B\loud.wav';
  ForceDirectories(FDir + 'in\B');
  Buf := nil;
  SetLength(Buf, 20000 * 4);
  for I := 0 to 19999 do
    for C := 0 to 1 do
    begin
      if (I and 2) = 0 then V := 32400 else V := -32400;
      Buf[(I * 2 + C) * 2] := V and $FF;
      Buf[(I * 2 + C) * 2 + 1] := (V shr 8) and $FF;
    end;
  F := TFileStream.Create(Loud, fmCreate);
  try
    W := TWavWriter.Create(F, 44100, 2, 16, 0, Length(Buf));
    try
      W.Write(@Buf[0], Length(Buf));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
  SetLength(S, 3);
  S[2] := Loud;
  FSet.Options.SampleRate := 88200;
  Job := RunJob(S);
  L := TStringList.Create;
  try
    Job.Report(L);
    AssertEquals('a line a file, an empty one, the summary', 5, L.Count);
    AssertEquals('Done: ' + S[0] + ' -> ' + FDir + 'out\A\01 track.flac', L[0]);
    AssertTrue(L[2], Pos('Done: ' + Loud + ' -> ', L[2]) = 1);
    AssertTrue(L[2], Pos('(lowered by 3.', PointNotation(L[2])) > 0);
    AssertTrue(L[2], Pos(' dB to prevent clipping)', L[2]) > 0);
    AssertEquals('', L[3]);
    AssertTrue(L[4], Pos('3 files converted in ', L[4]) = 1);
    AssertEquals('.', L[4][Length(L[4])]);
  finally
    L.Free;
    Job.Free;
  end;
  { with the prevention off the report counts the samples }
  FSet.Options.PreventClipping := False;
  FSet.Folder := FDir + 'out2';
  Job := RunJob([Loud]);
  try
    AssertTrue(Job.FileLine(0), Pos(' samples clipped)', Job.FileLine(0)) > 0);
    AssertTrue(Job.Summary, Pos('1 file converted in ', Job.Summary) = 1);
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.TheThreadsAreFromOneToEight;
var
  Job: TConvertJob;
begin
  AssertTrue((DefaultJobThreads >= 1) and (DefaultJobThreads <= 8));
  FSet.Threads := 0;
  Job := TConvertJob.Create([], FSet);
  AssertEquals(DefaultJobThreads, Job.ThreadCount);
  Job.Free;
  FSet.Threads := 100;
  Job := TConvertJob.Create([], FSet);
  AssertEquals(MAX_JOB_THREADS, Job.ThreadCount);
  Job.Free;
end;

{ The tracks of an album that is one stream are shown one after the other:
  one written while a later one waits, and the job says that an album runs
  (all of it on one worker, whatever the number of threads) }
procedure TTestJobs.TheTracksOfAnAlbumAreWrittenOneAfterTheOther;
var
  List: TStringArray;
  Job: TConvertJob;
  F0, F2: TJobFile;
  SeenOrder, SeenAlbum, SeenBar: Boolean;
  I, MostBusy: Integer;
  Row: TAlbumRow;
  St: TAlbumJobState;
begin
  List := nil;
  MakeFolder('album', 3, 44100 * 3, List);
  MostBusy := 0;
  SeenBar := False;
  Row := Default(TAlbumRow);
  Row.IsAlbum := True;
  Row.First := 0;
  Row.Count := 3;
  FSet.Options.SampleRate := 96000;
  FSet.Threads := 8;
  SeenOrder := False;
  SeenAlbum := False;
  Job := TConvertJob.Create(List, FSet);
  try
    Job.Start;
    while not Job.Finished do
    begin
      F0 := Job.FileAt(0);
      F2 := Job.FileAt(2);
      if (F0.State = jsRunning) and (F0.Progress >= CONVERT_SHARE) and (F2.State = jsWaiting) then
        SeenOrder := True;
      if Job.AlbumsRunning = 1 then SeenAlbum := True;
      if Job.BusyWorkers > MostBusy then MostBusy := Job.BusyWorkers;
      St := AlbumJobState(Job, Row);
      if St.Bar and (St.Fraction > 0) and (St.Fraction < 1) then SeenBar := True;
    end;
    Job.WaitFor;
    AssertTrue('the first track written while the last one waited', SeenOrder);
    AssertTrue('the job said that an album runs', SeenAlbum);
    AssertEquals('no album after the end', 0, Job.AlbumsRunning);
    AssertEquals('one core held the album, of eight', 1, MostBusy);
    AssertEquals('no core after the end', 0, Job.BusyWorkers);
    AssertTrue('the album row showed its bar on the way', SeenBar);
    St := AlbumJobState(Job, Row);
    AssertEquals('and then that it is done', 'Done', St.Text);
    AssertFalse('without a bar', St.Bar);
    AssertEquals('all of it', 1.0, St.Fraction, 1e-9);
    for I := 0 to 2 do
      AssertTrue(Format('track %d done', [I + 1]), Job.FileAt(I).State = jsDone);
  finally
    Job.Free;
  end;
end;

procedure TTestJobs.AnAlbumMadeAgainIsShown;
var
  List: array of string;
  Job: TConvertJob;
  Albums, Files, MostAlbums, I: Integer;
  DB, SeenDB, FileDB: Double;
  Row: TAlbumRow;
  St: TAlbumJobState;
  SeenRow: Boolean;
begin
  List := nil;
  SetLength(List, 2);
  for I := 0 to 1 do
  begin
    List[I] := FDir + Format('loud\%.2d.wav', [I + 1]);
    WriteWav(Format('loud\%.2d.wav', [I + 1]), I * 44100 * 3, 44100 * 3, True);
  end;
  FSet.Options.SampleRate := 88200;
  FSet.Threads := 2;
  Row := Default(TAlbumRow);
  Row.IsAlbum := True;
  Row.First := 0;
  Row.Count := 2;
  MostAlbums := 0;
  SeenDB := 0;
  FileDB := 0;
  SeenRow := False;
  Job := TConvertJob.Create(List, FSet);
  try
    Job.Start;
    while not Job.Finished do
    begin
      Job.AgainRunning(Albums, Files, DB);
      if Albums > MostAlbums then MostAlbums := Albums;
      AssertEquals('no single file is made again', 0, Files);
      if DB < 0 then SeenDB := DB;
      if Job.FileAt(1).AgainDB < 0 then FileDB := Job.FileAt(1).AgainDB;
      St := AlbumJobState(Job, Row);
      if (St.AgainDB < 0) and St.Bar then SeenRow := True;
    end;
    Job.WaitFor;
    AssertEquals(Failures(Job), 0, Job.Counts.Failed);
    AssertEquals('the album was made a second time', 1, MostAlbums);
    AssertTrue('lowered', Job.FileAt(0).Res.LoweredDB < 0);
    AssertEquals('the job said by how much', Job.FileAt(0).Res.LoweredDB, SeenDB, 1e-9);
    AssertEquals('every file of it knew', Job.FileAt(0).Res.LoweredDB, FileDB, 1e-9);
    AssertTrue('the album row said so while it ran', SeenRow);
    Job.AgainRunning(Albums, Files, DB);
    AssertEquals('nothing after the end', 0, Albums + Files);
    AssertEquals('and the row says it is done', 0.0, AlbumJobState(Job, Row).AgainDB);
    AssertEquals('done, lowered', 'Done, lowered', AlbumJobState(Job, Row).Text);
  finally
    Job.Free;
  end;
end;

initialization
  RegisterTest(TTestJobs);

end.
