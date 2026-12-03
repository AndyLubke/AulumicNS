unit TestLibraryScanner;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestLibraryScanner
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Tests for the library scan (TLibraryManager.StartScan with the
  TLibraryScannerThread of uLibraryScanner) on a temporary folder with small
  generated WAV files: the first scan finds every file, a refresh notices an
  added, a changed and a deleted file, a refresh without changes reports no
  changes, the full rebuild reads unchanged files again and keeps their
  "date added", and progress is reported. The scan runs on its own thread; the
  test waits for it with CheckSynchronize (progress and the end of the scan
  are delivered to the main thread with TThread.Queue / Synchronize).
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uLibraryManager, uLibraryTypes;

type
  TTestLibraryScanner = class(TTestCase)
  private
    FDir        : string;
    FMusic      : string;
    FLib        : TLibraryManager;
    FDoneCount  : Integer;
    FLastChange : Boolean;
    FProgress   : Integer;
    procedure ScanDone(Sender: TObject; HasChanges: Boolean);
    procedure ScanProgress(Sender: TObject; const ScanMsg: string;
      const CurrentFolder: string; TrackCount, TotalTracks: Integer);
    // Starts a scan (a refresh, or with AFullRebuild the full rebuild of
    // Preferences > Repair) and waits until it has ended (fails after 30 s)
    procedure RunScan(AFullRebuild: Boolean = False);
    function  HasTrack(const APath: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure FirstScanFindsEveryFile;
    procedure RefreshNoticesAddedChangedAndDeletedFiles;
    procedure RefreshWithoutChangesReportsNoChanges;
    procedure AfterTheClocksChangeNothingIsReadAgain;
    procedure AFileThatCannotBeReadIsNotStoredBlank;
    procedure AWatchedFolderThatGoesLeavesTheOthersWatched;
    procedure ClosingDuringAScanOnASilentDriveDoesNotWait;
    procedure AFileLeftAsideByATagSaveComesBack;
    procedure ALeftoverBesideItsFileIsLeftAlone;
    procedure AFileOfASaveAtWorkIsNotTouched;
    procedure FullRebuildRereadsUnchangedFiles;
    procedure ARebuildFillsTheWorksOfAnOlderLibrary;
    procedure ReplayGainNeedsAnAlbumGainOnlyWithAnAlbumTag;
    procedure TheStatisticsFollowTagsChangedElsewhere;
  end;

implementation

uses
  DateUtils, uLibraryDatabase, uAppConsts, uAppStrings, uDbStore, uLibraryWatcher, TestHelpers,
  AuAudioTypes, uDriveKeepAlive, basetag, AuLog, uUserStatsManager;

var
  { a drive that does not answer: a file under BlockUnder does not open while
    BlockOn (at most 8 s, so a wait without a limit ends as a failure, not as
    a test that never returns) }
  BlockUnder: string = '';
  BlockOn: Boolean = False;
  BlockEntered: LongInt = 0;

function SilentDriveOpen(const AFileName: string; AMode: Word; out AStream: TStream): Boolean;
var
  T0: QWord;
begin
  Result := False;
  AStream := nil;
  if (BlockUnder = '') or not SameText(Copy(AFileName, 1, Length(BlockUnder)), BlockUnder) then
    Exit;
  InterlockedIncrement(BlockEntered);
  T0 := GetTickCount64;
  while BlockOn and (GetTickCount64 - T0 < 8000) do
    Sleep(5);
end;

{ TTestLibraryScanner }

procedure TTestLibraryScanner.SetUp;
begin
  FDir   := CreateTestDir;
  FMusic := FDir + 'Music';
  WriteTestWav(FMusic + '\Album A\01 - One.wav');
  WriteTestWav(FMusic + '\Album A\02 - Two.wav');
  WriteTestWav(FMusic + '\Album B\01 - Three.wav', 8820, 96000, 24);

  FLib := TLibraryManager.Create(FDir + 'library.adb');
  FLib.OnScanDone     := @ScanDone;
  FLib.OnScanProgress := @ScanProgress;
  FLib.AddScanFolder(FMusic);
  FDoneCount := 0;
  FProgress  := 0;
end;

procedure TTestLibraryScanner.TearDown;
begin
  FreeAndNil(FLib);
  // The scan folders are subfolders of FDir; remove them first
  RemoveTestDir(FMusic + '\Album A');
  RemoveTestDir(FMusic + '\Album B');
  RemoveTestDir(FMusic);
  RemoveTestDir(FDir);
end;

procedure TTestLibraryScanner.ScanDone(Sender: TObject; HasChanges: Boolean);
begin
  Inc(FDoneCount);
  FLastChange := HasChanges;
end;

procedure TTestLibraryScanner.ScanProgress(Sender: TObject; const ScanMsg: string;
  const CurrentFolder: string; TrackCount, TotalTracks: Integer);
begin
  Inc(FProgress);
end;

procedure TTestLibraryScanner.RunScan(AFullRebuild: Boolean);
var
  Before : Integer;
  Start  : QWord;
begin
  Before := FDoneCount;
  FLib.StartScan(AFullRebuild);
  AssertTrue('Scan started', FLib.IsScanning);
  Start := GetTickCount64;
  while FLib.IsScanning do
  begin
    CheckSynchronize(20);
    if GetTickCount64 - Start > 30000 then
      Fail('The scan did not end within 30 s');
  end;
  AssertEquals('OnScanDone once', Before + 1, FDoneCount);
end;

// The program is closed while the scanner reads a file on a drive that does
// not answer: StopScan comes back after its limit, and the scanner, which
// still uses the library's lock and records, is left behind until it ends
procedure TTestLibraryScanner.ClosingDuringAScanOnASilentDriveDoesNotWait;
var
  T0: QWord;
begin
  BlockUnder   := FMusic;
  BlockEntered := 0;
  BlockOn      := True;
  AuOpenFileHook := @SilentDriveOpen;
  try
    FLib.StartScan(False);
    T0 := GetTickCount64;
    while (BlockEntered = 0) and (GetTickCount64 - T0 < 10000) do
      CheckSynchronize(10);
    AssertTrue('The scan reads a file', BlockEntered > 0);
    FLib.ScanStopWaitMs := 200;
    T0 := GetTickCount64;
    FLib.StopScan;
    AssertTrue('StopScan came back within its limit', GetTickCount64 - T0 < 2000);
    AssertTrue('The scanner is left behind', FLib.ScannerLeftBehind);
    AssertFalse('No scan is running for the library', FLib.IsScanning);
  finally
    BlockOn := False;
    AuOpenFileHook := nil;
    BlockUnder := '';
  end;
  // the drive answers: the scanner ends, and the library can be freed in full
  T0 := GetTickCount64;
  while (FLib.ScannerLeftBehind or SetAsideThreadsRunning) and (GetTickCount64 - T0 < 10000) do
    Sleep(10);
  AssertFalse('The scanner has ended', FLib.ScannerLeftBehind);
  AssertFalse('Nothing is left running', SetAsideThreadsRunning);
end;

function SizeOfFile(const AFile: string): Int64;
var
  SR: TSearchRec;
begin
  Result := -1;
  if FindFirst(AFile, faAnyFile, SR) = 0 then
  begin
    Result := SR.Size;
    SysUtils.FindClose(SR);
  end;
end;

// A tag save that ended in the middle of its exchange leaves the music file
// under its aside name and the new file under its temporary name: the scan
// gives the old file its name back, reads it and leaves the new one alone
procedure TTestLibraryScanner.AFileLeftAsideByATagSaveComesBack;
var
  Real, Aside, Temp: string;
  Before, After: TTrackInfo;
begin
  RunScan;
  Real  := FMusic + '\Album A\01 - One.wav';
  Aside := TagAsideName(Real);
  Temp  := TagTempName(Real);
  AssertTrue('Found before', FLib.TryGetTrack(Real, Before));
  AssertTrue('Moved aside', RenameFile(Real, Aside));
  WriteTestWav(Temp, 44100);

  AppLog.Clear;
  RunScan;
  AssertTrue('The file has its name again', FileExists(Real));
  AssertFalse('Nothing is left under the aside name', FileExists(Aside));
  AssertTrue('The temporary file is still there', FileExists(Temp));
  AssertTrue('The track is in the library', FLib.TryGetTrack(Real, After));
  AssertEquals('It is the old file', Before.FileSize, After.FileSize);
  AssertEquals('Three tracks', 3, FLib.GetTrackCount);
  AssertFalse('The temporary file is no track', HasTrack(Temp));
  AssertTrue('The log names the file put back',
    Pos('01 - One.wav" has its name again', AppLog.Lines.Text) > 0);
  AssertTrue('The log names the temporary file',
    Pos(ExtractFileName(Temp), AppLog.Lines.Text) > 0);

  // nothing to do at the next scan
  AppLog.Clear;
  RunScan;
  AssertFalse('No changes', FLastChange);
  AssertEquals('Still three tracks', 3, FLib.GetTrackCount);
  AssertEquals('Nothing put back again', 0, Pos('has its name again', AppLog.Lines.Text));

  // a library that lost the track at an earlier scan gets it back as well
  AssertTrue('Moved aside again', RenameFile(Real, Aside));
  RunScan(True);
  AssertTrue('Back after a rebuild', HasTrack(Real));
  AssertEquals('Three tracks after the rebuild', 3, FLib.GetTrackCount);
  DeleteFile(Temp);
end;

// With the file under its own name, a file a tag save left beside it is not
// touched: it is no track, and the log names it
procedure TTestLibraryScanner.ALeftoverBesideItsFileIsLeftAlone;
var
  Real, Aside: string;
  T: TTrackInfo;
begin
  Real  := FMusic + '\Album A\01 - One.wav';
  Aside := TagAsideName(Real);
  WriteTestWav(Aside, 44100);

  AppLog.Clear;
  RunScan;
  AssertTrue('The leftover is still there', FileExists(Aside));
  AssertTrue('The file is still there', FLib.TryGetTrack(Real, T));
  AssertEquals('The file was not replaced by the longer leftover', SizeOfFile(Real), T.FileSize);
  AssertEquals('Three tracks', 3, FLib.GetTrackCount);
  AssertFalse('The leftover is no track', HasTrack(Aside));
  AssertEquals('Nothing put back', 0, Pos('has its name again', AppLog.Lines.Text));
  AssertTrue('The log names the leftover', Pos(ExtractFileName(Aside), AppLog.Lines.Text) > 0);
  DeleteFile(Aside);
end;

// While a tag save is at work on another thread, a file under an aside name
// may be in the middle of its exchange: the scan renames and names nothing
procedure TTestLibraryScanner.AFileOfASaveAtWorkIsNotTouched;
var
  Real, Aside: string;
begin
  Real  := FMusic + '\Album A\01 - One.wav';
  Aside := TagAsideName(Real);
  AssertTrue('Moved aside', RenameFile(Real, Aside));
  AppLog.Clear;
  InterlockedIncrement(TagSavesRunning);
  try
    RunScan;
  finally
    InterlockedDecrement(TagSavesRunning);
  end;
  AssertTrue('The file is still aside', FileExists(Aside));
  AssertFalse('Nothing has its name', FileExists(Real));
  AssertEquals('The log names nothing', 0, Pos(ExtractFileName(Aside), AppLog.Lines.Text));
  AssertTrue('Moved back', RenameFile(Aside, Real));
end;

function TTestLibraryScanner.HasTrack(const APath: string): Boolean;
var
  T: TTrackInfo;
begin
  Result := FLib.TryGetTrack(APath, T);
end;

// "Has ReplayGain" = a track gain and an album gain; a track
// without an album tag cannot get an album gain: its track gain is enough
procedure TTestLibraryScanner.ReplayGainNeedsAnAlbumGainOnlyWithAnAlbumTag;
var
  T: TTrackInfo;
begin
  // album tag, track gain only: still to scan
  AddWavId3Tag(FMusic + '\Album A\01 - One.wav',
    ['TALB', 'Album A', 'TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'-6.00 dB']);
  // album tag, both gains
  AddWavId3Tag(FMusic + '\Album A\02 - Two.wav',
    ['TALB', 'Album A', 'TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'-6.00 dB',
     'TXXX', 'REPLAYGAIN_ALBUM_GAIN'#0'-7.00 dB']);
  // no album tag, track gain only: nothing more to get
  AddWavId3Tag(FMusic + '\Album B\01 - Three.wav',
    ['TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'-6.00 dB']);
  RunScan;
  AssertTrue('One', FLib.TryGetTrack(FMusic + '\Album A\01 - One.wav', T));
  AssertEquals('Its album', 'Album A', T.Album);
  AssertFalse('With an album tag a track gain alone is not enough', T.HasReplayGain);
  AssertTrue('Two', FLib.TryGetTrack(FMusic + '\Album A\02 - Two.wav', T));
  AssertTrue('Both gains', T.HasReplayGain);
  AssertTrue('Three', FLib.TryGetTrack(FMusic + '\Album B\01 - Three.wav', T));
  AssertEquals('No album tag: the library''s placeholder', LBL_UNKNOWN_ALBUM, T.Album);
  AssertTrue('Without an album tag the track gain is all there is', T.HasReplayGain);
end;

// Another program changes the album tag of a rated file: the scan that reads
// the new tags takes rating and plays along to the new key. A file of another
// length under the same name is another recording and starts without them.
procedure TTestLibraryScanner.TheStatisticsFollowTagsChangedElsewhere;
var
  One, Two: string;
  Stats: TUserStatsManager;
  T: TTrackInfo;
  P: PUserTrackStats;
  OldOne, OldTwo: string;
begin
  One := FMusic + '\Album A\01 - One.wav';
  Two := FMusic + '\Album A\02 - Two.wav';
  Stats := TUserStatsManager.Create(FDir + 'stats.adb');
  UserStatsManager := Stats;
  try
    WriteTestWav(One, 88200);
    AddWavId3Tag(One, ['TIT2', 'One', 'TPE1', 'The Artist', 'TALB', 'Album A']);
    WriteTestWav(Two, 88200);
    AddWavId3Tag(Two, ['TIT2', 'Two', 'TPE1', 'The Artist', 'TALB', 'Album A']);
    RunScan;
    AssertTrue('One found', FLib.TryGetTrack(One, T));
    OldOne := T.PrimaryFingerprint;
    AssertEquals('The key of One', 'the artist::album a::one', OldOne);
    AssertTrue('Two found', FLib.TryGetTrack(Two, T));
    OldTwo := T.PrimaryFingerprint;
    Stats.SetRating(OldOne, 4);
    Stats.LogPlay(OldOne);
    Stats.LogPlay(OldOne);
    Stats.SetRating(OldTwo, 3);

    // One: the album title corrected, the same sound. Two: another recording.
    WriteTestWav(One, 88200);
    AddWavId3Tag(One, ['TIT2', 'One', 'TPE1', 'The Artist', 'TALB', 'Album A (Remastered)']);
    FileSetDate(One, DateTimeToFileDate(IncMinute(Now, 5)));
    WriteTestWav(Two, 44100 * 9);
    AddWavId3Tag(Two, ['TIT2', 'Another song', 'TPE1', 'The Artist', 'TALB', 'Album A']);
    FileSetDate(Two, DateTimeToFileDate(IncMinute(Now, 5)));
    RunScan;
    AssertTrue('Changes reported', FLastChange);

    AssertTrue('One found again', FLib.TryGetTrack(One, T));
    AssertEquals('The new key of One', 'the artist::album a (remastered)::one', T.PrimaryFingerprint);
    P := Stats.PeekStatsOf(T.PrimaryFingerprint, T.FallbackFingerprint);
    AssertNotNull('The statistics went with the new tags', P);
    AssertEquals('The rating', 4, P^.Rating);
    AssertEquals('The plays', 2, P^.PlayCount);

    AssertTrue('Two found again', FLib.TryGetTrack(Two, T));
    AssertEquals('The new key of Two', 'the artist::album a::another song', T.PrimaryFingerprint);
    AssertNull('Another recording under the same name starts without statistics',
      Stats.PeekStatsOf(T.PrimaryFingerprint, T.FallbackFingerprint));
  finally
    FreeAndNil(FLib);
    UserStatsManager := nil;
    Stats.IsDirty := False;
    Stats.Free;
  end;
end;

// The snapshot as a version without the Work field wrote it: without the
// block of the works behind its tracks (the magic, a flag byte and one text
// id per track)
procedure StripWorksBlock(const AFile: string; ATracks: Integer);
var
  Gen: QWord;
  Body: TBytes;
  Err: string;
begin
  if not LoadSnapshot(AFile, 'AUNSLIBR', Gen, Body, Err) then
    raise Exception.Create('The snapshot could not be read: ' + Err);
  SetLength(Body, Length(Body) - (4 + 1 + 4 * ATracks));
  if not SaveSnapshot(AFile, 'AUNSLIBR', Gen, Body, Err) then
    raise Exception.Create('The snapshot could not be written: ' + Err);
end;

// A scan reads the work from the tag. A library written without the works
// (by an earlier version) says so, keeps saying so after a save and after a
// refresh, and knows them again after a rebuild.
procedure TTestLibraryScanner.ARebuildFillsTheWorksOfAnOlderLibrary;
var
  One: string;
  T: TTrackInfo;

  procedure Reopen;
  begin
    FreeAndNil(FLib);
    FLib := TLibraryManager.Create(FDir + 'library.adb');
    FLib.OnScanDone     := @ScanDone;
    FLib.OnScanProgress := @ScanProgress;
    FLib.LoadDatabase;
  end;

begin
  One := FMusic + '\Album A\01 - One.wav';
  AddWavId3Tag(One, ['TALB', 'Album A', 'TXXX', 'WORK'#0'Symphony No. 9']);
  RunScan;
  AssertTrue('Found', FLib.TryGetTrack(One, T));
  AssertEquals('The work from the tag', 'Symphony No. 9', T.Work);
  AssertFalse('A library made here knows its works', FLib.NeedsRebuildForWorks);
  FLib.SaveDatabase;

  Reopen;
  AssertFalse('Nor does a reload ask for a rebuild', FLib.NeedsRebuildForWorks);
  AssertTrue('Found again', FLib.TryGetTrack(One, T));
  AssertEquals('The work from the snapshot', 'Symphony No. 9', T.Work);

  // the same library as an earlier version wrote it
  FLib.IsDirty := False;
  FreeAndNil(FLib);
  StripWorksBlock(FDir + 'library.adb', 3);
  Reopen;
  AssertEquals('The tracks are all there', 3, FLib.GetTrackCount);
  AssertTrue('It has to be rebuilt', FLib.NeedsRebuildForWorks);
  AssertTrue('Found', FLib.TryGetTrack(One, T));
  AssertEquals('No work is known', '', T.Work);
  AssertEquals('The other fields are', 'Album A', T.Album);

  // saved by this version: the question stays
  FLib.IsDirty := True;
  FLib.SaveDatabase;
  Reopen;
  AssertTrue('Still to be rebuilt after a save', FLib.NeedsRebuildForWorks);

  // a refresh reads no unchanged file
  RunScan;
  AssertTrue('Still to be rebuilt after a refresh', FLib.NeedsRebuildForWorks);
  AssertTrue('Found', FLib.TryGetTrack(One, T));
  AssertEquals('Still no work', '', T.Work);

  // the rebuild
  RunScan(True);
  AssertTrue('The rebuild counts as a change', FLastChange);
  AssertFalse('Rebuilt', FLib.NeedsRebuildForWorks);
  AssertTrue('Found', FLib.TryGetTrack(One, T));
  AssertEquals('The work is back', 'Symphony No. 9', T.Work);
  FLib.SaveDatabase;
  Reopen;
  AssertFalse('And it stays so', FLib.NeedsRebuildForWorks);
  AssertTrue('Found', FLib.TryGetTrack(One, T));
  AssertEquals('The work after the reload', 'Symphony No. 9', T.Work);
end;

procedure TTestLibraryScanner.FirstScanFindsEveryFile;
var
  T: TTrackInfo;
begin
  RunScan;
  AssertTrue('Changes reported', FLastChange);
  AssertTrue('Progress reported', FProgress > 0);
  AssertEquals('Three tracks', 3, FLib.GetTrackCount);
  AssertFalse('All folders reachable', FLib.LastScanHadUnavailableRoots);

  AssertTrue('Album B track', FLib.TryGetTrack(FMusic + '\Album B\01 - Three.wav', T));
  AssertEquals('Folder', FMusic + '\Album B', T.FolderDir);
  AssertEquals('Sample rate read from the file', 96000, T.SampleRate);
  AssertEquals('Bit depth read from the file', 24, T.BitDepth);
  AssertTrue('Size stored', T.FileSize > 0);
  AssertTrue('Date stored', T.LastModified > 0);
  AssertEquals('Search fields filled', LowerCase(T.FolderDir), T.CleanFolder);
end;

procedure TTestLibraryScanner.RefreshNoticesAddedChangedAndDeletedFiles;
var
  Changed : string;
  Before, After: TTrackInfo;
begin
  RunScan;
  Changed := FMusic + '\Album A\01 - One.wav';
  AssertTrue('Found before', FLib.TryGetTrack(Changed, Before));

  // Added, changed (longer, other date), deleted
  WriteTestWav(FMusic + '\Album B\02 - Four.wav');
  WriteTestWav(Changed, 44100);
  FileSetDate(Changed, DateTimeToFileDate(IncMinute(Now, 5)));
  DeleteFile(FMusic + '\Album A\02 - Two.wav');

  RunScan;
  AssertTrue('Changes reported', FLastChange);
  AssertEquals('Three tracks again (one added, one deleted)', 3, FLib.GetTrackCount);
  AssertTrue('Added file found', HasTrack(FMusic + '\Album B\02 - Four.wav'));
  AssertFalse('Deleted file gone', HasTrack(FMusic + '\Album A\02 - Two.wav'));
  AssertTrue('Changed file still there', FLib.TryGetTrack(Changed, After));
  AssertTrue('New size read', After.FileSize > Before.FileSize);
  AssertTrue('New date read', After.LastModified <> Before.LastModified);
end;

{ Windows hands out a file's time in local time with the bias of TODAY: after
  the clocks go forward every file looks one hour newer than it was at the
  scan before. The stored times are moved one hour back to stand for that }
procedure TTestLibraryScanner.AfterTheClocksChangeNothingIsReadAgain;
const
  FILES: array[0..2] of string = ('\Album A\01 - One.wav', '\Album A\02 - Two.wav', '\Album B\01 - Three.wav');
var
  T: TTrackInfo;
  I: Integer;
begin
  RunScan;
  for I := 0 to High(FILES) do
  begin
    AssertTrue('Found', FLib.TryGetTrack(FMusic + FILES[I], T));
    FLib.SetReplayGainFlag(FMusic + FILES[I], T.HasReplayGain,
      DateTimeToFileDate(IncHour(FileDateToDateTime(T.LastModified), -1)), T.FileSize);
  end;
  RunScan;
  AssertFalse('One hour more and the same size: no change', FLastChange);

  // a file that really changed: another size
  WriteTestWav(FMusic + FILES[0], 44100);
  RunScan;
  AssertTrue('A changed file is still read', FLastChange);
end;

{ A file that is there but cannot be read during the scan (still being
  copied, held by another program) must not become a track without tags that
  later scans keep; and a file replaced by one with an older date and another
  size is read again }
procedure TTestLibraryScanner.AFileThatCannotBeReadIsNotStoredBlank;
var
  P: string;
  Lock: TFileStream;
  T: TTrackInfo;
begin
  RunScan;
  P := FMusic + '\Album B\02 - Locked.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Its title']);
  Lock := TFileStream.Create(P, fmOpenRead or fmShareExclusive);
  try
    RunScan;
  finally
    Lock.Free;
  end;
  AssertFalse('Not stored while it could not be read', FLib.TryGetTrack(P, T));

  { a file that opens but whose content the tag reader does not understand
    is still listed (by its file name): it may play, and it must not vanish
    from the library }
  WriteFileBytes(FMusic + '\Album B\03 - Odd.wav', TBytes.Create(Ord('R'), Ord('I'), Ord('F'), Ord('X'), 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12));
  RunScan;
  AssertTrue('A file the tag reader does not understand is listed',
    FLib.TryGetTrack(FMusic + '\Album B\03 - Odd.wav', T));
  DeleteFile(FMusic + '\Album B\03 - Odd.wav');
  RunScan;
  AssertTrue('Read at the next scan', FLib.TryGetTrack(P, T));
  AssertEquals('With its tags', 'Its title', T.Title);

  { the same file again, older and of another size }
  WriteTestWav(P, 8000);
  AddWavId3Tag(P, ['TIT2', 'An older version']);
  FileSetDate(P, DateTimeToFileDate(IncDay(Now, -30)));
  RunScan;
  AssertTrue(FLib.TryGetTrack(P, T));
  AssertEquals('An older file of another size is read again', 'An older version', T.Title);
end;

{ One of the library folders goes away (a USB disk unplugged, the folder
  deleted): the others are still watched }
procedure TTestLibraryScanner.AWatchedFolderThatGoesLeavesTheOthersWatched;
var
  A, B: string;
  Roots: TStringList;
  W: TLibraryWatcher;
  T0: QWord;
  Seen: Boolean;
begin
  A := FDir + 'WatchA';
  B := FDir + 'WatchB';
  ForceDirectories(A + '\Sub');
  ForceDirectories(B);
  Roots := TStringList.Create;
  W := nil;
  try
    Roots.Add(A);
    Roots.Add(B);
    W := TLibraryWatcher.Create(Roots);
    Sleep(300);
    RemoveDir(A + '\Sub');
    RemoveDir(A);
    Sleep(500);
    W.Discard;
    WriteTestWav(B + '\new.wav');
    Seen := False;
    T0 := GetTickCount64;
    while (not Seen) and (GetTickCount64 - T0 < 3000) do
    begin
      Sleep(50);
      Seen := W.TakeChange(0);
    end;
    AssertTrue('A new file in the other folder is noticed', Seen);
  finally
    StopLibraryWatcher(W);
    Roots.Free;
    DeleteFile(B + '\new.wav');
    RemoveDir(B);
  end;
end;

procedure TTestLibraryScanner.RefreshWithoutChangesReportsNoChanges;
begin
  RunScan;
  AssertTrue('First scan: changes', FLastChange);
  RunScan;
  AssertFalse('Second scan: no changes', FLastChange);
  AssertEquals('Still three tracks', 3, FLib.GetTrackCount);
end;

// The full rebuild (Preferences > Repair; the scanner without IsRefresh)
// reads every file again, also one whose date did not change, which a
// refresh keeps as it is. Each track keeps its "date added". (The rebuild
// also empties the thumbnail cache: in the test that is the Cache\Thumbs
// folder next to the test program, not the program's.)
procedure TTestLibraryScanner.FullRebuildRereadsUnchangedFiles;
const
  OLD_DATE_ADDED = 1500000000; // 14 Jul 2017
var
  Path  : string;
  OldAge: LongInt;
  T     : TTrackInfo;
  SL    : TStringList;
  I     : Integer;
  Tracks: TTrackInfoArray;
begin
  RunScan;
  Path := FMusic + '\Album A\01 - One.wav';
  AssertTrue('Found after the first scan', FLib.TryGetTrack(Path, T));
  AssertEquals('Sample rate before', 44100, T.SampleRate);

  // An old "date added" for this track (as in a library that has existed for
  // years): written as the tests' text library with the old date,
  // imported, saved as AulumicNS' snapshot and loaded again
  SL := TStringList.Create;
  try
    FLib.GetScanFolders(SL);
    for I := 0 to SL.Count - 1 do
      SL[I] := DB_FOLDER_MARKER + EncodeDbField(SL[I]);
    Tracks := FLib.SnapshotTracks;
    for I := 0 to High(Tracks) do
    begin
      T := Tracks[I];
      if SameFileName(T.FilePath, Path) then
        T.DateAdded := OLD_DATE_ADDED;
      SL.Add(FormatTrackLine(T));
    end;
    SL.SaveToFile(FDir + 'Edited.txt', TEncoding.UTF8);
  finally
    SL.Free;
  end;
  AssertEquals('Imported', 3, ImportTextDatabase(FLib, FDir + 'Edited.txt'));
  FLib.SaveDatabase;
  FLib.LoadDatabase;
  AssertTrue('Found after loading', FLib.TryGetTrack(Path, T));
  AssertEquals('Old date added loaded', OLD_DATE_ADDED, T.DateAdded);

  // Other content (96 kHz / 24 bit) of another size, but the old file date
  OldAge := FileAge(Path);
  WriteTestWav(Path, 9600, 96000, 24);
  AssertEquals('Old file date restored', 0, FileSetDate(Path, OldAge));

  RunScan;
  AssertTrue('Found after the refresh', FLib.TryGetTrack(Path, T));
  { another size: read again although the date is the old one }
  AssertEquals('A refresh reads a file of another size again', 96000, T.SampleRate);

  FProgress := 0;
  RunScan(True);
  AssertTrue('A full rebuild always reports changes', FLastChange);
  AssertTrue('Progress reported', FProgress > 0);
  AssertEquals('Still three tracks', 3, FLib.GetTrackCount);
  AssertTrue('Found after the full rebuild', FLib.TryGetTrack(Path, T));
  AssertEquals('The full rebuild read the file again: sample rate', 96000, T.SampleRate);
  AssertEquals('...and bit depth', 24, T.BitDepth);
  AssertEquals('Date added kept', OLD_DATE_ADDED, T.DateAdded);
  AssertTrue('Other tracks still there', HasTrack(FMusic + '\Album B\01 - Three.wav'));
end;

initialization
  RegisterTest(TTestLibraryScanner);

end.
