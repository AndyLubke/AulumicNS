unit TestCue;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestCue
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Cue sheets (ALCueSheet): reading a sheet (tracks, album values, pauses,
  text that is not UTF-8), the path of a cue track, and the rule that every
  music file appears in the library once - as itself or as the tracks of its
  sheet. The library tests scan a temporary folder with generated WAV files
  of ten seconds and cue sheets written beside them.

  Playing (TTestPlaybackCue, through the real play thread into a memory
  output): a file whose frames are numbered shows which frames a cue track
  plays - from its first to its last, and the next track right behind it.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uLibraryManager, uLibraryTypes, TestPlayback;

type
  TTestCueSheet = class(TTestCase)
  published
    procedure TracksAndAlbumValuesAreRead;
    procedure ATrackBeginsAtItsIndex01;
    procedure TextThatIsNotUtf8IsRead;
    procedure ASheetWithOneFilePerTrackHasNoImage;
    procedure ThePathOfACueTrack;
    procedure SheetsThatAreNotRight;
    procedure ASheetInsideAFile;
    procedure DamagedSheetsAreReadWithoutAFault;
    procedure ASlowFolderDoesNotHoldUpTheOthers;
    procedure AFileCheckOfOneFolderDoesNotHoldUpTheOthers;
    procedure TwoFoldersInTurnAreEachReadOnce;
  end;

  TTestCueLibrary = class(TTestCase)
  private
    FDir, FMusic, FAlbum: string;
    FLib: TLibraryManager;
    FDoneCount: Integer;
    FLastChange: Boolean;
    procedure ScanDone(Sender: TObject; HasChanges: Boolean);
    procedure RunScan;
    function Has(const APath: string): Boolean;
    procedure WriteCue(const AName, AText: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AnImageShowsAsItsTracksAndNotAsItself;
    procedure ASheetWithOneFilePerTrackIsIgnored;
    procedure TheSheetMayNameAnotherExtension;
    procedure OfTwoSheetsTheOneNamedLikeTheFileCounts;
    procedure ASheetWithoutItsFileSplitsNothing;
    procedure ARefreshFollowsTheSheet;
    procedure TwoImagesInOneSheetAreTwoDiscs;
    procedure SwitchedOffEveryFileIsItself;
    procedure ATrackIsItsPartOfTheFile;
    procedure ATrackWithoutItsSheetIsRefused;
    procedure ReplayGainComesFromTheSheet;
    procedure TheScannerLeavesCueTracksOut;
    procedure AFlacWithItsSheetInsideShowsAsItsTracks;
    procedure AMonkeysAudioFileWithItsSheetInsideShowsAsItsTracks;
    procedure ACueFileBesideItWins;
    procedure AnExistingLibraryIsLookedAtOnce;
    procedure SheetsInACodePageAreReadAgainOnce;
    // Files added to a playlist without the library (dropped, Add files)
    procedure AnAddedFileGoesInAsItsTracks;
    procedure AnAddedFileWithoutASheetIsItself;
    procedure SwitchedOffAnAddedFileIsItself;
    // A cue file added itself stands for the music files it names
    procedure ACueFileNamesItsMusicFiles;
    // The cue cases of the format test set, when the environment variable
    // AULUMIC_CUE_SET names their folder: what the library shows is written
    // to AULUMIC_CUE_LIST (a line per track). Without the variable: nothing.
    procedure TheCasesOfTheFormatTestSet;
  end;

  TTestPlaybackCue = class(TPlaybackTestBase)
  private
    function MakeAlbum: string;
  published
    procedure ATrackPlaysFromItsFirstToItsLastSample;
    procedure TheNextTrackFollowsWithoutAGap;
    procedure TheLastTrackEndsWithTheFile;
  end;

implementation

uses
  ALCueSheet, AuAudioTypes, ALMetadata, ALReaders, ALSourceFactory, ALAudioTypes, uAppStrings, uReplayGainScan,
  AudioTag, baseTag, tag_vorbis, TestHelpers, Forms, AuPlaylistPane, base64, TestApe;

{$I ApeFixtures.inc}

{ ---- one thread asks for a file's sheet ---- }

type
  TSheetAsker = class(TThread)
  public
    MusicFile: string;
    procedure Execute; override;
  end;

var
  GSlowEntered, GSlowGo: PRTLEvent;

procedure TSheetAsker.Execute;
var
  S: TCueSheet;
  I: Integer;
begin
  CueSheetOf(MusicFile, S, I);
end;

function SlowEmbeddedText(const AFile: string): string;
begin
  RTLEventSetEvent(GSlowEntered);
  RTLEventWaitFor(GSlowGo, 5000);
  Result := '';
end;

const
  // three tracks in a file of ten seconds
  SHEET_HEAD =
    'REM GENRE "Jazz"'#13#10 +
    'REM DATE 1999'#13#10 +
    'PERFORMER "The Example Quartet"'#13#10 +
    'TITLE "First Light"'#13#10;
  SHEET_TRACKS =
    '  TRACK 01 AUDIO'#13#10 +
    '    TITLE "Morning"'#13#10 +
    '    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10 +
    '    TITLE "Noon"'#13#10 +
    '    PERFORMER "A Guest"'#13#10 +
    '    INDEX 00 00:02:50'#13#10 +
    '    INDEX 01 00:03:00'#13#10 +
    '  TRACK 03 AUDIO'#13#10 +
    '    TITLE "Night"'#13#10 +
    '    INDEX 01 00:07:00'#13#10;

function Sheet(const AFile: string): string;
begin
  Result := SHEET_HEAD + 'FILE "' + AFile + '" WAVE'#13#10 + SHEET_TRACKS;
end;

{ TTestCueSheet }

procedure TTestCueSheet.TracksAndAlbumValuesAreRead;
var
  S: TCueSheet;
begin
  S := ParseCueText(Sheet('Album.wav'));
  AssertEquals('First Light', S.Title);
  AssertEquals('The Example Quartet', S.Performer);
  AssertEquals('Jazz', S.Genre);
  AssertEquals('1999', S.Date);
  AssertEquals(1, Length(S.Files));
  AssertEquals('Album.wav', S.Files[0].Name);
  AssertEquals(3, Length(S.Files[0].Tracks));
  AssertEquals('Morning', S.Files[0].Tracks[0].Title);
  AssertEquals(1, S.Files[0].Tracks[0].Number);
  AssertEquals('A Guest', S.Files[0].Tracks[1].Performer);
  AssertEquals('The track before has no performer of its own', '', S.Files[0].Tracks[0].Performer);
  AssertEquals(1, CueImageCount(S));
end;

procedure TTestCueSheet.ATrackBeginsAtItsIndex01;
var
  S: TCueSheet;
begin
  S := ParseCueText(Sheet('Album.wav'));
  AssertEquals(0, S.Files[0].Tracks[0].StartFrames);
  // the pause in front of track 2 belongs to track 1
  AssertEquals('Track 2 begins at its index 01', 3 * 75, S.Files[0].Tracks[1].StartFrames);
  AssertEquals('Track 1 ends there', 3 * 75, S.Files[0].Tracks[0].EndFrames);
  AssertEquals(7 * 75, S.Files[0].Tracks[2].StartFrames);
  AssertEquals('The last track ends with the file', -1, S.Files[0].Tracks[2].EndFrames);

  // tracks out of order: the file has none
  S := ParseCueText('FILE "a.wav" WAVE'#10'TRACK 01 AUDIO'#10'INDEX 01 00:05:00'#10 +
    'TRACK 02 AUDIO'#10'INDEX 01 00:03:00'#10);
  AssertEquals(0, Length(S.Files[0].Tracks));
  // a data track is passed over
  S := ParseCueText('FILE "a.bin" BINARY'#10'TRACK 01 MODE1/2352'#10'INDEX 01 00:00:00'#10 +
    'TRACK 02 AUDIO'#10'INDEX 01 00:03:00'#10);
  AssertEquals(1, Length(S.Files[0].Tracks));
  AssertEquals(2, S.Files[0].Tracks[0].Number);
end;

procedure TTestCueSheet.TextThatIsNotUtf8IsRead;
var
  B: TBytes;
  T: string;
begin
  // "Café" in the Western code page: $E9 alone is not valid UTF-8
  B := BytesOf('TITLE "Caf'#$E9'"');
  T := DecodeCueBytes(B);
  AssertTrue('Read as text of the code page: ' + T, Pos('Caf', T) > 0);
  AssertTrue('And is valid UTF-8 now', (Length(T) > Length('TITLE "Caf"')) or (Pos(#$E9, T) = 0));
  // UTF-8 with its mark
  B := BytesOf(#$EF#$BB#$BF'TITLE "Caf'#$C3#$A9'"');
  AssertEquals('TITLE "Caf'#$C3#$A9'"', DecodeCueBytes(B));
  // and without
  B := BytesOf('TITLE "Caf'#$C3#$A9'"');
  AssertEquals('TITLE "Caf'#$C3#$A9'"', DecodeCueBytes(B));
  // UTF-16, the low byte first and the high byte first
  B := BytesOf(#$FF#$FE'C'#0'a'#0'f'#0#$E9#0);
  AssertEquals('UTF-16 LE', 'Caf'#$C3#$A9, DecodeCueBytes(B));
  B := BytesOf(#$FE#$FF#0'C'#0'a'#0'f'#0#$E9);
  AssertEquals('UTF-16 BE', 'Caf'#$C3#$A9, DecodeCueBytes(B));
end;

{ Reading what a folder holds can take seconds (a drive that spins up, a
  FLAC file whose tags are read for its sheet): a question about a file of
  another folder must not wait for it }
procedure TTestCueSheet.ASlowFolderDoesNotHoldUpTheOthers;
var
  Dir: string;
  Slow, Other: TSheetAsker;
  Old: TCueEmbeddedText;
  InTime: Boolean;
begin
  Dir := CreateTestDir;
  Old := CueEmbeddedTextOf;
  GSlowEntered := RTLEventCreate;
  GSlowGo := RTLEventCreate;
  CueEmbeddedTextOf := @SlowEmbeddedText;
  ForgetCueSheets;
  Slow := TSheetAsker.Create(True);
  Other := TSheetAsker.Create(True);
  try
    Slow.MusicFile := Dir + 'slow\a.flac';
    Other.MusicFile := Dir + 'other\b.wav';
    Slow.Start;
    RTLEventWaitFor(GSlowEntered, 5000);
    Other.Start;
    InTime := WaitForThreadTerminate(Other.Handle, 2000) = 0;
    RTLEventSetEvent(GSlowGo);
    Slow.WaitFor;
    Other.WaitFor;
    AssertTrue('The other folder was answered while the slow one was read', InTime);
  finally
    CueEmbeddedTextOf := Old;
    Slow.Free;
    Other.Free;
    RTLEventDestroy(GSlowEntered);
    RTLEventDestroy(GSlowGo);
    ForgetCueSheets;
    RemoveTestTree(Dir);
  end;
end;

var
  GSlowName: string;          // the file SlowFileExists holds up
  GCueOpens: Integer;         // cue files opened (CountCueOpens)

function SlowFileExists(const AFileName: string; out AExists: Boolean): Boolean;
begin
  AExists := False;
  Result := SameText(AFileName, GSlowName);
  if Result then
  begin
    RTLEventSetEvent(GSlowEntered);
    RTLEventWaitFor(GSlowGo, 5000);
  end;
end;

function CountCueOpens(const AFileName: string; AMode: Word; out AStream: TStream): Boolean;
begin
  AStream := nil;
  Result := False;
  if SameText(ExtractFileExt(AFileName), '.cue') then
    InterlockedIncrement(GCueOpens);
end;

{ A sheet that names its music file with another extension (a rip converted
  from WAV to FLAC) makes the folder ask whether the named file is there.
  That question goes to the disk: a file of another folder is answered
  meanwhile }
procedure TTestCueSheet.AFileCheckOfOneFolderDoesNotHoldUpTheOthers;
var
  Dir: string;
  Slow, Other: TSheetAsker;
  Old: TAuFileExistsHook;
  InTime: Boolean;
begin
  Dir := CreateTestDir;
  ForceDirectories(Dir + 'slow');
  ForceDirectories(Dir + 'other');
  WriteFileBytes(Dir + 'slow\album.cue', BytesOf(Sheet('album.wav')));
  Old := AuFileExistsHook;
  GSlowEntered := RTLEventCreate;
  GSlowGo := RTLEventCreate;
  GSlowName := Dir + 'slow\album.wav';
  AuFileExistsHook := @SlowFileExists;
  ForgetCueSheets;
  Slow := TSheetAsker.Create(True);
  Other := TSheetAsker.Create(True);
  try
    Slow.MusicFile := Dir + 'slow\album.flac';
    Other.MusicFile := Dir + 'other\b.wav';
    Slow.Start;
    RTLEventWaitFor(GSlowEntered, 5000);
    Other.Start;
    InTime := WaitForThreadTerminate(Other.Handle, 2000) = 0;
    RTLEventSetEvent(GSlowGo);
    Slow.WaitFor;
    Other.WaitFor;
    AssertTrue('The other folder was answered while the disk was asked about the first', InTime);
  finally
    AuFileExistsHook := Old;
    Slow.Free;
    Other.Free;
    RTLEventDestroy(GSlowEntered);
    RTLEventDestroy(GSlowGo);
    ForgetCueSheets;
    RemoveTestTree(Dir);
  end;
end;

{ Work in two folders at the same time - a scan in one, the playing album in
  the other - asks for their sheets in turn. Each folder is read once, not
  once per question }
procedure TTestCueSheet.TwoFoldersInTurnAreEachReadOnce;
var
  Dir: string;
  Old: TAuOpenFileHook;
  S: TCueSheet;
  I, Idx: Integer;
begin
  Dir := CreateTestDir;
  ForceDirectories(Dir + 'one');
  ForceDirectories(Dir + 'two');
  WriteFileBytes(Dir + 'one\album.cue', BytesOf(Sheet('album.flac')));
  WriteFileBytes(Dir + 'two\album.cue', BytesOf(Sheet('album.flac')));
  Old := AuOpenFileHook;
  GCueOpens := 0;
  AuOpenFileHook := @CountCueOpens;
  ForgetCueSheets;
  try
    for I := 1 to 20 do
    begin
      AssertTrue('The sheet of the first folder', CueSheetOf(Dir + 'one\album.flac', S, Idx));
      AssertTrue('The sheet of the second folder', CueSheetOf(Dir + 'two\album.flac', S, Idx));
    end;
    AssertEquals('Each cue file was read once', 2, GCueOpens);
  finally
    AuOpenFileHook := Old;
    ForgetCueSheets;
    RemoveTestTree(Dir);
  end;
end;

procedure TTestCueSheet.ASheetWithOneFilePerTrackHasNoImage;
var
  S: TCueSheet;
begin
  S := ParseCueText(
    'FILE "01 - One.wav" WAVE'#10'  TRACK 01 AUDIO'#10'    INDEX 01 00:00:00'#10 +
    'FILE "02 - Two.wav" WAVE'#10'  TRACK 02 AUDIO'#10'    INDEX 01 00:00:00'#10);
  AssertEquals(2, Length(S.Files));
  AssertEquals('No file holds two tracks', 0, CueImageCount(S));
end;

procedure TTestCueSheet.ThePathOfACueTrack;
var
  P: string;
begin
  P := CueTrackPath('C:\Music\Album\Album.flac', 3);
  AssertEquals('C:\Music\Album\Album|03.flac', P);
  AssertTrue(IsCuePath(P));
  AssertEquals('C:\Music\Album\Album.flac', CueRealFile(P));
  AssertEquals(3, CueTrackNumber(P));
  AssertEquals('The folder is the file''s', 'C:\Music\Album\', ExtractFilePath(P));
  AssertEquals('And so is the extension', '.flac', ExtractFileExt(P));
  AssertEquals('A file call reaches the music file', 'C:\Music\Album\Album.flac', LongPath(P));

  AssertFalse(IsCuePath('C:\Music\Album\Album.flac'));
  AssertEquals('C:\Music\Album\Album.flac', CueRealFile('C:\Music\Album\Album.flac'));
  AssertEquals(0, CueTrackNumber('C:\Music\Album\Album.flac'));
  AssertEquals(12, CueTrackNumber(CueTrackPath('C:\a.b\c.d.wav', 12)));
  AssertEquals('C:\a.b\c.d.wav', CueRealFile(CueTrackPath('C:\a.b\c.d.wav', 12)));
end;

procedure TTestCueSheet.SheetsThatAreNotRight;
var
  S: TCueSheet;
  B: TBytes;
begin
  // a number that comes twice: the file has no tracks (they would be one
  // path twice)
  S := ParseCueText('FILE "a.wav" WAVE'#10'TRACK 01 AUDIO'#10'INDEX 01 00:00:00'#10 +
    'TRACK 01 AUDIO'#10'INDEX 01 00:03:00'#10);
  AssertEquals(0, Length(S.Files[0].Tracks));
  // a number no CD has is passed over
  S := ParseCueText('FILE "a.wav" WAVE'#10'TRACK 01 AUDIO'#10'INDEX 01 00:00:00'#10 +
    'TRACK 100 AUDIO'#10'INDEX 01 00:03:00'#10'TRACK 02 AUDIO'#10'INDEX 01 00:05:00'#10);
  AssertEquals(2, Length(S.Files[0].Tracks));
  AssertEquals(2, S.Files[0].Tracks[1].Number);
  // a track in front of any file, an index in front of any track, times that are none
  S := ParseCueText('TRACK 01 AUDIO'#10'INDEX 01 00:00:00'#10'FILE "a.wav" WAVE'#10'INDEX 01 00:01:00'#10 +
    'TRACK 01 AUDIO'#10'INDEX 01 xx:yy'#10'INDEX 01 00:99:00'#10'INDEX 01 00:00:75'#10);
  AssertEquals(1, Length(S.Files));
  AssertEquals('A track without a start is no track', 0, Length(S.Files[0].Tracks));
  // nothing at all, the mark of UTF-8 alone, and not a cue file
  AssertEquals(0, Length(ParseCueText('').Files));
  B := BytesOf(#$EF#$BB#$BF);
  AssertEquals('', DecodeCueBytes(B));
  AssertEquals('', DecodeCueBytes(nil));
  B := BytesOf(#$FF#$FE);
  AssertEquals('', DecodeCueBytes(B));
  B := BytesOf(#$FF#$FE'A');
  AssertEquals('An odd byte at the end of UTF-16 is left out', '', DecodeCueBytes(B));
  AssertEquals(0, Length(ParseCueText(StringOfChar('x', 5000)).Files));
  AssertEquals(0, Length(ParseCueText('FILE').Files) - 1);
end;

// A good sheet damaged a few thousand ways (bytes changed, cut, doubled): the
// reader must not raise, and what it hands out must hold together - every
// track has a number a path can carry and a start, and they rise.
procedure TTestCueSheet.DamagedSheetsAreReadWithoutAFault;
var
  Good, D: TBytes;
  Seed: Cardinal;
  Round_, K, N, At, F, T: Integer;
  S: TCueSheet;

  function Next(ALimit: Integer): Integer;
  begin
    Seed := Cardinal(QWord(Seed) * 1103515245 + 12345) and $7FFFFFFF;
    if ALimit <= 0 then Exit(0);
    Result := Integer(Seed shr 8) mod ALimit;
  end;

begin
  Good := BytesOf('REM REPLAYGAIN_ALBUM_GAIN -7.00 dB'#13#10 + Sheet('Album.wav') +
    'FILE "Disc 2.wav" WAVE'#13#10'  TRACK 04 AUDIO'#13#10'    INDEX 00 00:00:00'#13#10'    INDEX 01 00:00:33'#13#10 +
    '  TRACK 05 AUDIO'#13#10'    REM REPLAYGAIN_TRACK_GAIN -6.00 dB'#13#10'    INDEX 01 00:05:00'#13#10);
  Seed := 20261130;
  for Round_ := 1 to 4000 do
  begin
    D := Copy(Good, 0, Length(Good));
    case Round_ mod 4 of
      0: // a few bytes changed
        for K := 1 to 1 + Next(8) do
          D[Next(Length(D))] := Byte(Next(256));
      1: // cut off
        SetLength(D, Next(Length(D) + 1));
      2: // a piece doubled
        begin
          At := Next(Length(D));
          N := 1 + Next(40);
          if At + N > Length(D) then N := Length(D) - At;
          SetLength(D, Length(D) + N);
          Move(D[At], D[At + N], Length(D) - At - N);
        end;
      3: // digits and colons changed: the numbers and times
        for K := 0 to High(D) do
          if (D[K] in [Ord('0')..Ord('9'), Ord(':')]) and (Next(6) = 0) then
            D[K] := Byte(Ord('0') + Next(11));
    end;
    try
      S := ParseCueText(DecodeCueBytes(D));
    except
      on E: Exception do
        Fail(Format('Round %d: %s "%s"', [Round_, E.ClassName, E.Message]));
    end;
    for F := 0 to High(S.Files) do
      for T := 0 to High(S.Files[F].Tracks) do
      begin
        if (S.Files[F].Tracks[T].Number < 1) or (S.Files[F].Tracks[T].Number > 99) then
          Fail(Format('Round %d: a track number %d', [Round_, S.Files[F].Tracks[T].Number]));
        if S.Files[F].Tracks[T].StartFrames < 0 then
          Fail(Format('Round %d: a track without a start', [Round_]));
        if (T > 0) and (S.Files[F].Tracks[T].StartFrames <= S.Files[F].Tracks[T - 1].StartFrames) then
          Fail(Format('Round %d: the starts do not rise', [Round_]));
        if CueTrackNumber(CueTrackPath('C:\a\b.flac', S.Files[F].Tracks[T].Number)) <> S.Files[F].Tracks[T].Number then
          Fail(Format('Round %d: the path does not carry the number', [Round_]));
      end;
  end;
end;

procedure TTestCueSheet.ASheetInsideAFile;
var
  S: TCueSheet;
  Fi: Integer;
begin
  // one file with several tracks: it stands for the music file, whatever
  // name the sheet gives it
  AssertTrue(EmbeddedCueSheet(Sheet('The name it had as a WAV file.wav'), S, Fi));
  AssertEquals(0, Fi);
  AssertEquals(3, Length(S.Files[Fi].Tracks));
  // nothing, one file per track, two files with tracks: not usable
  AssertFalse(EmbeddedCueSheet('', S, Fi));
  AssertFalse(EmbeddedCueSheet('FILE "1.wav" WAVE'#10'TRACK 01 AUDIO'#10'INDEX 01 00:00:00'#10 +
    'FILE "2.wav" WAVE'#10'TRACK 02 AUDIO'#10'INDEX 01 00:00:00'#10, S, Fi));
  AssertFalse(EmbeddedCueSheet(Sheet('a.wav') + 'FILE "b.wav" WAVE'#13#10 +
    '  TRACK 04 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10'  TRACK 05 AUDIO'#13#10'    INDEX 01 00:05:00'#13#10, S, Fi));
end;

{ TTestCueLibrary }

// A FLAC file of ten seconds with ASheet in its CUESHEET tag
procedure WriteFlacWithSheet(ATest: TTestCase; const AFile, ASheet: string);
var
  R: TTagReader;
begin
  WritePatternFlac(AFile, 441000);
  R := GetFileTagsObject(AFile);
  try
    R.Tags.SetFrameValue('ALBUM', 'WHOLE FILE', TVorbisFrame);
    R.Tags.SetFrameValue('CUESHEET', ASheet, TVorbisFrame);
    ATest.AssertTrue('The sheet is saved into the file', R.UpdateFile);
  finally
    R.Free;
  end;
end;

procedure TTestCueLibrary.SetUp;
begin
  ForgetCueSheets;
  CueFilesEnabled := True;
  CueRecheckEmbedded := False;
  CueRecheckMinutes := 10;
  CueCodePage := 0;
  CueRecheckCodePages := False;
  FDir   := CreateTestDir;
  FMusic := FDir + 'Music';
  FAlbum := FMusic + '\Album\';
  FLib := TLibraryManager.Create(FDir + 'library.adb');
  FLib.OnScanDone := @ScanDone;
  FLib.AddScanFolder(FMusic);
  FDoneCount := 0;
end;

procedure TTestCueLibrary.TearDown;
begin
  FreeAndNil(FLib);
  CueFilesEnabled := True;
  CueRecheckEmbedded := False;
  CueRecheckMinutes := 10;
  CueCodePage := 0;
  CueRecheckCodePages := False;
  ForgetCueSheets;
  RemoveTestTree(FDir);
end;

procedure TTestCueLibrary.ScanDone(Sender: TObject; HasChanges: Boolean);
begin
  Inc(FDoneCount);
  FLastChange := HasChanges;
end;

procedure TTestCueLibrary.RunScan;
var
  Before: Integer;
  Start: QWord;
begin
  Before := FDoneCount;
  FLib.StartScan(False);
  Start := GetTickCount64;
  while FLib.IsScanning do
  begin
    CheckSynchronize(20);
    if GetTickCount64 - Start > 30000 then
      Fail('The scan did not end within 30 s');
  end;
  AssertEquals('OnScanDone once', Before + 1, FDoneCount);
end;

function TTestCueLibrary.Has(const APath: string): Boolean;
var
  T: TTrackInfo;
begin
  Result := FLib.TryGetTrack(APath, T);
end;

procedure TTestCueLibrary.WriteCue(const AName, AText: string);
begin
  ForceDirectories(FAlbum);
  WriteFileBytes(FAlbum + AName, BytesOf(AText));
end;

procedure TTestCueLibrary.AnImageShowsAsItsTracksAndNotAsItself;
var
  T: TTrackInfo;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  RunScan;
  AssertEquals('Three tracks, and nothing else', 3, FLib.GetTrackCount);
  AssertFalse('The file itself is not a track', Has(FAlbum + 'Album.wav'));

  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Album.wav', 1), T));
  AssertEquals('Morning', T.Title);
  AssertEquals('First Light', T.Album);
  AssertEquals('The Example Quartet', T.Artist);
  AssertEquals('The Example Quartet', T.AlbumArtist);
  AssertEquals('Jazz', T.Genre);
  AssertEquals(1999, T.Year);
  AssertEquals(1, T.TrackNumber);
  AssertEquals('To the start of track 2', '0:03', T.DurationStr);

  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Album.wav', 2), T));
  AssertEquals('Noon', T.Title);
  AssertEquals('Its own performer', 'A Guest', T.Artist);
  AssertEquals('The album''s artist stays', 'The Example Quartet', T.AlbumArtist);
  AssertEquals('0:04', T.DurationStr);

  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Album.wav', 3), T));
  AssertEquals('Night', T.Title);
  AssertEquals('To the end of the file', '0:03', T.DurationStr);
  AssertEquals(3, T.TrackNumber);
end;

procedure TTestCueLibrary.ASheetWithOneFilePerTrackIsIgnored;
begin
  // the sheet of a rip, written for .wav files that were converted since:
  // each file is a track already
  WriteTestWav(FAlbum + '01 - One.wav');
  WriteTestWav(FAlbum + '02 - Two.wav');
  WriteCue('Album.cue',
    'TITLE "First Light"'#13#10 +
    'FILE "01 - One.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    'FILE "02 - Two.wav" WAVE'#13#10'  TRACK 02 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10);
  RunScan;
  AssertEquals('Each file once', 2, FLib.GetTrackCount);
  AssertTrue(Has(FAlbum + '01 - One.wav'));
  AssertTrue(Has(FAlbum + '02 - Two.wav'));
end;

procedure TTestCueLibrary.TheSheetMayNameAnotherExtension;
begin
  // the sheet says .flac, the file is .wav and no .flac is there
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.flac'));
  RunScan;
  AssertEquals(3, FLib.GetTrackCount);
  AssertTrue(Has(CueTrackPath(FAlbum + 'Album.wav', 2)));
  AssertFalse(Has(FAlbum + 'Album.wav'));
end;

procedure TTestCueLibrary.OfTwoSheetsTheOneNamedLikeTheFileCounts;
var
  T: TTrackInfo;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  // comes first by name, but is not named like the file
  WriteCue('A first.cue', StringReplace(Sheet('Album.wav'), 'Morning', 'The other sheet', []));
  WriteCue('Album.cue', Sheet('Album.wav'));
  RunScan;
  AssertEquals('The tracks once', 3, FLib.GetTrackCount);
  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Album.wav', 1), T));
  AssertEquals('Morning', T.Title);
end;

procedure TTestCueLibrary.ASheetWithoutItsFileSplitsNothing;
begin
  WriteTestWav(FAlbum + 'Something else.wav');
  WriteCue('Album.cue', Sheet('Album.wav'));
  RunScan;
  AssertEquals(1, FLib.GetTrackCount);
  AssertTrue(Has(FAlbum + 'Something else.wav'));
end;

procedure TTestCueLibrary.ARefreshFollowsTheSheet;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  RunScan;
  AssertEquals(3, FLib.GetTrackCount);

  RunScan;
  AssertFalse('Nothing changed: no changes', FLastChange);
  AssertEquals(3, FLib.GetTrackCount);

  // the sheet is taken away: the file is one long track again
  AssertTrue(DeleteFile(FAlbum + 'Album.cue'));
  ForgetCueSheets;
  RunScan;
  AssertTrue(FLastChange);
  AssertEquals(1, FLib.GetTrackCount);
  AssertTrue(Has(FAlbum + 'Album.wav'));
  AssertFalse(Has(CueTrackPath(FAlbum + 'Album.wav', 1)));

  // and put back: the tracks
  WriteCue('Album.cue', Sheet('Album.wav'));
  ForgetCueSheets;
  RunScan;
  AssertTrue(FLastChange);
  AssertEquals(3, FLib.GetTrackCount);
  AssertFalse(Has(FAlbum + 'Album.wav'));
end;

procedure TTestCueLibrary.TwoImagesInOneSheetAreTwoDiscs;
var
  T: TTrackInfo;
begin
  WriteTestWav(FAlbum + 'Disc 1.wav', 441000);
  WriteTestWav(FAlbum + 'Disc 2.wav', 441000);
  WriteCue('Album.cue', SHEET_HEAD +
    'FILE "Disc 1.wav" WAVE'#13#10 + SHEET_TRACKS +
    'FILE "Disc 2.wav" WAVE'#13#10 +
    '  TRACK 04 AUDIO'#13#10'    TITLE "Dawn"'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 05 AUDIO'#13#10'    TITLE "Dusk"'#13#10'    INDEX 01 00:05:00'#13#10);
  RunScan;
  AssertEquals(5, FLib.GetTrackCount);
  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Disc 1.wav', 3), T));
  AssertEquals(1, T.DiscNumber);
  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Disc 2.wav', 5), T));
  AssertEquals('Dusk', T.Title);
  AssertEquals(2, T.DiscNumber);
  AssertEquals('0:05', T.DurationStr);
end;

procedure TTestCueLibrary.SwitchedOffEveryFileIsItself;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  CueFilesEnabled := False;
  RunScan;
  AssertEquals(1, FLib.GetTrackCount);
  AssertTrue(Has(FAlbum + 'Album.wav'));

  // switched on: the next scan shows the tracks
  CueFilesEnabled := True;
  ForgetCueSheets;
  RunScan;
  AssertEquals(3, FLib.GetTrackCount);
  AssertFalse(Has(FAlbum + 'Album.wav'));
end;

// Everything a source hands out
function AllOf(S: TAudioSource): TBytes;
var
  Buf: array[0..65535] of Byte;
  N, Have: Integer;
begin
  Result := nil;
  Have := 0;
  repeat
    N := S.ReadData(@Buf[0], SizeOf(Buf));
    if N > 0 then
    begin
      SetLength(Result, Have + N);
      Move(Buf[0], Result[Have], N);
      Inc(Have, N);
    end;
  until N <= 0;
end;

function SourceOf(const APath: string): TAudioSource;
var
  C: TPlayThreadConfig;
  InRate, OutRate: Integer;
begin
  C := Default(TPlayThreadConfig);
  Result := CreateSourceFor(C, 0, nil, APath, InRate, OutRate);
end;

// The tracks ATracks of AFile, read one after the other, are AFile
procedure CheckTracksAreTheFile(ATest: TTestCase; const AFile: string; const ATracks: array of Integer);
var
  S: TAudioSource;
  Whole, Part, Joined: TBytes;
  I, Have: Integer;
begin
  S := SourceOf(AFile);
  try
    Whole := AllOf(S);
  finally
    S.Free;
  end;
  Joined := nil;
  Have := 0;
  for I := 0 to High(ATracks) do
  begin
    S := SourceOf(CueTrackPath(AFile, ATracks[I]));
    try
      Part := AllOf(S);
    finally
      S.Free;
    end;
    ATest.AssertTrue(Format('Track %d holds sound', [ATracks[I]]), Length(Part) > 0);
    SetLength(Joined, Have + Length(Part));
    Move(Part[0], Joined[Have], Length(Part));
    Inc(Have, Length(Part));
  end;
  ATest.AssertEquals(ExtractFileName(AFile) + ': the tracks together are as long as the file', Length(Whole), Length(Joined));
  ATest.AssertTrue(ExtractFileName(AFile) + ': and are the file, byte for byte', CompareMem(@Whole[0], @Joined[0], Length(Whole)));
end;

procedure TTestCueLibrary.ATrackIsItsPartOfTheFile;
var
  S: TAudioSource;
  Whole, Part, Rest: TBytes;
  M: TAudioMetadata;
  First, Count, Mid: Integer;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  // its tags are read through the music file
  M := ReadTrackMetadata(CueTrackPath(FAlbum + 'Album.wav', 2), False);
  AssertTrue(M.ReadOk);
  AssertEquals('Noon', M.Title);

  CheckTracksAreTheFile(Self, FAlbum + 'Album.wav', [1, 2, 3]);

  // track 2: seconds 3 to 7 of the file (16 bit stereo: 4 bytes a frame)
  First := 3 * 44100;
  Count := 4 * 44100;
  S := SourceOf(FAlbum + 'Album.wav');
  try
    Whole := AllOf(S);
  finally
    S.Free;
  end;
  S := SourceOf(CueTrackPath(FAlbum + 'Album.wav', 2));
  try
    AssertEquals('The length is the track''s', 4.0, S.GetDuration, 0.0001);
    AssertEquals(0.0, S.GetProgress, 0.0001);
    Part := AllOf(S);
    AssertEquals(Count * 4, Length(Part));
    AssertTrue(CompareMem(@Whole[First * 4], @Part[0], Length(Part)));
    AssertEquals('At its end', 1.0, S.GetProgress, 0.0001);

    // a seek is a place in the track, not in the file
    S.Seek(0.5);
    AssertEquals(0.5, S.GetProgress, 0.0001);
    Rest := AllOf(S);
    Mid := Count div 2;
    AssertEquals('From the middle of the track to its end', (Count - Mid) * 4, Length(Rest));
    AssertTrue(CompareMem(@Part[Mid * 4], @Rest[0], Length(Rest)));

    // and back to its start
    S.Seek(0.0);
    Rest := AllOf(S);
    AssertEquals(Length(Part), Length(Rest));
    AssertTrue(CompareMem(@Part[0], @Rest[0], Length(Part)));
  finally
    S.Free;
  end;
end;

procedure TTestCueLibrary.ATrackWithoutItsSheetIsRefused;
var
  S: TAudioSource;
  Refused: Boolean;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  // a track the sheet does not have
  AssertFalse(ReadTrackMetadata(CueTrackPath(FAlbum + 'Album.wav', 9), False).ReadOk);
  Refused := False;
  S := nil;
  try
    S := SourceOf(CueTrackPath(FAlbum + 'Album.wav', 9));
  except
    on E: Exception do
      Refused := E.Message = ERR_CUE_TRACK_GONE;
  end;
  S.Free;
  AssertTrue('Refused with its message', Refused);
end;
procedure TTestCueLibrary.ReplayGainComesFromTheSheet;
var
  M: TAudioMetadata;
  Text: string;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  Text := 'REM REPLAYGAIN_ALBUM_GAIN -7.00 dB'#13#10'REM REPLAYGAIN_ALBUM_PEAK 0.988'#13#10 + Sheet('Album.wav');
  Text := StringReplace(Text, '    TITLE "Noon"', '    TITLE "Noon"'#13#10'    REM REPLAYGAIN_TRACK_GAIN -6.00 dB', []);
  WriteCue('Album.cue', Text);
  M := ReadTrackMetadata(CueTrackPath(FAlbum + 'Album.wav', 2), False);
  AssertTrue('The track''s gain', Pos('REPLAYGAIN_TRACK_GAIN: -6.00 dB', M.AllTags) > 0);
  AssertTrue('The album''s gain', Pos('REPLAYGAIN_ALBUM_GAIN: -7.00 dB', M.AllTags) > 0);
  // a track the sheet gives no gain: the album's alone
  M := ReadTrackMetadata(CueTrackPath(FAlbum + 'Album.wav', 1), False);
  AssertEquals(0, Pos('REPLAYGAIN_TRACK_GAIN', M.AllTags));
  AssertTrue(Pos('REPLAYGAIN_ALBUM_GAIN: -7.00 dB', M.AllTags) > 0);
  // the play thread reads the same
  AssertTrue(Pos('REPLAYGAIN_TRACK_GAIN: -6.00 dB',
    ReadTrackTextTags(CueTrackPath(FAlbum + 'Album.wav', 2)).AllTags) > 0);
end;

procedure TTestCueLibrary.TheScannerLeavesCueTracksOut;
var
  L: TTrackList;
  G: TRGAlbumGroups;
  Count, Missing: Integer;
  T: TTrackInfo;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  WriteTestWav(FMusic + '\Other\01 - One.wav');
  RunScan;
  AssertEquals(4, FLib.GetTrackCount);
  AssertTrue(FLib.TryGetTrack(CueTrackPath(FAlbum + 'Album.wav', 1), T));
  AssertTrue('A cue track never waits for a scan', T.HasReplayGain);

  // the whole library: only the ordinary file
  G := LibraryAlbumGroups(FLib, Missing);
  try
    AssertEquals('One album to scan', 1, G.Count);
    AssertEquals(1, G[0].Count);
    AssertFalse(IsCuePath(G[0][0]));
  finally
    G.Free;
  end;

  // a selection of cue tracks: nothing
  L := TTrackList.Create;
  try
    L.Add(T);
    G := SelectionAlbumGroups(FLib, L, Count, Missing);
    try
      AssertEquals(0, G.Count);
      AssertEquals(0, Count);
    finally
      G.Free;
    end;
  finally
    L.Free;
  end;
end;

procedure TTestCueLibrary.AFlacWithItsSheetInsideShowsAsItsTracks;
var
  T: TTrackInfo;
  F: string;
begin
  F := FAlbum + 'Album.flac';
  ForceDirectories(FAlbum);
  WriteFlacWithSheet(Self, F, Sheet('Album.wav'));
  AssertTrue('The sheet is read with the tags', Pos('TRACK 02 AUDIO', ReadTrackMetadata(F, False).CueSheet) > 0);

  RunScan;
  AssertEquals('Three tracks, and nothing else', 3, FLib.GetTrackCount);
  AssertFalse('The file itself is not a track', Has(F));
  AssertTrue(FLib.TryGetTrack(CueTrackPath(F, 2), T));
  AssertEquals('Noon', T.Title);
  AssertEquals('The sheet''s album, not the file''s', 'First Light', T.Album);
  AssertEquals('A Guest', T.Artist);
  AssertEquals('0:04', T.DurationStr);

  RunScan;
  AssertFalse('A second scan changes nothing', FLastChange);
  AssertEquals(3, FLib.GetTrackCount);

  // its tracks together are the file, and each is read through the file
  CheckTracksAreTheFile(Self, F, [1, 2, 3]);
  AssertEquals('Night', ReadTrackMetadata(CueTrackPath(F, 3), False).Title);
  AssertEquals('Not handed on with a track', '', ReadTrackMetadata(CueTrackPath(F, 3), False).CueSheet);

  // switched off: one file again
  CueFilesEnabled := False;
  ForgetCueSheets;
  RunScan;
  AssertEquals(1, FLib.GetTrackCount);
  AssertTrue(Has(F));
end;

// A Monkey's Audio file of two seconds whose tag holds a cue sheet of three
// tracks (the item is named as other programs write it)
procedure TTestCueLibrary.AMonkeysAudioFileWithItsSheetInsideShowsAsItsTracks;
const
  APE_SHEET =
    'PERFORMER "The Example Quartet"'#13#10 +
    'TITLE "First Light"'#13#10 +
    'FILE "Image.wav" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    TITLE "Morning"'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    TITLE "Noon"'#13#10'    INDEX 01 00:00:50'#13#10 +
    '  TRACK 03 AUDIO'#13#10'    TITLE "Night"'#13#10'    INDEX 01 00:01:25'#13#10;
var
  T: TTrackInfo;
  F: string;
  Raw: AnsiString;
  Paths: TStringList;
begin
  F := FAlbum + 'Image.ape';
  ForceDirectories(FAlbum);
  Raw := DecodeStringBase64(APE_TONE16_2000_B64) +
    ApeTagBytes(ApeItem('Album', 0, 'WHOLE FILE') + ApeItem('Cuesheet', 0, APE_SHEET), 2);
  WriteFileBytes(F, BytesOf(Raw));
  AssertEquals('The sheet is read with the tags, line breaks included', APE_SHEET,
    ReadTrackMetadata(F, False).CueSheet);

  RunScan;
  AssertEquals('Three tracks, and nothing else', 3, FLib.GetTrackCount);
  AssertFalse('The file itself is not a track', Has(F));
  AssertTrue(FLib.TryGetTrack(CueTrackPath(F, 2), T));
  AssertEquals('Noon', T.Title);
  AssertEquals('The sheet''s album, not the file''s', 'First Light', T.Album);
  AssertEquals('The Example Quartet', T.Artist);
  AssertEquals(2, T.TrackNumber);

  RunScan;
  AssertFalse('A second scan changes nothing', FLastChange);
  AssertEquals(3, FLib.GetTrackCount);

  // its tracks together are the file, and each is read through the file
  CheckTracksAreTheFile(Self, F, [1, 2, 3]);
  AssertEquals('Night', ReadTrackMetadata(CueTrackPath(F, 3), False).Title);

  // added to a playlist without the library: its tracks too
  ForgetCueSheets;
  Paths := TStringList.Create;
  try
    AssertEquals(3, CueTrackPathsOf(F, Paths));
    AssertEquals(CueTrackPath(F, 1), Paths[0]);
  finally
    Paths.Free;
  end;

  // switched off: one file again
  CueFilesEnabled := False;
  ForgetCueSheets;
  RunScan;
  AssertEquals(1, FLib.GetTrackCount);
  AssertTrue(Has(F));
end;

procedure TTestCueLibrary.ACueFileBesideItWins;
var
  T: TTrackInfo;
  F: string;
begin
  F := FAlbum + 'Album.flac';
  ForceDirectories(FAlbum);
  WriteFlacWithSheet(Self, F, StringReplace(Sheet('Album.wav'), 'Morning', 'From inside the file', []));
  WriteCue('Album.cue', Sheet('Album.flac'));
  RunScan;
  AssertEquals(3, FLib.GetTrackCount);
  AssertTrue(FLib.TryGetTrack(CueTrackPath(F, 1), T));
  AssertEquals('From the cue file beside it', 'Morning', T.Title);
  AssertEquals('Morning', ReadTrackMetadata(CueTrackPath(F, 1), False).Title);
end;

// A library that knows the file as one track (made with cue files switched
// off, or before sheets in tags were read): the scan marked for it finds
// the sheet, a scan without the mark does not open unchanged files
procedure TTestCueLibrary.AnExistingLibraryIsLookedAtOnce;
var
  F: string;
begin
  F := FAlbum + 'Album.flac';
  ForceDirectories(FAlbum);
  WriteFlacWithSheet(Self, F, Sheet('Album.wav'));
  CueFilesEnabled := False;
  RunScan;
  AssertEquals(1, FLib.GetTrackCount);

  CueFilesEnabled := True;
  ForgetCueSheets;
  RunScan;
  AssertEquals('An unchanged file is not opened', 1, FLib.GetTrackCount);

  // marked, but the file is shorter than a whole album would be
  CueRecheckEmbedded := True;
  RunScan;
  AssertEquals(1, FLib.GetTrackCount);
  AssertFalse('The mark is taken away by the scan', CueRecheckEmbedded);

  CueRecheckEmbedded := True;
  CueRecheckMinutes := 0;
  RunScan;
  AssertEquals('Found by the scan that looks', 3, FLib.GetTrackCount);
  AssertFalse(Has(F));
  AssertTrue(Has(CueTrackPath(F, 2)));
  AssertFalse(CueRecheckEmbedded);
end;

// the code page of this PC
function GetACP: Cardinal; stdcall; external 'kernel32' name 'GetACP';

// A library whose cue tracks were read in the system's code page although
// their sheet is in another one: the scan marked for it reads them again, a
// scan without the mark leaves an unchanged sheet alone
procedure TTestCueLibrary.SheetsInACodePageAreReadAgainOnce;
const
  RU_1251 = #$C2#$EE#$E9#$ED#$E0;                          // a Russian word in Windows-1251
  RU_UTF8 = #$D0#$92#$D0#$BE#$D0#$B9#$D0#$BD#$D0#$B0;    // and in UTF-8
var
  T: TTrackInfo;
  P: string;
begin
  if GetACP = 1251 then
    Exit;
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', 'TITLE "Album"'#13#10'FILE "Album.wav" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    TITLE "' + RU_1251 + '"'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    TITLE "' + RU_1251 + ' ' + RU_1251 + '"'#13#10'    INDEX 01 00:03:00'#13#10);
  P := CueTrackPath(FAlbum + 'Album.wav', 1);
  // read as this PC reads it
  CueCodePage := GetACP;
  RunScan;
  AssertTrue(FLib.TryGetTrack(P, T));
  AssertTrue('Wrong letters', T.Title <> RU_UTF8);

  CueCodePage := 0;
  ForgetCueSheets;
  RunScan;
  AssertTrue(FLib.TryGetTrack(P, T));
  AssertTrue('An unchanged sheet is not read again', T.Title <> RU_UTF8);

  CueRecheckCodePages := True;
  RunScan;
  AssertTrue(FLib.TryGetTrack(P, T));
  AssertEquals('Read in its code page by the scan that looks', RU_UTF8, T.Title);
  AssertFalse('The mark is taken away by the scan', CueRecheckCodePages);
end;

// The titles of the entries a playlist pane makes of AFile, joined by ' | '
function AddedTitles(const AFile: string; out AFirstPath: string): string;
var
  F: TForm;
  P: TPlaylistPane;
  L: TStringList;
  I: Integer;
begin
  Result := '';
  AFirstPath := '';
  F := TForm.CreateNew(nil);
  L := TStringList.Create;
  try
    F.SetBounds(0, 0, 800, 600);
    P := TPlaylistPane.Create(F);
    P.Parent := F;
    P.SetBounds(0, 0, 800, 600);
    L.Add(AFile);
    P.AddFiles(L);
    for I := 0 to P.EntryCount - 1 do
    begin
      if I > 0 then Result := Result + ' | ';
      Result := Result + P.Entry(I).Title;
    end;
    if P.EntryCount > 0 then AFirstPath := P.Entry(0).FilePath;
  finally
    L.Free;
    F.Free;
  end;
end;

procedure TTestCueLibrary.AnAddedFileGoesInAsItsTracks;
var
  First: string;
  L: TStringList;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  AssertEquals('Morning | Noon | Night', AddedTitles(FAlbum + 'Album.wav', First));
  AssertEquals('the first entry is the sheet''s first track', CueTrackPath(FAlbum + 'Album.wav', 1), First);
  L := TStringList.Create;
  try
    AssertEquals('three tracks', 3, CueTrackPathsOf(FAlbum + 'Album.wav', L));
    AssertEquals(CueTrackPath(FAlbum + 'Album.wav', 3), L[2]);
    L.Clear;
    AssertEquals('a track is not split again', 0, CueTrackPathsOf(CueTrackPath(FAlbum + 'Album.wav', 2), L));
  finally
    L.Free;
  end;
end;

procedure TTestCueLibrary.AnAddedFileWithoutASheetIsItself;
var
  First: string;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  AssertEquals('its file name as the title', 'Album', AddedTitles(FAlbum + 'Album.wav', First));
  AssertEquals(FAlbum + 'Album.wav', First);
end;

procedure TTestCueLibrary.SwitchedOffAnAddedFileIsItself;
var
  First: string;
begin
  WriteTestWav(FAlbum + 'Album.wav', 441000);
  WriteCue('Album.cue', Sheet('Album.wav'));
  CueFilesEnabled := False;
  AddedTitles(FAlbum + 'Album.wav', First);
  AssertEquals(FAlbum + 'Album.wav', First);
end;

procedure TTestCueLibrary.ACueFileNamesItsMusicFiles;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    WriteTestWav(FAlbum + 'Album.wav', 441000);
    WriteCue('Album.cue', Sheet('Album.wav'));
    AssertEquals('the image', 1, CueMusicFilesOf(FAlbum + 'Album.cue', L));
    AssertEquals(FAlbum + 'Album.wav', L[0]);
    AssertEquals('a file that is in the list already is not added again', 0,
      CueMusicFilesOf(FAlbum + 'Album.cue', L));

    // the sheet names another extension than the file has
    L.Clear;
    WriteCue('Other.cue', Sheet('Album.flac'));
    AssertEquals('by its name without the extension', 1, CueMusicFilesOf(FAlbum + 'Other.cue', L));
    AssertEquals(FAlbum + 'Album.wav', L[0]);

    // one file per track: the files in the sheet's order
    L.Clear;
    WriteTestWav(FAlbum + 'b.wav', 4410);
    WriteTestWav(FAlbum + 'a.wav', 4410);
    WriteCue('Tracks.cue',
      'FILE "b.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
      'FILE "a.wav" WAVE'#13#10'  TRACK 02 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
      'FILE "gone.wav" WAVE'#13#10'  TRACK 03 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10);
    AssertEquals('two of the three are there', 2, CueMusicFilesOf(FAlbum + 'Tracks.cue', L));
    AssertEquals(FAlbum + 'b.wav', L[0]);
    AssertEquals(FAlbum + 'a.wav', L[1]);

    L.Clear;
    AssertEquals('no such cue file', 0, CueMusicFilesOf(FAlbum + 'Nothing.cue', L));
    CueFilesEnabled := False;
    AssertEquals('cue files switched off', 0, CueMusicFilesOf(FAlbum + 'Album.cue', L));
  finally
    L.Free;
  end;
end;

procedure TTestCueLibrary.TheCasesOfTheFormatTestSet;
var
  Root, OutFile: string;
  L: TTrackList;
  SL, Files: TStringList;
  I, K: Integer;
  T: PTrackInfo;
  Nrs: array of Integer;
begin
  Root := GetEnvironmentVariable('AULUMIC_CUE_SET');
  OutFile := GetEnvironmentVariable('AULUMIC_CUE_LIST');
  if (Root = '') or (OutFile = '') or not DirectoryExists(Root) then
    Exit;
  FreeAndNil(FLib);
  FLib := TLibraryManager.Create(FDir + 'library.adb');
  FLib.OnScanDone := @ScanDone;
  FLib.AddScanFolder(ExcludeTrailingPathDelimiter(Root));
  RunScan;
  L := TTrackList.Create;
  SL := TStringList.Create;
  try
    FLib.GetAllTracks(L);
    for I := 0 to L.Count - 1 do
    begin
      T := L[I];
      SL.Add(Format('%s | disc %d track %d | %s | %s | %s | %s', [ExtractFileName(T^.FolderDir), T^.DiscNumber,
        T^.TrackNumber, T^.Title, T^.DurationStr, T^.Album, ExtractFileName(T^.FilePath)]));
    end;
    SL.Sort;
    SL.SaveToFile(OutFile);
  finally
    SL.Free;
    L.Free;
  end;
  // every album that is one file: its tracks together are the file
  L := TTrackList.Create;
  Files := TStringList.Create;
  try
    Files.Sorted := True;
    Files.Duplicates := dupIgnore;
    FLib.GetAllTracks(L);
    for I := 0 to L.Count - 1 do
      if IsCuePath(L[I]^.FilePath) then
        Files.Add(CueRealFile(L[I]^.FilePath));
    for I := 0 to Files.Count - 1 do
    begin
      Nrs := nil;
      for K := 1 to 99 do
        if Has(CueTrackPath(Files[I], K)) then
        begin
          SetLength(Nrs, Length(Nrs) + 1);
          Nrs[High(Nrs)] := K;
        end;
      CheckTracksAreTheFile(Self, Files[I], Nrs);
    end;
  finally
    Files.Free;
    L.Free;
  end;
  // a second scan of the same folder changes nothing
  RunScan;
  AssertFalse('The second scan reports no changes', FLastChange);
end;

{ TTestPlaybackCue }

const
  // the sheet of MakeAlbum: three tracks that do not begin on whole seconds
  CUE_T2_START = (3 * 75 + 37) * 588;    // in samples at 44.1 kHz
  CUE_T3_START = (7 * 75 + 12) * 588;
  CUE_ALBUM_FRAMES = 441000;

// A FLAC file of ten seconds whose frames are numbered, and its sheet
function TTestPlaybackCue.MakeAlbum: string;
begin
  ForgetCueSheets;
  CueFilesEnabled := True;
  Result := FDir + 'Album.flac';
  WritePatternFlac(Result, CUE_ALBUM_FRAMES);
  WriteFileBytes(FDir + 'Album.cue', BytesOf(
    'TITLE "First Light"'#13#10'FILE "Album.flac" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 00 00:03:00'#13#10'    INDEX 01 00:03:37'#13#10 +
    '  TRACK 03 AUDIO'#13#10'    INDEX 01 00:07:12'#13#10));
end;

procedure TTestPlaybackCue.ATrackPlaysFromItsFirstToItsLastSample;
var
  D: TBytes;
  Count: Integer;
begin
  Play(CueTrackPath(MakeAlbum, 2));
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  D := FRecorder.Data;
  Count := CUE_T3_START - CUE_T2_START;
  AssertTrue('The whole track was played', Length(D) >= Count * 8);
  CheckPattern('Track 2', D, 32, 16, 0, CUE_T2_START, Count);
  CheckSilence('Nothing of track 3', D, Int64(Count) * 8, Length(D));
end;

procedure TTestPlaybackCue.TheNextTrackFollowsWithoutAGap;
var
  D: TBytes;
  Album: string;
begin
  Album := MakeAlbum;
  FRecorder.HoldAfterBuffers(1);
  Play(CueTrackPath(Album, 1));
  AssertTrue('Held after a buffer', FRecorder.WaitUntilHeld(5000));
  AssertTrue('Next track queued', FThread.SetNextFile(CueTrackPath(Album, 2)));
  FRecorder.GoOn;
  AssertTrue('Ends after the second track', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('Not reopened', 1, FRecorder.OpenCount);
  D := FRecorder.Data;
  AssertTrue('Both tracks were played', Length(D) >= CUE_T3_START * 8);
  // one unbroken run of frames from the start of track 1 to the end of track 2
  CheckPattern('Tracks 1 and 2', D, 32, 16, 0, 0, CUE_T3_START);
  CheckSilence('Nothing of track 3', D, Int64(CUE_T3_START) * 8, Length(D));
end;

procedure TTestPlaybackCue.TheLastTrackEndsWithTheFile;
var
  D: TBytes;
  Count: Integer;
begin
  Play(CueTrackPath(MakeAlbum, 3));
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  D := FRecorder.Data;
  Count := CUE_ALBUM_FRAMES - CUE_T3_START;
  AssertTrue(Length(D) >= Count * 8);
  CheckPattern('Track 3', D, 32, 16, 0, CUE_T3_START, Count);
  CheckSilence('Behind the file', D, Int64(Count) * 8, Length(D));
end;

initialization
  RegisterTest(TTestCueSheet);
  RegisterTest(TTestCueLibrary);
  RegisterTest(TTestPlaybackCue);
end.
