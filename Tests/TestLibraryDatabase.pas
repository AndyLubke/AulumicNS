unit TestLibraryDatabase;

{$mode ObjFPC}{$H+}
{$codepage UTF8}

{ ==============================================================================
  AulumicNS tests - TestLibraryDatabase
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Tests for the library database file of TLibraryManager:
  loading a hand-written file (all 21 track fields, library folders, virtual
  folders, escaped characters), save + reload keeps everything, escaping of
  tabs / line breaks / a literal '<br>' in tags, and that nothing is written
  when nothing changed. Only files in a temporary folder are used.
  The hand-written file is the tests' text format (uLibraryDatabase), loaded
  with ImportTextDatabase and saved as the library's snapshot before
  each test loads it. TTestLibraryStore: the journal (an edit survives
  without a save, a journal of an older snapshot and a torn record are
  ignored), a damaged snapshot is kept as a backup, the user stats journal,
  and uDbStore's reader refuses short data.

  TTestLibraryAccess: the thread-safe methods other units use instead of the
  library's lock (TryGetTrack, SnapshotTracks, the ReplayGain flag methods),
  and reading from a second thread while the main thread edits a record.
  The track lists (TTrackList) hold copies that stay valid when the library
  replaces its records.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uLibraryManager, uLibraryTypes;

type
  TTestLibraryDatabase = class(TTestCase)
  private
    FDir    : string;
    FDbFile : string;
    procedure WriteSampleDatabase;
    procedure CheckSameTrack(const AMsg: string; AExpected, AActual: PTrackInfo);
    procedure CheckSameLibrary(AExpected, AActual: TLibraryManager);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure LoadReadsEveryField;
    procedure LoadReadsFoldersAndVirtualFolders;
    procedure FolderWithVirtualFoldersGivesTheirTracksToo;
    procedure ComposersGroupListsEachComposer;
    procedure SearchPassesOverFullStopsAndCommas;
    procedure SearchIgnoresCapitalsInEveryAlphabet;
    procedure TheStatisticsKeyKeepsItsFormInEveryAlphabet;
    procedure LoadDecodesEscapedCharacters;
    procedure SaveAndReloadKeepsEverything;
    procedure EditedTagsWithSpecialCharactersSurvive;
    procedure NothingIsWrittenWhenNothingChanged;
    procedure MissingFileGivesAnEmptyLibrary;
  end;

  TTestLibraryAccess = class(TTestCase)
  private
    FDir : string;
    FLib : TLibraryManager;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TryGetTrackReturnsACopy;
    procedure TryGetTrackOfAnUnknownPathFails;
    procedure SnapshotHasCopiesOfAllTracks;
    procedure AnyTrackMissingReplayGain;
    procedure SetReplayGainFlagIsSavedWithDateAndSize;
    procedure SetReplayGainFlagWithoutAChangeKeepsTheLibraryClean;
    procedure SetReplayGainFlagsCountsTheChanges;
    procedure ClearReplayGainForAlbumsOnlyTouchesThoseAlbums;
    procedure ReadsFromAThreadWhileTheMainThreadEdits;
    // The track lists are copies (TTrackList)
    procedure TrackListsHoldCopies;
    procedure TrackListsStayValidWhenTheLibraryIsReplaced;
    procedure TrackListGettersFindTheRightTracks;
    procedure TheGettersAnswerAsAPlainWalkWould;
  end;

  { Snapshot + journal (uDbStore) }
  TTestLibraryStore = class(TTestCase)
  private
    FDir    : string;
    FDbFile : string;
    FLogChangesElsewhere: Integer;   // the log's OnChanged on another thread than the main one
    procedure LogChanged(Sender: TObject);
    function TitleAfterReload(const APath: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AnEditSurvivesWithoutASave;
    procedure ABulkChangeSurvivesWithoutASave;
    procedure TheWorkSurvivesInTheJournalAndTheSnapshot;
    procedure AJournalOfAnOlderSnapshotIsIgnored;
    procedure ATornJournalRecordIsIgnored;
    procedure ADamagedSnapshotIsKeptAsABackup;
    procedure ADamagedSnapshotGetsOneBackupNotOnePerStart;
    procedure ALibraryFileInUseAtTheStartIsNotReplaced;
    procedure ALibraryJournalInUseAtTheStartIsReadBeforeTheFirstWrite;
    procedure ALibrarySaveThatFailsIsRememberedWithItsReason;
    procedure AStatsChangeThatCannotBeWrittenIsRemembered;
    procedure AJournalThatFailsOnAnotherThreadLogsOnTheMainThread;
    procedure AStatsFileHeldAtTheStartKeepsItsJournal;
    procedure AStatsFileHeldByAWriterIsNotReplaced;
    procedure StatsSurviveWithoutASave;
    procedure ADamagedStatsFileKeepsItsJournalAside;
    procedure StatsSnapshotKeepsEveryValue;
    procedure APlayKeepsWhatTheFallbackKeyHolds;
    procedure ARatingSetToNoneStaysSoUnderBothKeys;
    procedure TheHeartKeepsRatingsOfOneToFourStars;
    procedure AMoveOfTheStatisticsLooksPastAnEmptyEntry;
    procedure TheSessionEndCountsThePlayingTrack;
    procedure ReaderRefusesShortData;
  end;

implementation

uses
  TestHelpers, uDbStore, uUserStatsManager, uLibraryDatabase, uAppStrings, uMetaUtils, AuLog;

const
  TRACK1_PATH = 'D:\Music\Miles Davis\Kind of Blue\01 - So What.flac';
  // Typed (UTF-8 string): an untyped constant with non-ASCII characters is a
  // UTF-16 constant, and comparing it with a string needs a conversion
  TRACK2_PATH: string = 'E:\Klassik\Dvořák\Symphonie Nr. 9\02 - Largo.flac';
  LINK_PATH   = 'D:\Music\Favourites.aullink';
  EMPTY_LINK  = 'D:\Music\Empty.aullink';

// One track line of the text format: the 21 fields in order, tab-separated
function TrackLine(const AFields: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AFields) do
  begin
    if I > 0 then
      Result := Result + #9;
    Result := Result + AFields[I];
  end;
end;

{ TTestLibraryDatabase }

procedure TTestLibraryDatabase.SetUp;
begin
  FDir    := CreateTestDir;
  FDbFile := FDir + 'Library.db';
end;

procedure TTestLibraryDatabase.TearDown;
begin
  RemoveTestDir(FDir);
end;

procedure WriteSampleLibrary(const AFile: string); forward;

procedure TTestLibraryDatabase.WriteSampleDatabase;
begin
  WriteSampleLibrary(FDbFile);
end;

// The sample library: two library folders, two virtual folders, two tracks
// (track 1 with ReplayGain, album 'Kind of Blue'; track 2 without)
procedure SampleLines(SL: TStrings);
begin
    SL.Add('?FOLDER?D:\Music');
    SL.Add('?FOLDER?E:\Klassik');
    SL.Add('?LINK?' + LINK_PATH + #9 + 'E:\Klassik\Bach');
    SL.Add('?LINK?' + LINK_PATH + #9 + 'E:\Klassik\Händel');
    SL.Add('?LINK?' + EMPTY_LINK);
    // FilePath, FolderDir, Title, Artist, Album, Genre, TrackNumber,
    // LastModified, DurationStr, AlbumArtist, DiscNumber, Year, DateStr,
    // SampleRate, BitDepth, DateAdded, HasReplayGain, FileSize, Comment,
    // Composer, Performer
    SL.Add(TrackLine([TRACK1_PATH, 'D:\Music\Miles Davis\Kind of Blue\', 'So What',
      'Miles Davis', 'Kind of Blue', 'Jazz', '1', '1499990016', '09:22', 'Miles Davis',
      '1', '1959', '1959-08-17', '44100', '16', '1700000000', 'True', '41234567',
      'Remastered', 'Miles Davis', 'Miles Davis Sextet']));
    // Escaped: '<br>' = line break, '<tab>' = tab, '<lt>' = a literal '<'
    SL.Add(TrackLine([TRACK2_PATH, 'E:\Klassik\Dvořák\Symphonie Nr. 9', 'Largo<br>Goin'' Home',
      'Wiener Philharmoniker', 'Symphonie Nr. 9 <lt>br> «Aus der Neuen Welt»', 'Klassik',
      '2', '1500000000', '12:01', 'Antonín Dvořák', '1', '1985', '1985', '96000', '24',
      '1700000100', 'False', '123456789', 'Live<tab>1985', 'Antonín Dvořák', '']));
end;

// The sample as a text file (for ImportTextDatabase)
procedure WriteSampleText(const AFile: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SampleLines(SL);
    SL.SaveToFile(AFile, TEncoding.UTF8);
  finally
    SL.Free;
  end;
end;

// The sample library in AulumicNS' own format at AFile:
// the text imported (ImportTextDatabase) and saved as a snapshot, so
// every test that loads AFile reads the snapshot written by SaveDatabase
procedure WriteSampleLibrary(const AFile: string);
var
  Lib: TLibraryManager;
  Txt: string;
begin
  Txt := AFile + '.aulumic.txt';
  WriteSampleText(Txt);
  Lib := TLibraryManager.Create(AFile);
  try
    if ImportTextDatabase(Lib, Txt) <> 2 then
      raise Exception.Create('The sample library could not be imported');
    Lib.SaveDatabase;
    if Lib.IsDirty then
      raise Exception.Create('The sample library could not be saved');
  finally
    Lib.Free;
  end;
  DeleteFile(Txt);
end;

procedure TTestLibraryDatabase.CheckSameTrack(const AMsg: string;
  AExpected, AActual: PTrackInfo);
begin
  AssertNotNull(AMsg + ' exists', AActual);
  AssertEquals(AMsg + ' FilePath',      AExpected^.FilePath,      AActual^.FilePath);
  AssertEquals(AMsg + ' FolderDir',     AExpected^.FolderDir,     AActual^.FolderDir);
  AssertEquals(AMsg + ' Title',         AExpected^.Title,         AActual^.Title);
  AssertEquals(AMsg + ' Artist',        AExpected^.Artist,        AActual^.Artist);
  AssertEquals(AMsg + ' AlbumArtist',   AExpected^.AlbumArtist,   AActual^.AlbumArtist);
  AssertEquals(AMsg + ' Album',         AExpected^.Album,         AActual^.Album);
  AssertEquals(AMsg + ' Genre',         AExpected^.Genre,         AActual^.Genre);
  AssertEquals(AMsg + ' Composer',      AExpected^.Composer,      AActual^.Composer);
  AssertEquals(AMsg + ' Performer',     AExpected^.Performer,     AActual^.Performer);
  AssertEquals(AMsg + ' TrackNumber',   AExpected^.TrackNumber,   AActual^.TrackNumber);
  AssertEquals(AMsg + ' DiscNumber',    AExpected^.DiscNumber,    AActual^.DiscNumber);
  AssertEquals(AMsg + ' LastModified',  AExpected^.LastModified,  AActual^.LastModified);
  AssertEquals(AMsg + ' FileSize',      AExpected^.FileSize,      AActual^.FileSize);
  AssertEquals(AMsg + ' DurationStr',   AExpected^.DurationStr,   AActual^.DurationStr);
  AssertEquals(AMsg + ' Comment',       AExpected^.Comment,       AActual^.Comment);
  AssertEquals(AMsg + ' Year',          AExpected^.Year,          AActual^.Year);
  AssertEquals(AMsg + ' DateStr',       AExpected^.DateStr,       AActual^.DateStr);
  AssertEquals(AMsg + ' SampleRate',    AExpected^.SampleRate,    AActual^.SampleRate);
  AssertEquals(AMsg + ' BitDepth',      AExpected^.BitDepth,      AActual^.BitDepth);
  AssertEquals(AMsg + ' DateAdded',     AExpected^.DateAdded,     AActual^.DateAdded);
  AssertEquals(AMsg + ' HasReplayGain', AExpected^.HasReplayGain, AActual^.HasReplayGain);
end;

procedure TTestLibraryDatabase.CheckSameLibrary(AExpected, AActual: TLibraryManager);
var
  I: Integer;
  Expected: TTrackInfoArray;
  Actual: TTrackInfo;
  FoldersA, FoldersB: TStringList;
begin
  AssertEquals('Track count', AExpected.GetTrackCount, AActual.GetTrackCount);
  Expected := AExpected.SnapshotTracks;
  for I := 0 to High(Expected) do
  begin
    AssertTrue(ExtractFileName(Expected[I].FilePath) + ' found',
      AActual.TryGetTrack(Expected[I].FilePath, Actual));
    CheckSameTrack(ExtractFileName(Expected[I].FilePath), @Expected[I], @Actual);
  end;

  FoldersA := TStringList.Create;
  FoldersB := TStringList.Create;
  try
    AExpected.GetScanFolders(FoldersA);
    AActual.GetScanFolders(FoldersB);
    AssertEquals('Library folders', FoldersA.Text, FoldersB.Text);

    FoldersA.Clear;
    FoldersB.Clear;
    AssertTrue('Link known before', AExpected.GetVirtualLinkTargets(LINK_PATH, FoldersA));
    AssertTrue('Link known after', AActual.GetVirtualLinkTargets(LINK_PATH, FoldersB));
    AssertEquals('Link targets', FoldersA.Text, FoldersB.Text);
  finally
    FoldersA.Free;
    FoldersB.Free;
  end;
end;

procedure TTestLibraryDatabase.LoadReadsEveryField;
var
  Lib: TLibraryManager;
  Rec: TTrackInfo;
  T: PTrackInfo;
begin
  WriteSampleDatabase;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertEquals('Track count', 2, Lib.GetTrackCount);

    AssertTrue('Track 1 found', Lib.TryGetTrack(TRACK1_PATH, Rec));
    T := @Rec;
    AssertEquals('FolderDir without trailing backslash',
      'D:\Music\Miles Davis\Kind of Blue', T^.FolderDir);
    AssertEquals('Title', 'So What', T^.Title);
    AssertEquals('Artist', 'Miles Davis', T^.Artist);
    AssertEquals('Album', 'Kind of Blue', T^.Album);
    AssertEquals('Genre', 'Jazz', T^.Genre);
    AssertEquals('TrackNumber', 1, T^.TrackNumber);
    AssertEquals('LastModified', 1499990016, T^.LastModified);
    AssertEquals('DurationStr', '09:22', T^.DurationStr);
    AssertEquals('AlbumArtist', 'Miles Davis', T^.AlbumArtist);
    AssertEquals('DiscNumber', 1, T^.DiscNumber);
    AssertEquals('Year', 1959, T^.Year);
    AssertEquals('DateStr', '1959-08-17', T^.DateStr);
    AssertEquals('SampleRate', 44100, T^.SampleRate);
    AssertEquals('BitDepth', 16, T^.BitDepth);
    AssertEquals('DateAdded', 1700000000, T^.DateAdded);
    AssertTrue('HasReplayGain', T^.HasReplayGain);
    AssertEquals('FileSize', 41234567, T^.FileSize);
    AssertEquals('Comment', 'Remastered', T^.Comment);
    AssertEquals('Composer', 'Miles Davis', T^.Composer);
    AssertEquals('Performer', 'Miles Davis Sextet', T^.Performer);

    AssertTrue('Path lookup ignores case', Lib.ContainsTrack(UpperCase(TRACK1_PATH)));
    AssertTrue('Forward slashes', Lib.ContainsTrack(StringReplace(TRACK1_PATH, '\', '/', [rfReplaceAll])));
    AssertFalse('Unknown path', Lib.ContainsTrack('D:\Music\Not\In\Library.flac'));
    AssertFalse('Empty path', Lib.ContainsTrack(''));
  finally
    Lib.Free;
  end;
end;

procedure TTestLibraryDatabase.LoadReadsFoldersAndVirtualFolders;
var
  Lib: TLibraryManager;
  SL: TStringList;
begin
  WriteSampleDatabase;
  Lib := TLibraryManager.Create(FDbFile);
  SL  := TStringList.Create;
  try
    Lib.LoadDatabase;

    Lib.GetScanFolders(SL);
    AssertEquals('Library folder count', 2, SL.Count);
    AssertTrue('D:\Music', SL.IndexOf('D:\Music') >= 0);
    AssertTrue('E:\Klassik', SL.IndexOf('E:\Klassik') >= 0);

    SL.Clear;
    AssertTrue('Link known', Lib.GetVirtualLinkTargets(LINK_PATH, SL));
    AssertEquals('Link target count', 2, SL.Count);
    AssertTrue('Bach', SL.IndexOf('E:\Klassik\Bach') >= 0);
    AssertTrue('Händel', SL.IndexOf('E:\Klassik\Händel') >= 0);

    SL.Clear;
    AssertTrue('Link without targets known', Lib.GetVirtualLinkTargets(EMPTY_LINK, SL));
    AssertEquals('No targets', 0, SL.Count);
  finally
    SL.Free;
    Lib.Free;
  end;
end;

// A folder as the album tiles show it: its own tracks and those of the
// virtual folders in it, each once, also when two links point at each other
procedure TTestLibraryDatabase.FolderWithVirtualFoldersGivesTheirTracksToo;
const
  FAV_LINK  = 'D:\Music\Jazz\Favourites.aullink';
  BACK_LINK = 'E:\Klassik\Bach\Back.aullink';

  function Line(const APath, AFolder, ATitle: string): string;
  begin
    Result := TrackLine([APath, AFolder, ATitle, 'Artist', ATitle + ' album', 'Genre', '1',
      '1500000000', '03:00', 'Artist', '1', '2000', '2000', '44100', '16', '1700000000', 'False',
      '1000', '', '', '']);
  end;

var
  Lib: TLibraryManager;
  SL: TStringList;
  TL: TTrackList;
  Txt: string;

  function Has(const APath: string): Boolean;
  var
    I: Integer;
  begin
    Result := False;
    for I := 0 to TL.Count - 1 do
      if SameText(TL[I]^.FilePath, APath) then Exit(True);
  end;

begin
  Txt := FDbFile + '.links.txt';
  SL := TStringList.Create;
  TL := TTrackList.Create;
  Lib := TLibraryManager.Create(FDbFile);
  try
    SL.Add('?FOLDER?D:\Music');
    SL.Add('?FOLDER?E:\Klassik');
    SL.Add('?LINK?' + FAV_LINK + #9 + 'E:\Klassik\Bach');
    SL.Add('?LINK?' + FAV_LINK + #9 + 'D:\Music\Jazz\Miles');     // inside its own folder
    SL.Add('?LINK?' + BACK_LINK + #9 + 'D:\Music\Jazz');          // and back again
    SL.Add(Line('D:\Music\Jazz\Miles\a.flac', 'D:\Music\Jazz\Miles', 'A'));
    SL.Add(Line('D:\Music\Rock\b.flac', 'D:\Music\Rock', 'B'));
    SL.Add(Line('E:\Klassik\Bach\c.flac', 'E:\Klassik\Bach', 'C'));
    SL.Add(Line('E:\Klassik\Mozart\d.flac', 'E:\Klassik\Mozart', 'D'));
    SL.SaveToFile(Txt, TEncoding.UTF8);
    AssertEquals('Imported', 4, ImportTextDatabase(Lib, Txt));

    Lib.GetVirtualLinksUnder('D:\Music', SL);
    AssertEquals('Links below D:\Music', 1, SL.Count);
    AssertEquals('The link', FAV_LINK, SL[0]);
    Lib.GetVirtualLinksUnder('D:\Music\Rock', SL);
    AssertEquals('None below Rock', 0, SL.Count);

    Lib.GetTracksInFolderWithLinks('D:\Music\Jazz', TL);
    AssertEquals('Jazz: its own track and the linked one, each once', 2, TL.Count);
    AssertTrue('Jazz: own', Has('D:\Music\Jazz\Miles\a.flac'));
    AssertTrue('Jazz: linked', Has('E:\Klassik\Bach\c.flac'));

    Lib.GetTracksInFolderWithLinks('D:\Music', TL);
    AssertEquals('The library folder: the link lies in a sub folder', 3, TL.Count);
    AssertTrue('Music: linked', Has('E:\Klassik\Bach\c.flac'));
    AssertFalse('Music: not what no link leads to', Has('E:\Klassik\Mozart\d.flac'));

    Lib.GetTracksInFolderWithLinks(FAV_LINK, TL);
    AssertEquals('The virtual folder itself', 2, TL.Count);

    Lib.GetTracksInFolderWithLinks('E:\Klassik\Mozart', TL);
    AssertEquals('A folder without links: its own tracks', 1, TL.Count);

    Lib.GetTracksInFolderWithLinks('E:\Klassik', TL);
    AssertEquals('Through the link back: everything but Rock', 3, TL.Count);
    AssertFalse('Klassik: Rock is not linked', Has('D:\Music\Rock\b.flac'));

    Lib.GetTracksInFolderWithLinks('', TL);
    AssertEquals('No path', 0, TL.Count);
  finally
    Lib.Free;
    TL.Free;
    SL.Free;
    DeleteFile(Txt);
  end;
end;

// The Composers group: a track with two composers is listed under both, a
// track without one under "Unknown Composer", and two recordings of one
// work stay two albums
procedure TTestLibraryDatabase.ComposersGroupListsEachComposer;

  function Line(const AFile, AArtist, AAlbum, AComposer: string): string;
  begin
    Result := TrackLine(['D:\Music\' + AFile, 'D:\Music\' + ExtractFileDir(AFile), 'Title', AArtist, AAlbum,
      'Classical', '1', '1500000000', '03:00', AArtist, '1', '2000', '2000', '44100', '16', '1700000000',
      'False', '1000', '', AComposer, '']);
  end;

var
  Lib: TLibraryManager;
  SL: TStringList;
  TL: TTrackList;
  Txt: string;
begin
  Txt := FDbFile + '.composers.txt';
  SL := TStringList.Create;
  TL := TTrackList.Create;
  Lib := TLibraryManager.Create(FDbFile);
  try
    SL.Add('?FOLDER?D:\Music');
    SL.Add(Line('Recital\1.flac', 'Pianist A', 'Recital', 'Bach; Gounod'));
    SL.Add(Line('Gould\1.flac', 'Gould', 'Goldberg Variations', 'Bach'));
    SL.Add(Line('Lang\1.flac', 'Lang', 'Goldberg Variations', 'Bach'));
    SL.Add(Line('Lang\2.flac', 'Lang', 'Goldberg Variations', 'Bach'));
    SL.Add(Line('Pop\1.flac', 'Band', 'Songs', ''));
    SL.SaveToFile(Txt, TEncoding.UTF8);
    AssertEquals('Imported', 5, ImportTextDatabase(Lib, Txt));

    Lib.GetUniqueComposers(SL);
    AssertEquals('Composers', 3, SL.Count);
    AssertTrue('Bach', SL.IndexOf('Bach') >= 0);
    AssertTrue('Gounod', SL.IndexOf('Gounod') >= 0);
    AssertTrue('Unknown', SL.IndexOf(LBL_UNKNOWN_COMPOSER) >= 0);

    Lib.GetTracksByComposer('Bach', TL);
    AssertEquals('Bach: all four', 4, TL.Count);
    Lib.GetComposersOfTracks(TL, SL);
    AssertEquals('The composers of those tracks', 2, SL.Count);
    AssertTrue('Gounod among them', SL.IndexOf('Gounod') >= 0);
    Lib.GetTracksByComposer('gounod', TL);
    AssertEquals('Gounod, any case: the shared track', 1, TL.Count);
    Lib.GetTracksByComposer(LBL_UNKNOWN_COMPOSER, TL);
    AssertEquals('Without a composer', 1, TL.Count);
    AssertEquals('It is the pop track', 'Songs', TL[0]^.Album);
    Lib.GetTracksByComposer('Nobody', TL);
    AssertEquals('An unknown name', 0, TL.Count);

    Lib.GetAlbumsByComposer('Bach', SL);
    AssertEquals('Bach: two recordings and the recital', 3, SL.Count);
    AssertTrue('Gould', SL.IndexOf('Gould - Goldberg Variations') >= 0);
    AssertTrue('Lang', SL.IndexOf('Lang - Goldberg Variations') >= 0);
    AssertTrue('Recital', SL.IndexOf('Pianist A - Recital') >= 0);
    Lib.GetAlbumsByComposer('Gounod', SL);
    AssertEquals('Gounod: the recital only', 1, SL.Count);

    Lib.GetTracksByComposerAndAlbum('Bach', 'Lang - Goldberg Variations', TL);
    AssertEquals('One recording', 2, TL.Count);
    Lib.GetTracksByComposerAndAlbum('Gounod', 'Lang - Goldberg Variations', TL);
    AssertEquals('Not this composer', 0, TL.Count);
    Lib.GetTracksByComposerAndAlbum(LBL_UNKNOWN_COMPOSER, 'Band - Songs', TL);
    AssertEquals('The album without a composer', 1, TL.Count);
  finally
    Lib.Free;
    TL.Free;
    SL.Free;
    DeleteFile(Txt);
  end;
end;

// The search takes "op 27" and "op. 27" as the same, whichever way the tag
// or the search has it; numbers still match inside longer ones
procedure TTestLibraryDatabase.SearchPassesOverFullStopsAndCommas;

  function Line(const AFile, ATitle, AArtist: string): string;
  begin
    Result := TrackLine(['D:\Music\' + AFile, 'D:\Music', ATitle, AArtist, 'Album', 'Genre', '1',
      '1500000000', '03:00', AArtist, '1', '2000', '2000', '44100', '16', '1700000000', 'False',
      '1000', '', '', '']);
  end;

var
  Lib: TLibraryManager;
  SL, A, B, C, D: TStringList;
  TL: TTrackList;
  Txt: string;

  function Hits(const AQuery: string): Integer;
  begin
    Lib.SearchLibrary(AQuery, A, B, C, D, TL);
    Result := TL.Count;
  end;

begin
  Txt := FDbFile + '.search.txt';
  SL := TStringList.Create;
  A := TStringList.Create;
  B := TStringList.Create;
  C := TStringList.Create;
  D := TStringList.Create;
  TL := TTrackList.Create;
  Lib := TLibraryManager.Create(FDbFile);
  try
    SL.Add('?FOLDER?D:\Music');
    SL.Add(Line('1.flac', 'Sonata Op 27 No 2', 'Pianist'));
    SL.Add(Line('2.flac', 'Sonata Op. 27, No. 2', 'Pianist'));
    SL.Add(Line('3.flac', 'Quartet Op.27', 'Quartet'));
    SL.Add(Line('4.flac', 'Suite Op. 127', 'J.S. Bach'));
    SL.Add(Line('5.flac', 'Rose Rouge', 'St. Germain'));
    SL.SaveToFile(Txt, TEncoding.UTF8);
    AssertEquals('Imported', 5, ImportTextDatabase(Lib, Txt));

    AssertEquals('Without stops: every spelling of the tag', 4, Hits('op 27'));
    AssertEquals('With a stop: the same', 4, Hits('op. 27'));
    AssertEquals('Stop and comma typed', 2, Hits('op. 27, no. 2'));
    AssertEquals('Written together in the tag', 1, Hits('quartet op 27'));
    AssertEquals('Initials without their stops', 1, Hits('js bach'));
    AssertEquals('Initials with them', 1, Hits('j.s. bach'));
    AssertEquals('An abbreviation without its stop', 1, Hits('st germain'));
    AssertEquals('And with it', 1, Hits('st. germain'));
    AssertEquals('A number inside a longer one, as before', 1, Hits('127'));
    AssertEquals('Nothing but stops finds nothing', 0, Hits('...'));
    AssertEquals('A word that is not there', 0, Hits('op 28'));
  finally
    Lib.Free;
    TL.Free;
    D.Free;
    C.Free;
    B.Free;
    A.Free;
    SL.Free;
    DeleteFile(Txt);
  end;
end;

// Capitals and small letters are the same to the search and to a playlist
// rule in Cyrillic and Greek too, and in the Latin letters that keep their
// form when accents are stripped
procedure TTestLibraryDatabase.SearchIgnoresCapitalsInEveryAlphabet;

  function Line(const AFile, ATitle, AArtist: string): string;
  begin
    Result := TrackLine(['D:\Music\' + AFile, 'D:\Music', ATitle, AArtist, 'Album', 'Genre', '1',
      '1500000000', '03:00', AArtist, '1', '2000', '2000', '44100', '16', '1700000000', 'False',
      '1000', '', '', '']);
  end;

var
  Lib: TLibraryManager;
  SL, A, B, C, D: TStringList;
  TL: TTrackList;
  Txt: string;

  function Hits(const AQuery: string): Integer;
  begin
    Lib.SearchLibrary(AQuery, A, B, C, D, TL);
    Result := TL.Count;
  end;

  function RuleHits(const AQuery: string): Integer;
  begin
    Lib.GetTracksByQuery(AQuery, TL);
    Result := TL.Count;
  end;

begin
  Txt := FDbFile + '.case.txt';
  SL := TStringList.Create;
  A := TStringList.Create;
  B := TStringList.Create;
  C := TStringList.Create;
  D := TStringList.Create;
  TL := TTrackList.Create;
  Lib := TLibraryManager.Create(FDbFile);
  try
    SL.Add('?FOLDER?D:\Music');
    SL.Add(Line('1.flac', 'Группа крови', 'КИНО'));
    SL.Add(Line('2.flac', 'Звезда по имени Солнце', 'Кино'));
    SL.Add(Line('3.flac', 'Συννεφιασμένη Κυριακή', 'ΤΣΙΤΣΑΝΗΣ'));
    SL.Add(Line('4.flac', 'Straße', 'ÞEYR'));
    SL.Add(Line('5.flac', 'So What', 'Miles Davis'));
    SL.SaveToFile(Txt, TEncoding.UTF8);
    AssertEquals('Imported', 5, ImportTextDatabase(Lib, Txt));

    AssertEquals('Cyrillic, small letters typed', 2, Hits('кино'));
    AssertEquals('Cyrillic, capitals typed', 2, Hits('КИНО'));
    AssertEquals('A Cyrillic title', 1, Hits('ГРУППА'));
    AssertEquals('Greek, small letters typed', 1, Hits('τσιτσανης'));
    AssertEquals('A Latin letter that keeps its form', 1, Hits('þeyr'));
    AssertEquals('Latin as before', 1, Hits('miles'));
    AssertEquals('A playlist rule, small letters', 2, RuleHits('%artist% HAS кино'));
    AssertEquals('A playlist rule, capitals', 2, RuleHits('%artist% HAS КИНО'));
  finally
    Lib.Free;
    TL.Free;
    D.Free;
    C.Free;
    B.Free;
    A.Free;
    SL.Free;
    DeleteFile(Txt);
  end;
end;

procedure TTestLibraryDatabase.LoadDecodesEscapedCharacters;
var
  Lib: TLibraryManager;
  Rec: TTrackInfo;
  T: PTrackInfo;
begin
  WriteSampleDatabase;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Track 2 found', Lib.TryGetTrack(TRACK2_PATH, Rec));
    T := @Rec;
    AssertEquals('<br> becomes a line break', 'Largo' + sLineBreak + 'Goin'' Home', T^.Title);
    AssertEquals('<lt> becomes a literal <', 'Symphonie Nr. 9 <br> «Aus der Neuen Welt»', T^.Album);
    AssertEquals('<tab> becomes a tab', 'Live' + #9 + '1985', T^.Comment);
    AssertEquals('Unicode', 'Antonín Dvořák', T^.AlbumArtist);
    AssertFalse('HasReplayGain', T^.HasReplayGain);
    AssertEquals('Empty field', '', T^.Performer);
  finally
    Lib.Free;
  end;
end;

// The key of a track's play statistics is stored in their file, so it keeps
// its form - small ASCII letters, Latin accents off, every other letter as
// the tag has it - whatever the search does with capitals in other
// alphabets. The library (import, load, an edited record) builds the key the
// playlist and Properties build from the tags.
procedure TTestLibraryDatabase.TheStatisticsKeyKeepsItsFormInEveryAlphabet;
const
  KEY_CYRILLIC = 'КИНО::album::Группа крови';
  KEY_GREEK    = 'ΤΣΙΤΣΑΝΗΣ::album::Συννεφιασμένη Κυριακή';
  KEY_LATIN    = 'miles davis::album::so what';
  KEY_ACCENT   = 'antonin dvorak::album::largo';
  KEY_EDITED   = 'КИНО::album::ГРУППА КРОВИ (live)';
  // Stored keys as the bytes of their UTF-8 text (see CheckStoredForms).
  // These are what the statistics files hold: a difference here means that
  // ratings and play counts are no longer found, never that the lines below
  // are to be written anew.
  KEYHEX_LETTERS     =
    '6161616161616165636565656569696969646E6F6F6F6F6FC3976F7575757579C39E7373' +
    '6161616161616165636565656569696969646E6F6F6F6F6FC3B76F7575757579C3BE79' +
    '616161616161636363636363636364646464656565656565656565656767676767676767' +
    'C4A4C4A5C4A6C4A769696969696969696969C4B2C4B3C4B4C4B5C4B6C4B7C4B8' +
    '6C6C6C6C6C6CC4BFC5806C6C6E6E6E6E6E6EC589C58AC58B6F6F6F6F6F6F6F656F65' +
    '7272727272727373737373737373747474747474757575757575757575757575' +
    'C5B4C5B57979797A7A7A7A7A7AC5BFC898C899E1BA9E' +
    '3A3A616C62756D3A3A7469746C65';
  KEYHEX_PUNCTUATION =
    '6D722E20742C206A722E3A3A6E6F2E2035202D20226C6976652220283230303129205B6469736320315D' +
    '3A3A6974277320612E6D2E202F20702E6D2E3F';
  KEYHEX_NO_TAGS     =
    '756E6B6E6F776E206172746973743A3A756E6B6E6F776E20616C62756D3A3A303120747261636B2030312E666C6163';

  function Line(const AFile, ATitle, AArtist: string): string;
  begin
    Result := TrackLine(['D:\Music\' + AFile, 'D:\Music', ATitle, AArtist, 'Album', 'Genre', '1',
      '1500000000', '03:00', AArtist, '1', '2000', '2000', '44100', '16', '1700000000', 'False',
      '1000', '', '', '']);
  end;

var
  Lib: TLibraryManager;
  Stats: TUserStatsManager;
  SL: TStringList;
  Txt: string;
  T: TTrackInfo;
  P: PUserTrackStats;

  procedure CheckKey(ALib: TLibraryManager; const AWhen, AFile, AKey: string);
  begin
    AssertTrue(AWhen + ': ' + AFile + ' found', ALib.TryGetTrack('D:\Music\' + AFile, T));
    AssertEquals(AWhen + ': the key of ' + AFile, AKey, T.PrimaryFingerprint);
    AssertEquals(AWhen + ': ' + AFile + ' as the tags give it',
      Stats.GenerateFingerprint(T.AlbumArtist, T.Album, T.Title), T.PrimaryFingerprint);
  end;

  function HexOf(const S: string): string;
  var
    K: Integer;
  begin
    Result := '';
    for K := 1 to Length(S) do
      Result := Result + IntToHex(Ord(S[K]), 2);
  end;

  // The key of a track both ways it is made: from the tags alone, and from
  // the tags with their search forms as the library makes it
  procedure CheckForm(AStats: TUserStatsManager; const AWhat, AArtist, AAlbum, ATitle, AKeyHex: string);
  var
    Primary, Fallback: string;
  begin
    AssertEquals(AWhat + ': from the tags', AKeyHex,
      HexOf(AStats.GenerateFingerprint(AArtist, AAlbum, ATitle)));
    AStats.TrackFingerprints(AArtist, AArtist, AAlbum, ATitle,
      SearchForm(AArtist), SearchForm(AArtist), SearchForm(AAlbum), SearchForm(ATitle),
      Primary, Fallback);
    AssertEquals(AWhat + ': as the library makes it', AKeyHex, HexOf(Primary));
    AssertEquals(AWhat + ': no second key', '', Fallback);
  end;

  // The keys as they are stored (their UTF-8 bytes), for every letter of
  // Latin-1 and Latin Extended-A - with and without an accent that the key
  // drops -, for a letter outside them, for punctuation, and for a track
  // whose file has no artist and no album tag
  procedure CheckStoredForms(AStats: TUserStatsManager);
  var
    Letters: UnicodeString;
    C: Integer;
  begin
    Letters := '';
    for C := $00C0 to $017F do
      Letters := Letters + WideChar(C);
    Letters := Letters + WideChar($0218) + WideChar($0219) + WideChar($1E9E);
    CheckForm(AStats, 'Every letter', UTF8Encode(Letters), 'Album', 'Title', KEYHEX_LETTERS);
    CheckForm(AStats, 'Punctuation', 'Mr. T, Jr.', 'No. 5 - "Live" (2001) [Disc 1]',
      '  It''s A.M. / P.M.?  ', KEYHEX_PUNCTUATION);
    CheckForm(AStats, 'No tags', LBL_UNKNOWN_ARTIST, LBL_UNKNOWN_ALBUM, '01 Track 01.flac',
      KEYHEX_NO_TAGS);
  end;

  procedure CheckAll(ALib: TLibraryManager; const AWhen: string);
  begin
    CheckKey(ALib, AWhen, '1.flac', KEY_CYRILLIC);
    CheckKey(ALib, AWhen, '3.flac', KEY_GREEK);
    CheckKey(ALib, AWhen, '5.flac', KEY_LATIN);
    CheckKey(ALib, AWhen, '6.flac', KEY_ACCENT);
  end;

begin
  Txt := FDbFile + '.key.txt';
  SL := TStringList.Create;
  Stats := TUserStatsManager.Create(FDbFile + '.stats.adb');
  UserStatsManager := Stats;
  Lib := TLibraryManager.Create(FDbFile);
  try
    // a rating given before, under the key as it is stored
    Stats.GetStats(KEY_CYRILLIC)^.Rating := 4;

    SL.Add('?FOLDER?D:\Music');
    SL.Add(Line('1.flac', 'Группа крови', 'КИНО'));
    SL.Add(Line('3.flac', 'Συννεφιασμένη Κυριακή', 'ΤΣΙΤΣΑΝΗΣ'));
    SL.Add(Line('5.flac', 'So What', 'Miles Davis'));
    SL.Add(Line('6.flac', 'Largo', 'Antonín Dvořák'));
    SL.SaveToFile(Txt, TEncoding.UTF8);
    AssertEquals('Imported', 4, ImportTextDatabase(Lib, Txt));
    CheckAll(Lib, 'Imported');

    AssertTrue('Track 1', Lib.TryGetTrack('D:\Music\1.flac', T));
    P := Stats.PeekStats(T.PrimaryFingerprint);
    AssertNotNull('The rating is found through the library', P);
    AssertEquals('The rating', 4, P^.Rating);

    // saved and loaded again
    Lib.IsDirty := True;
    Lib.SaveDatabase;
    FreeAndNil(Lib);
    Lib := TLibraryManager.Create(FDbFile);
    Lib.LoadDatabase;
    CheckAll(Lib, 'Loaded');

    // an edited title: the key in the same form, and the rating goes with it
    AssertTrue('Track 1 again', Lib.TryGetTrack('D:\Music\1.flac', T));
    T.Title := 'ГРУППА КРОВИ (live)';
    Lib.UpdateRecord(T);
    CheckKey(Lib, 'Edited', '1.flac', KEY_EDITED);
    P := Stats.PeekStats(KEY_EDITED);
    AssertNotNull('The rating moved to the new key', P);
    AssertEquals('The rating after the edit', 4, P^.Rating);

    CheckStoredForms(Stats);
  finally
    Lib.Free;
    UserStatsManager := nil;
    Stats.IsDirty := False;
    Stats.Free;
    SL.Free;
    DeleteFile(Txt);
  end;
end;

procedure TTestLibraryDatabase.SaveAndReloadKeepsEverything;
var
  First, Second: TLibraryManager;
begin
  WriteSampleDatabase;
  First := TLibraryManager.Create(FDbFile);
  try
    First.LoadDatabase;
    // Save with the library's own writer, then read it again
    First.IsDirty := True;
    First.SaveDatabase;
    AssertFalse('Clean after the save', First.IsDirty);

    Second := TLibraryManager.Create(FDbFile);
    try
      Second.LoadDatabase;
      CheckSameLibrary(First, Second);
    finally
      Second.Free;
    end;
  finally
    First.Free;
  end;
end;

procedure TTestLibraryDatabase.EditedTagsWithSpecialCharactersSurvive;
var
  First, Second: TLibraryManager;
  Edit, Rec: TTrackInfo;
  T: PTrackInfo;
begin
  WriteSampleDatabase;
  First := TLibraryManager.Create(FDbFile);
  try
    First.LoadDatabase;

    // As the tag editor does it (TMetadataCustodian -> UpdateRecord)
    AssertTrue('Track 1 found', First.TryGetTrack(TRACK1_PATH, Edit));
    Edit.Title       := 'Literal <br> and <tab> and <lt> text';
    Edit.Album       := 'Album' + #9 + 'with a tab';
    Edit.Comment     := 'First line' + sLineBreak + 'Second line';
    Edit.Composer    := '坂本龍一';
    First.UpdateRecord(Edit);
    AssertTrue('Dirty after the edit', First.IsDirty);
    First.SaveDatabase;

    Second := TLibraryManager.Create(FDbFile);
    try
      Second.LoadDatabase;
      AssertTrue('Track 1 found after reload', Second.TryGetTrack(TRACK1_PATH, Rec));
      T := @Rec;
      AssertEquals('Literal tokens stay text', 'Literal <br> and <tab> and <lt> text', T^.Title);
      AssertEquals('Tab', 'Album' + #9 + 'with a tab', T^.Album);
      AssertEquals('Line break', 'First line' + sLineBreak + 'Second line', T^.Comment);
      AssertEquals('Unicode', '坂本龍一', T^.Composer);
      CheckSameLibrary(First, Second);
    finally
      Second.Free;
    end;
  finally
    First.Free;
  end;
end;

procedure TTestLibraryDatabase.NothingIsWrittenWhenNothingChanged;
var
  Lib: TLibraryManager;
begin
  WriteSampleDatabase;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertFalse('Not dirty after loading', Lib.IsDirty);
    // If SaveDatabase wrote anything, the file would exist again
    AssertTrue('Remove the file', DeleteFile(FDbFile));
    Lib.SaveDatabase;
    AssertFalse('Nothing written', FileExists(FDbFile));
  finally
    Lib.Free;
  end;
end;

procedure TTestLibraryDatabase.MissingFileGivesAnEmptyLibrary;
var
  Lib: TLibraryManager;
begin
  Lib := TLibraryManager.Create(FDir + 'NoSuchLibrary.db');
  try
    Lib.LoadDatabase;
    AssertEquals('No tracks', 0, Lib.GetTrackCount);
    AssertFalse('No library folders', Lib.HasScanFolders);
  finally
    Lib.Free;
  end;
end;

{ TTestLibraryAccess }

{ The questions the library tree asks per node (the tracks of a folder, an
  artist, a genre, an album; the albums of an artist or a genre) are answered
  from lookup lists. Every answer must be what a walk over all tracks with
  the condition of the question gives - for names in any case, tags with
  several names, spaces around them, empty tags - also after a tag changed. }
procedure TTestLibraryAccess.TheGettersAnswerAsAPlainWalkWould;
const
  ARTISTS: array[0..6] of string = ('Alpha', 'alpha; Beta', ' Beta ;Gamma', '', 'Delta;;Alpha', 'GAMMA', 'Epsilon');
  GENRES: array[0..4] of string = ('Jazz', 'jazz; Rock', '', 'Rock ; Pop', 'POP');
  ALBUMS: array[0..4] of string = ('First', 'first', ' Second ', '', 'Third');
var
  Tracks, Snap: TTrackInfoArray;
  Folders, Links, Names: TStringList;
  I, Round: Integer;
  T: TTrackInfo;

  function Composite(const ATrack: TTrackInfo): string;
  var
    Art: string;
  begin
    Art := Trim(ATrack.AlbumArtist);
    if Art = '' then Art := Trim(ATrack.Artist);
    if Art = '' then Art := 'Unknown Artist';
    Result := Format('%s - %s', [Art, Trim(ATrack.Album)]);
  end;

  function AlbumOf(const ATrack: TTrackInfo): string;
  begin
    Result := Trim(ATrack.Album);
    if Result = '' then Result := 'Unknown Album';
  end;

  { the names of a tag as the tree shows them: each item, or the "unknown" name }
  procedure Items(const ARaw, AUnknown: string);
  var
    Parts: TStringArray;
    K: Integer;
  begin
    if Trim(ARaw) = '' then
    begin
      Names.Add(AUnknown);
      Exit;
    end;
    Parts := ARaw.Split([';']);
    for K := 0 to High(Parts) do
      if Trim(Parts[K]) <> '' then Names.Add(Trim(Parts[K]));
  end;

  procedure CheckAll(const AWhen: string);
  var
    K, J, Want: Integer;
    L: TTrackList;
    SL, WantSL: TStringList;
    Nm: string;
  begin
    Snap := FLib.SnapshotTracks;
    L := TTrackList.Create;
    SL := TStringList.Create;
    WantSL := TStringList.Create;
    WantSL.Sorted := True;
    WantSL.Duplicates := dupIgnore;
    try
      { artists: their tracks and their albums, and the tracks of each album }
      Names.Clear;
      for K := 0 to High(Snap) do
      begin
        Items(Snap[K].AlbumArtist, 'Unknown Artist');
        Items(Snap[K].Artist, 'Unknown Artist');
      end;
      for J := 0 to Names.Count - 1 do
      begin
        Nm := Names[J];
        Want := 0;
        WantSL.Clear;
        for K := 0 to High(Snap) do
          if ContainsDelimitedItem(Snap[K].AlbumArtist, Nm) or ContainsDelimitedItem(Snap[K].Artist, Nm) then
          begin
            Inc(Want);
            WantSL.Add(AlbumOf(Snap[K]));
          end;
        FLib.GetTracksByArtist(Nm, L);
        AssertEquals(AWhen + ': tracks of artist "' + Nm + '"', Want, L.Count);
        FLib.GetAlbumsByArtist(Nm, SL);
        AssertEquals(AWhen + ': albums of artist "' + Nm + '"', WantSL.Text, SL.Text);
        if WantSL.Count > 0 then
        begin
          Want := 0;
          for K := 0 to High(Snap) do
            if (ContainsDelimitedItem(Snap[K].AlbumArtist, Nm) or ContainsDelimitedItem(Snap[K].Artist, Nm)) and
               SameText(AlbumOf(Snap[K]), WantSL[0]) then Inc(Want);
          FLib.GetTracksByArtistAndAlbum(Nm, WantSL[0], L);
          AssertEquals(AWhen + ': tracks of "' + Nm + '" / "' + WantSL[0] + '"', Want, L.Count);
        end;
      end;
      { genres }
      Names.Clear;
      for K := 0 to High(Snap) do Items(Snap[K].Genre, 'Unknown Genre');
      for J := 0 to Names.Count - 1 do
      begin
        Nm := Names[J];
        Want := 0;
        WantSL.Clear;
        for K := 0 to High(Snap) do
          if ContainsDelimitedItem(Snap[K].Genre, Nm) then
          begin
            Inc(Want);
            WantSL.Add(AlbumOf(Snap[K]));
          end;
        FLib.GetTracksByGenre(Nm, L);
        AssertEquals(AWhen + ': tracks of genre "' + Nm + '"', Want, L.Count);
        FLib.GetAlbumsByGenre(Nm, SL);
        AssertEquals(AWhen + ': albums of genre "' + Nm + '"', WantSL.Text, SL.Text);
        if WantSL.Count > 0 then
        begin
          Want := 0;
          for K := 0 to High(Snap) do
            if ContainsDelimitedItem(Snap[K].Genre, Nm) and SameText(AlbumOf(Snap[K]), WantSL[0]) then Inc(Want);
          FLib.GetTracksByGenreAndAlbum(Nm, WantSL[0], L);
          AssertEquals(AWhen + ': tracks of genre "' + Nm + '" / "' + WantSL[0] + '"', Want, L.Count);
        end;
      end;
      { albums and folders }
      for J := 0 to High(Snap) do
      begin
        Nm := Composite(Snap[J]);
        Want := 0;
        for K := 0 to High(Snap) do
          if SameText(Composite(Snap[K]), Trim(Nm)) then Inc(Want);
        FLib.GetTracksByAlbum(Nm, L);
        AssertEquals(AWhen + ': tracks of album "' + Nm + '"', Want, L.Count);
        Nm := Snap[J].FolderDir;
        Want := 0;
        for K := 0 to High(Snap) do
          if SameText(ExcludeTrailingPathDelimiter(Snap[K].FolderDir), ExcludeTrailingPathDelimiter(Nm)) then Inc(Want);
        FLib.GetTracksInFolder(UpperCase(Nm), L);
        AssertEquals(AWhen + ': tracks in folder "' + Nm + '"', Want, L.Count);
      end;
      FLib.GetTracksByArtist('No Such Artist', L);
      AssertEquals(AWhen + ': an unknown name', 0, L.Count);
    finally
      WantSL.Free;
      SL.Free;
      L.Free;
    end;
  end;

begin
  Tracks := nil;
  SetLength(Tracks, 140);
  for I := 0 to High(Tracks) do
  begin
    Tracks[I] := Default(TTrackInfo);
    Tracks[I].FolderDir := Format('D:\Music\Folder %d', [I mod 9]);
    if I mod 4 = 0 then Tracks[I].FolderDir := Tracks[I].FolderDir + '\';
    Tracks[I].FilePath := Format('D:\Music\Folder %d\%.3d.flac', [I mod 9, I]);
    Tracks[I].Title := Format('Track %d', [I]);
    Tracks[I].Artist := ARTISTS[I mod 7];
    Tracks[I].AlbumArtist := ARTISTS[(I div 3) mod 7];
    Tracks[I].Genre := GENRES[I mod 5];
    Tracks[I].Album := ALBUMS[(I div 2) mod 5];
    Tracks[I].TrackNumber := I mod 12 + 1;
  end;
  Folders := TStringList.Create;
  Links := TStringList.Create;
  Names := TStringList.Create;
  Names.Sorted := True;
  Names.Duplicates := dupIgnore;
  try
    Folders.Add('D:\Music');
    AssertTrue('The library took the tracks', FLib.ReplaceContent(Tracks, Folders, Links) >= 0);
    AssertEquals('All tracks', Length(Tracks), FLib.GetTrackCount);
    CheckAll('fresh');
    { tags changed: the answers follow }
    for Round := 0 to 2 do
    begin
      AssertTrue('A track to change', FLib.TryGetTrack(Tracks[Round * 11].FilePath, T));
      T.Artist := 'Zeta; alpha';
      T.AlbumArtist := '';
      T.Genre := 'Blues';
      T.Album := 'Fourth';
      FLib.UpdateRecord(T);
    end;
    CheckAll('after edits');
  finally
    Names.Free;
    Links.Free;
    Folders.Free;
  end;
end;

procedure TTestLibraryAccess.SetUp;
begin
  FDir := CreateTestDir;
  WriteSampleLibrary(FDir + 'Library.db');
  FLib := TLibraryManager.Create(FDir + 'Library.db');
  FLib.LoadDatabase;
end;

procedure TTestLibraryAccess.TearDown;
begin
  FreeAndNil(FLib);
  RemoveTestDir(FDir);
end;

procedure TTestLibraryAccess.TryGetTrackReturnsACopy;
var
  T, Again: TTrackInfo;
begin
  AssertTrue('Found', FLib.TryGetTrack(TRACK1_PATH, T));
  AssertEquals('Title', 'So What', T.Title);
  AssertTrue('HasReplayGain', T.HasReplayGain);

  // Changing the copy must not change the library
  T.Title         := 'Changed';
  T.HasReplayGain := False;
  AssertTrue('Found again', FLib.TryGetTrack(TRACK1_PATH, Again));
  AssertEquals('Library title unchanged', 'So What', Again.Title);
  AssertTrue('Library flag unchanged', Again.HasReplayGain);
  AssertFalse('Not dirty', FLib.IsDirty);
end;

procedure TTestLibraryAccess.TryGetTrackOfAnUnknownPathFails;
var
  T: TTrackInfo;
begin
  T.Title := 'left over';
  AssertFalse('Unknown path', FLib.TryGetTrack('D:\Music\Not\In\Library.flac', T));
  AssertEquals('Empty record', '', T.Title);
  AssertEquals('Empty path', '', T.FilePath);
end;

procedure TTestLibraryAccess.SnapshotHasCopiesOfAllTracks;
var
  Snap: TTrackInfoArray;
  T: TTrackInfo;
  I: Integer;
  Found1, Found2: Boolean;
begin
  Snap := FLib.SnapshotTracks;
  AssertEquals('Count', FLib.GetTrackCount, Length(Snap));
  Found1 := False;
  Found2 := False;
  for I := 0 to High(Snap) do
  begin
    if Snap[I].FilePath = TRACK1_PATH then Found1 := True;
    if Snap[I].FilePath = TRACK2_PATH then Found2 := True;
    Snap[I].Title := 'Changed';
  end;
  AssertTrue('Track 1 in the snapshot', Found1);
  AssertTrue('Track 2 in the snapshot', Found2);

  AssertTrue('Found', FLib.TryGetTrack(TRACK1_PATH, T));
  AssertEquals('Library unchanged by the snapshot', 'So What', T.Title);
end;

procedure TTestLibraryAccess.AnyTrackMissingReplayGain;
var
  Files: TStringList;
begin
  Files := TStringList.Create;
  try
    AssertFalse('Empty list', FLib.AnyTrackMissingReplayGain(Files));

    Files.Add(TRACK1_PATH);
    AssertFalse('Only a track with ReplayGain', FLib.AnyTrackMissingReplayGain(Files));

    Files.Add('D:\Music\Not\In\Library.flac');
    AssertFalse('Files outside the library do not count', FLib.AnyTrackMissingReplayGain(Files));

    Files.Add(TRACK2_PATH);
    AssertTrue('Track 2 has no ReplayGain', FLib.AnyTrackMissingReplayGain(Files));

    AssertFalse('nil list', FLib.AnyTrackMissingReplayGain(nil));
  finally
    Files.Free;
  end;
end;

procedure TTestLibraryAccess.SetReplayGainFlagIsSavedWithDateAndSize;
var
  Reloaded: TLibraryManager;
  T: TTrackInfo;
begin
  AssertFalse('Clean after loading', FLib.IsDirty);
  AssertTrue('Track 2 found', FLib.SetReplayGainFlag(TRACK2_PATH, True, 1600000123, 987654321));
  AssertTrue('Dirty after the change', FLib.IsDirty);

  FLib.SaveDatabase;
  Reloaded := TLibraryManager.Create(FDir + 'Library.db');
  try
    Reloaded.LoadDatabase;
    AssertTrue('Found after reload', Reloaded.TryGetTrack(TRACK2_PATH, T));
    AssertTrue('Flag saved', T.HasReplayGain);
    AssertEquals('Date saved', 1600000123, T.LastModified);
    AssertEquals('Size saved', 987654321, T.FileSize);
  finally
    Reloaded.Free;
  end;

  AssertFalse('Unknown path', FLib.SetReplayGainFlag('D:\Music\Not\In\Library.flac', True));
end;

procedure TTestLibraryAccess.SetReplayGainFlagWithoutAChangeKeepsTheLibraryClean;
var
  T: TTrackInfo;
begin
  // Track 1 already has ReplayGain; no date / size given
  AssertTrue('Found', FLib.SetReplayGainFlag(TRACK1_PATH, True));
  AssertFalse('Nothing changed, nothing to save', FLib.IsDirty);

  // The same date and size as stored: still no change
  AssertTrue('Found', FLib.TryGetTrack(TRACK1_PATH, T));
  FLib.SetReplayGainFlag(TRACK1_PATH, True, T.LastModified, T.FileSize);
  AssertFalse('Same date and size, nothing to save', FLib.IsDirty);
end;

procedure TTestLibraryAccess.SetReplayGainFlagsCountsTheChanges;
var
  Files: TStringList;
  T: TTrackInfo;
begin
  Files := TStringList.Create;
  try
    Files.Add(TRACK1_PATH);                      // already True
    Files.Add(TRACK2_PATH);                      // False -> True
    Files.Add('D:\Music\Not\In\Library.flac');   // not in the library
    AssertEquals('One track changed', 1, FLib.SetReplayGainFlags(Files, True));
    AssertTrue('Dirty', FLib.IsDirty);
    AssertTrue('Found', FLib.TryGetTrack(TRACK2_PATH, T));
    AssertTrue('Track 2 now has ReplayGain', T.HasReplayGain);

    AssertEquals('Nothing left to change', 0, FLib.SetReplayGainFlags(Files, True));
    AssertEquals('Both cleared', 2, FLib.SetReplayGainFlags(Files, False));
  finally
    Files.Free;
  end;
end;

procedure TTestLibraryAccess.ClearReplayGainForAlbumsOnlyTouchesThoseAlbums;
var
  Albums: TStringList;
  T: TTrackInfo;
begin
  // Give track 2 ReplayGain too, then clear only track 1's album
  FLib.SetReplayGainFlag(TRACK2_PATH, True);
  FLib.IsDirty := False;

  Albums := TStringList.Create;
  try
    Albums.Sorted := True;   // as TMetadataCustodian's tainted album list
    Albums.Add('Kind of Blue');
    AssertEquals('One track cleared', 1, FLib.ClearReplayGainForAlbums(Albums));
    AssertTrue('Dirty', FLib.IsDirty);

    AssertTrue('Track 1 found', FLib.TryGetTrack(TRACK1_PATH, T));
    AssertFalse('Track 1 cleared', T.HasReplayGain);
    AssertTrue('Track 2 found', FLib.TryGetTrack(TRACK2_PATH, T));
    AssertTrue('Track 2 untouched', T.HasReplayGain);

    AssertEquals('Nothing left to clear', 0, FLib.ClearReplayGainForAlbums(Albums));
  finally
    Albums.Free;
  end;
end;

type
  // Reads track 1 again and again (as the ReplayGain thread does)
  TTrackReaderThread = class(TThread)
  private
    FLib    : TLibraryManager;
    FRounds : Integer;
  protected
    procedure Execute; override;
  public
    Reads, BadTitles : Integer;
    ErrorText        : string;
    constructor Create(ALib: TLibraryManager; ARounds: Integer);
  end;

constructor TTrackReaderThread.Create(ALib: TLibraryManager; ARounds: Integer);
begin
  FLib            := ALib;
  FRounds         := ARounds;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TTrackReaderThread.Execute;
var
  I: Integer;
  T: TTrackInfo;
begin
  try
    for I := 1 to FRounds do
      if FLib.TryGetTrack(TRACK1_PATH, T) then
      begin
        Inc(Reads);
        if (T.Title <> 'So What') and (T.Title <> 'Title A') and (T.Title <> 'Title B') then
          Inc(BadTitles);
      end;
  except
    on E: Exception do
      ErrorText := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TTestLibraryAccess.ReadsFromAThreadWhileTheMainThreadEdits;
const
  ROUNDS = 20000;
var
  Reader : TTrackReaderThread;
  Edit   : TTrackInfo;
  I      : Integer;
begin
  AssertTrue('Found', FLib.TryGetTrack(TRACK1_PATH, Edit));
  Reader := TTrackReaderThread.Create(FLib, ROUNDS);
  try
    // UpdateRecord replaces the record's strings; without the lock the reader
    // could copy a string that is being freed (a crash or a garbled title)
    for I := 1 to ROUNDS do
    begin
      if Odd(I) then
        Edit.Title := 'Title A'
      else
        Edit.Title := 'Title B';
      FLib.UpdateRecord(Edit);
    end;
    Reader.WaitFor;

    AssertEquals('No error in the reader', '', Reader.ErrorText);
    AssertEquals('Every read found the track', ROUNDS, Reader.Reads);
    AssertEquals('Every title read was complete', 0, Reader.BadTitles);
  finally
    Reader.Free;
  end;
end;

procedure TTestLibraryAccess.TrackListsHoldCopies;
var
  L: TTrackList;
  T: TTrackInfo;
begin
  L := TTrackList.Create;
  try
    FLib.GetTracksByArtist('Miles Davis', L);
    AssertEquals('One Miles Davis track', 1, L.Count);
    AssertEquals('Title', 'So What', L[0]^.Title);

    // Changing the copy must not change the library
    L[0]^.Title         := 'Changed';
    L[0]^.HasReplayGain := False;
    AssertTrue('Found', FLib.TryGetTrack(TRACK1_PATH, T));
    AssertEquals('Library title unchanged', 'So What', T.Title);
    AssertTrue('Library flag unchanged', T.HasReplayGain);
    AssertFalse('Not dirty', FLib.IsDirty);
  finally
    L.Free;
  end;
end;

// A list fetched before the library replaces all its records (here by an
// import; a finished scan does the same) keeps complete, unchanged tracks:
// it holds copies, not pointers to the library's records, which are
// disposed by then.
procedure TTestLibraryAccess.TrackListsStayValidWhenTheLibraryIsReplaced;
var
  InMusic, All: TTrackList;
  SL: TStringList;
  T: TTrackInfo;
  I: Integer;
  Track2: PTrackInfo;
begin
  InMusic := TTrackList.Create;
  All     := TTrackList.Create;
  SL      := TStringList.Create;
  try
    FLib.GetTracksInFolderRecursive('D:\Music', InMusic);
    FLib.GetAllTracks(All);
    AssertEquals('One track below D:\Music', 1, InMusic.Count);
    AssertEquals('All tracks', 2, All.Count);

    // A new library: track 1 with another title, track 2 gone (imported
    // from an edited text; the import replaces all records as a
    // load or a finished scan does)
    SampleLines(SL);
    for I := SL.Count - 1 downto 0 do
      if Pos(TRACK2_PATH, SL[I]) = 1 then
        SL.Delete(I)
      else
        SL[I] := StringReplace(SL[I], #9'So What'#9, #9'So What (Take 2)'#9, []);
    SL.SaveToFile(FDir + 'Edited.txt', TEncoding.UTF8);
    AssertEquals('Imported', 1, ImportTextDatabase(FLib, FDir + 'Edited.txt'));

    AssertEquals('Library reloaded', 1, FLib.GetTrackCount);
    AssertTrue('Track 1 still there', FLib.TryGetTrack(TRACK1_PATH, T));
    AssertEquals('Library has the new title', 'So What (Take 2)', T.Title);
    AssertFalse('Track 2 gone from the library', FLib.ContainsTrack(TRACK2_PATH));

    // The copies are untouched
    AssertEquals('Copy keeps its title', 'So What', InMusic[0]^.Title);
    AssertEquals('Copy keeps its path', TRACK1_PATH, InMusic[0]^.FilePath);
    Track2 := nil;
    for I := 0 to All.Count - 1 do
      if All[I]^.FilePath = TRACK2_PATH then
        Track2 := All[I];
    AssertNotNull('Copy of the removed track 2 still there', Track2);
    AssertEquals('...and complete', 'Antonín Dvořák', Track2^.AlbumArtist);
    AssertEquals('...with its line break', 'Largo' + sLineBreak + 'Goin'' Home', Track2^.Title);
  finally
    SL.Free;
    All.Free;
    InMusic.Free;
  end;
end;

procedure TTestLibraryAccess.TrackListGettersFindTheRightTracks;
var
  L: TTrackList;
  Artists, Albums, Genres, Folders: TStringList;
begin
  L       := TTrackList.Create;
  Artists := TStringList.Create;
  Albums  := TStringList.Create;
  Genres  := TStringList.Create;
  Folders := TStringList.Create;
  try
    AssertEquals('Track count', 2, FLib.GetTrackCount);

    // Each getter empties the list first
    FLib.GetAllTracks(L);
    AssertEquals('All tracks', 2, L.Count);
    FLib.GetTracksByGenre('Klassik', L);
    AssertEquals('Genre', 1, L.Count);
    AssertEquals('Genre track', TRACK2_PATH, L[0]^.FilePath);

    FLib.GetTracksInFolder('E:\Klassik\Dvořák\Symphonie Nr. 9', L);
    AssertEquals('Folder', 1, L.Count);
    FLib.GetTracksInFolder('E:\Klassik', L);
    AssertEquals('Not recursive', 0, L.Count);
    FLib.GetTracksInFolderRecursive('E:\Klassik', L);
    AssertEquals('Recursive', 1, L.Count);

    FLib.GetTracksByAlbum('Miles Davis - Kind of Blue', L);
    AssertEquals('Album (artist - album)', 1, L.Count);
    FLib.GetTracksByArtistAndAlbum('Miles Davis', 'Kind of Blue', L);
    AssertEquals('Artist and album', 1, L.Count);
    FLib.GetTracksByGenreAndAlbum('Jazz', 'Kind of Blue', L);
    AssertEquals('Genre and album', 1, L.Count);
    FLib.GetTracksByGenreAndAlbum('Klassik', 'Kind of Blue', L);
    AssertEquals('Wrong genre for the album', 0, L.Count);

    FLib.SearchLibrary('largo', Artists, Albums, Genres, Folders, L);
    AssertEquals('Search: one track', 1, L.Count);
    AssertEquals('Search track', TRACK2_PATH, L[0]^.FilePath);
    AssertEquals('Search: its genre', 'Klassik', Genres.Text.Trim);
  finally
    Folders.Free;
    Genres.Free;
    Albums.Free;
    Artists.Free;
    L.Free;
  end;
end;

{ TTestLibraryStore }

procedure TTestLibraryStore.SetUp;
begin
  FDir    := CreateTestDir;
  FDbFile := FDir + 'library.adb';
  WriteSampleLibrary(FDbFile);
end;

procedure TTestLibraryStore.TearDown;
begin
  RemoveTestTree(FDir);
end;

function TTestLibraryStore.TitleAfterReload(const APath: string): string;
var
  Lib: TLibraryManager;
  T: TTrackInfo;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found after the reload', Lib.TryGetTrack(APath, T));
    Result := T.Title;
  finally
    Lib.IsDirty := False;
    Lib.Free;
  end;
end;

// An edit is in the journal at once: a crash before the next snapshot (here:
// IsDirty cleared, so the destructor writes none) loses nothing
procedure TTestLibraryStore.AnEditSurvivesWithoutASave;
var
  Lib: TLibraryManager;
  T: TTrackInfo;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK1_PATH, T));
    T.Title := 'So What (journal)';
    Lib.UpdateRecord(T);
    AssertTrue('Flag changed', Lib.SetReplayGainFlag(TRACK2_PATH, True, 1600000000, 42));
    AssertTrue('Journal written', FileExists(FDir + 'library.jnl'));
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
  AssertEquals('The edit came back from the journal', 'So What (journal)', TitleAfterReload(TRACK1_PATH));
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('A replayed journal is merged into the next snapshot', Lib.IsDirty);
    AssertTrue('Track 2 found', Lib.TryGetTrack(TRACK2_PATH, T));
    AssertTrue('ReplayGain flag from the journal', T.HasReplayGain);
    AssertEquals('Date from the journal', 1600000000, T.LastModified);
    AssertEquals('Size from the journal', 42, T.FileSize);
    AssertEquals('The other fields from the snapshot', 'Antonín Dvořák', T.AlbumArtist);
    AssertEquals('No track added', 2, Lib.GetTrackCount);
    Lib.SaveDatabase;
    AssertFalse('Merged', Lib.IsDirty);
  finally
    Lib.Free;
  end;
  AssertEquals('Kept in the new snapshot', 'So What (journal)', TitleAfterReload(TRACK1_PATH));
end;

// A change of many tracks at once writes its journal records with one flush;
// they are all there afterwards
procedure TTestLibraryStore.ABulkChangeSurvivesWithoutASave;
var
  Lib: TLibraryManager;
  Files: TStringList;
  T: TTrackInfo;
begin
  Files := TStringList.Create;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    Files.Add(TRACK1_PATH);
    Files.Add(TRACK2_PATH);
    Lib.SetReplayGainFlags(Files, False);
    Lib.SaveDatabase;
    AssertEquals('Both marked', 2, Lib.SetReplayGainFlags(Files, True));
    Lib.IsDirty := False;
  finally
    Lib.Free;
    Files.Free;
  end;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Track 1 found', Lib.TryGetTrack(TRACK1_PATH, T));
    AssertTrue('Track 1 from the journal', T.HasReplayGain);
    AssertTrue('Track 2 found', Lib.TryGetTrack(TRACK2_PATH, T));
    AssertTrue('Track 2 from the journal', T.HasReplayGain);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
end;

// The work of a track: in the journal behind the fields an earlier version
// reads, in the snapshot behind its tracks
procedure TTestLibraryStore.TheWorkSurvivesInTheJournalAndTheSnapshot;
var
  Lib: TLibraryManager;
  T: TTrackInfo;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertFalse('The sample library knows its works', Lib.NeedsRebuildForWorks);
    AssertTrue('Found', Lib.TryGetTrack(TRACK2_PATH, T));
    AssertEquals('None yet', '', T.Work);
    T.Work := '  Symphonie Nr. 9 «Aus der Neuen Welt»  ';
    Lib.UpdateRecord(T);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK2_PATH, T));
    AssertEquals('From the journal, trimmed', 'Symphonie Nr. 9 «Aus der Neuen Welt»', T.Work);
    AssertEquals('The other fields too', 'Antonín Dvořák', T.AlbumArtist);
    AssertTrue('Track 1 found', Lib.TryGetTrack(TRACK1_PATH, T));
    AssertEquals('Track 1 has none', '', T.Work);
    Lib.SaveDatabase;
  finally
    Lib.Free;
  end;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK2_PATH, T));
    AssertEquals('From the snapshot', 'Symphonie Nr. 9 «Aus der Neuen Welt»', T.Work);
    AssertTrue('Track 1 found', Lib.TryGetTrack(TRACK1_PATH, T));
    AssertEquals('Track 1 still has none', '', T.Work);
    AssertFalse('No rebuild asked for', Lib.NeedsRebuildForWorks);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
end;

// A crash right after a snapshot was written, before its new journal was
// started, leaves the old journal: it belongs to the previous snapshot and
// must not be replayed over the newer one
procedure TTestLibraryStore.AJournalOfAnOlderSnapshotIsIgnored;
var
  Lib: TLibraryManager;
  T: TTrackInfo;
  Old: TBytes;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK1_PATH, T));
    T.Title := 'Old edit';
    Lib.UpdateRecord(T);
    Old := ReadFileBytes(FDir + 'library.jnl');
    Lib.SaveDatabase;
    T.Title := 'New edit';
    Lib.UpdateRecord(T);
    Lib.SaveDatabase;
  finally
    Lib.Free;
  end;
  WriteFileBytes(FDir + 'library.jnl', Old);
  AssertEquals('The newer snapshot wins', 'New edit', TitleAfterReload(TRACK1_PATH));
end;

procedure TTestLibraryStore.ATornJournalRecordIsIgnored;
var
  Lib: TLibraryManager;
  T: TTrackInfo;
  J: TBytes;
  N: Integer;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK1_PATH, T));
    T.Title := 'First edit';
    Lib.UpdateRecord(T);
    T.Title := 'Second edit';
    Lib.UpdateRecord(T);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
  { the second record cut in half, as by a crash during the write }
  J := ReadFileBytes(FDir + 'library.jnl');
  N := Length(J);
  SetLength(J, N - 20);
  WriteFileBytes(FDir + 'library.jnl', J);
  AssertEquals('Up to the last whole record', 'First edit', TitleAfterReload(TRACK1_PATH));

  { a new record after the torn one is read (the torn one was cut off) }
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK1_PATH, T));
    T.Title := 'Third edit';
    Lib.UpdateRecord(T);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
  AssertEquals('Appended after the last good record', 'Third edit', TitleAfterReload(TRACK1_PATH));
end;

procedure TTestLibraryStore.ADamagedSnapshotIsKeptAsABackup;
var
  Lib: TLibraryManager;
  B: TBytes;
  SR: TSearchRec;
  Backups: Integer;
begin
  B := ReadFileBytes(FDbFile);
  B[Length(B) div 2] := B[Length(B) div 2] xor $FF;
  WriteFileBytes(FDbFile, B);
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertEquals('Nothing loaded from a damaged file', 0, Lib.GetTrackCount);
  finally
    Lib.Free;
  end;
  Backups := 0;
  if FindFirst(FDir + 'library.adb.*.bak', faAnyFile, SR) = 0 then
  begin
    repeat
      Inc(Backups);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  AssertEquals('The damaged file kept as a backup', 1, Backups);
end;

function CountFiles(const AMask: string): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(AMask, faAnyFile, SR) = 0 then
  begin
    repeat
      Inc(Result);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
end;

{ A damaged file that stays (nothing is saved over it) is copied once, not
  again at every start }
procedure TTestLibraryStore.ADamagedSnapshotGetsOneBackupNotOnePerStart;
var
  Lib: TLibraryManager;
  B: TBytes;
  Round: Integer;
begin
  B := ReadFileBytes(FDbFile);
  B[Length(B) div 2] := B[Length(B) div 2] xor $FF;
  WriteFileBytes(FDbFile, B);
  for Round := 1 to 2 do
  begin
    Lib := TLibraryManager.Create(FDbFile);
    try
      Lib.LoadDatabase;
      AssertEquals('Nothing loaded from a damaged file', 0, Lib.GetTrackCount);
    finally
      Lib.Free;
    end;
    Sleep(1100);                     // the copies are named by the second
  end;
  AssertEquals('One copy of the one damaged file', 1, CountFiles(FDir + 'library.adb.*.bak'));
end;

{ Another program has the library file open for writing while it is loaded.
  That is no damaged file: nothing is saved over it, and after the other
  program has let go the tracks are all there }
procedure TTestLibraryStore.ALibraryFileInUseAtTheStartIsNotReplaced;
var
  Lib: TLibraryManager;
  Hold: TFileStream;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Hold := TFileStream.Create(FDbFile, fmOpenReadWrite or fmShareDenyWrite);
    try
      Lib.LoadDatabase;
    finally
      Hold.Free;
    end;
    AssertEquals('Nothing could be read', 0, Lib.GetTrackCount);
    AssertTrue('The library says that its file is in use', Lib.DatabaseInUse);
    Lib.AddScanFolder('E:\Somewhere else');
    Lib.IsDirty := True;
    Lib.SaveDatabase;
  finally
    Lib.Free;
  end;
  AssertEquals('No copy of a file that is not damaged', 0, CountFiles(FDir + 'library.adb.*.bak'));
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertEquals('The tracks are still in the file', 2, Lib.GetTrackCount);
    AssertFalse('Read: not in use', Lib.DatabaseInUse);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
end;

{ Another program holds the library file when it is to be replaced. The
  library says that the save failed and why, stays unsaved, and writes
  everything once the file is free }
procedure TTestLibraryStore.ALibrarySaveThatFailsIsRememberedWithItsReason;
var
  Lib: TLibraryManager;
  Hold: TFileStream;
  Folders: TStringList;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertFalse('Nothing has failed yet', Lib.SaveFailed);
    Lib.AddScanFolder('E:\Somewhere else');
    Lib.IsDirty := True;
    // open for reading, others may read and write - but not replace the file
    Hold := TFileStream.Create(FDbFile, fmOpenRead or fmShareDenyNone);
    try
      Lib.SaveDatabase;
    finally
      Hold.Free;
    end;
    AssertTrue('Still to be saved', Lib.IsDirty);
    AssertTrue('The library says that its save failed', Lib.SaveFailed);
    AssertTrue('With a reason', Lib.SaveError <> '');
    AssertTrue('The reason is an error: ' + Lib.SaveError,
      Pos(SysErrorMessage(0), Lib.SaveError) = 0);
    Lib.SaveDatabase;
    AssertFalse('Saved', Lib.IsDirty);
    AssertFalse('Nothing waits any more', Lib.SaveFailed);
    AssertEquals('No reason left', '', Lib.SaveError);
  finally
    Lib.Free;
  end;
  Lib := TLibraryManager.Create(FDbFile);
  Folders := TStringList.Create;
  try
    Lib.LoadDatabase;
    Lib.GetScanFolders(Folders);
    AssertTrue('The folder is in the file', Folders.IndexOf('E:\Somewhere else') >= 0);
    AssertEquals('With the tracks', 2, Lib.GetTrackCount);
  finally
    Folders.Free;
    Lib.Free;
  end;
end;

{ The journal of the statistics cannot be written (its name is taken by a
  folder): a rating is then in memory only, and the statistics say so until
  a snapshot holds it }
procedure TTestLibraryStore.AStatsChangeThatCannotBeWrittenIsRemembered;
var
  Stats: TUserStatsManager;
  F: string;
begin
  F := FDir + 'stats.adb';
  AssertTrue(ForceDirectories(FDir + 'stats.jnl'));
  Stats := TUserStatsManager.Create(F);
  try
    Stats.LoadFromFile;
    AssertFalse('Nothing has failed yet', Stats.SaveFailed);
    Stats.SetRating('some key', 4);
    AssertTrue('The change is not on the disk, and the statistics say so', Stats.SaveFailed);
    AssertTrue('With a reason', Stats.SaveError <> '');
    Stats.SaveToFile;
    AssertFalse('The snapshot holds it', Stats.SaveFailed);
    AssertEquals('No reason left', '', Stats.SaveError);
  finally
    Stats.Free;
  end;
  Stats := TUserStatsManager.Create(F);
  try
    Stats.LoadFromFile;
    AssertNotNull('The entry is in the file', Stats.PeekStats('some key'));
    AssertEquals('With its rating', 4, Stats.PeekStats('some key')^.Rating);
  finally
    Stats.Free;
  end;
end;

{ ---- a journal that fails on another thread ---- }

type
  TFlagThread = class(TThread)
  private
    FLib: TLibraryManager;
  protected
    procedure Execute; override;
  public
    Done: Boolean;
    constructor Create(ALib: TLibraryManager);
  end;

constructor TFlagThread.Create(ALib: TLibraryManager);
begin
  FLib := ALib;
  inherited Create(False);
end;

procedure TFlagThread.Execute;
begin
  Done := FLib.SetReplayGainFlag(TRACK1_PATH, True, 1600000123, 987654321);
end;

procedure TTestLibraryStore.LogChanged(Sender: TObject);
begin
  if GetCurrentThreadId <> MainThreadID then Inc(FLogChangesElsewhere);
end;

{ The tag writer thread sets a ReplayGain flag while the library's journal
  cannot be written (its name is taken by a folder). The line about it gets
  into the log, but the log's lists and its listener - the Log window - are
  only touched by the main thread }
procedure TTestLibraryStore.AJournalThatFailsOnAnotherThreadLogsOnTheMainThread;
var
  Lib: TLibraryManager;
  W: TFlagThread;
  Old: TNotifyEvent;
  I, Found, Before: Integer;
begin
  SysUtils.DeleteFile(FDir + 'library.jnl');
  AssertTrue(ForceDirectories(FDir + 'library.jnl'));
  FLogChangesElsewhere := 0;
  Old := AppLog.OnChanged;
  Before := AppLog.Lines.Count;
  AppLog.OnChanged := @LogChanged;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    W := TFlagThread.Create(Lib);
    try
      W.WaitFor;
      AssertTrue('The flag was set', W.Done);
    finally
      W.Free;
    end;
    AssertTrue('The journal did not take the record', Lib.SaveFailed);
    AssertEquals('The log told its listener on the other thread', 0, FLogChangesElsewhere);
    Found := 0;
    for I := Before to AppLog.Lines.Count - 1 do
      if (LogLineLevel(AppLog.Lines[I]) = 2) and
         (Pos('could not be written to the journal', AppLog.Lines[I]) > 0) then Inc(Found);
    AssertEquals('The line is in the log once the main thread looks', 1, Found);
  finally
    AppLog.OnChanged := Old;
    Lib.IsDirty := False;
    Lib.Free;
    CheckSynchronize(0);
  end;
end;

{ The journal cannot be opened at the start. Its records are read as soon as
  the next change is written - no edit is lost and no file is left aside }
procedure TTestLibraryStore.ALibraryJournalInUseAtTheStartIsReadBeforeTheFirstWrite;
var
  Lib: TLibraryManager;
  Hold: TFileStream;
  T: TTrackInfo;
begin
  Lib := TLibraryManager.Create(FDbFile);
  try
    Lib.LoadDatabase;
    AssertTrue('Found', Lib.TryGetTrack(TRACK1_PATH, T));
    T.Title := 'Edit of yesterday';
    Lib.UpdateRecord(T);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
  Lib := TLibraryManager.Create(FDbFile);
  try
    Hold := TFileStream.Create(FDir + 'library.jnl', fmOpenRead or fmShareExclusive);
    try
      Lib.LoadDatabase;
    finally
      Hold.Free;
    end;
    AssertTrue('Found', Lib.TryGetTrack(TRACK2_PATH, T));
    T.Title := 'Edit of today';
    Lib.UpdateRecord(T);
    AssertTrue('Track 1 found', Lib.TryGetTrack(TRACK1_PATH, T));
    AssertEquals('The journal was read before the change was written', 'Edit of yesterday', T.Title);
    Lib.IsDirty := False;
  finally
    Lib.Free;
  end;
  AssertEquals('Yesterday''s edit', 'Edit of yesterday', TitleAfterReload(TRACK1_PATH));
  AssertEquals('Today''s edit', 'Edit of today', TitleAfterReload(TRACK2_PATH));
  AssertEquals('Nothing left aside', 0, CountFiles(FDir + 'library.jnl.unread*'));
end;

{ The statistics file is held by another program at the start: neither it nor
  its journal is touched by what is played meanwhile }
procedure TTestLibraryStore.AStatsFileHeldAtTheStartKeepsItsJournal;
var
  S: TUserStatsManager;
  Hold: TFileStream;
  P: PUserTrackStats;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.SetRating('a::b::c', 3);
    S.SaveToFile;
    S.SetRating('d::e::f', 5);       // in the journal only
    S.IsDirty := False;
  finally
    S.Free;
  end;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    Hold := TFileStream.Create(FDir + 'stats.adb', fmOpenRead or fmShareExclusive);
    try
      S.LoadFromFile;
    finally
      Hold.Free;
    end;
    S.LogPlay('g::h::i');
  finally
    S.Free;
  end;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    P := S.PeekStats('a::b::c');
    AssertNotNull('The entry of the snapshot', P);
    AssertEquals('Its rating', 3, P^.Rating);
    P := S.PeekStats('d::e::f');
    AssertNotNull('The entry of the journal', P);
    AssertEquals('Its rating', 5, P^.Rating);
    S.IsDirty := False;
  finally
    S.Free;
  end;
end;

{ The same with a program that has the file open for writing and lets others
  read: the good file is not replaced by the few entries of this session }
procedure TTestLibraryStore.AStatsFileHeldByAWriterIsNotReplaced;
var
  S: TUserStatsManager;
  Hold: TFileStream;
  P: PUserTrackStats;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.SetRating('a::b::c', 3);
    S.SaveToFile;
  finally
    S.Free;
  end;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    Hold := TFileStream.Create(FDir + 'stats.adb', fmOpenReadWrite or fmShareDenyWrite);
    try
      S.LoadFromFile;
    finally
      Hold.Free;
    end;
    AssertTrue('The statistics say that their file is in use', S.FileInUse);
    S.LogPlay('g::h::i');
  finally
    S.Free;                          // saves what it has, as at the exit
  end;
  AssertEquals('No copy of a file that is not damaged', 0, CountFiles(FDir + 'stats.adb.*.bak'));
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    P := S.PeekStats('a::b::c');
    AssertNotNull('The entry of the snapshot', P);
    AssertEquals('Its rating', 3, P^.Rating);
    AssertFalse('Read: not in use', S.FileInUse);
    S.IsDirty := False;
  finally
    S.Free;
  end;
end;

{ A damaged statistics snapshot: its journal holds what was played and rated
  since - it is kept aside with the snapshot before the next play empties it }
procedure TTestLibraryStore.ADamagedStatsFileKeepsItsJournalAside;
var
  S: TUserStatsManager;
  B: TBytes;
  SR: TSearchRec;
  Backups: Integer;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.SetRating('a::b::c', 3);
    S.SaveToFile;
    S.SetRating('d::e::f', 5);       // in the journal only
    S.IsDirty := False;
  finally
    S.Free;
  end;
  B := ReadFileBytes(FDir + 'stats.adb');
  B[Length(B) div 2] := B[Length(B) div 2] xor $FF;
  WriteFileBytes(FDir + 'stats.adb', B);
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.LogPlay('g::h::i');            // the next play appends to the journal
    S.IsDirty := False;
  finally
    S.Free;
  end;
  Backups := 0;
  if FindFirst(FDir + 'stats.jnl.*.bak', faAnyFile, SR) = 0 then
  begin
    repeat
      Inc(Backups);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  AssertEquals('The journal kept aside with the damaged snapshot', 1, Backups);
end;

procedure TTestLibraryStore.StatsSurviveWithoutASave;
var
  S: TUserStatsManager;
  P: PUserTrackStats;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.SetRating('miles davis::kind of blue::so what', 4);
    S.LogPlay('miles davis::kind of blue::so what');
    S.LogPlay('miles davis::kind of blue::so what');
    S.SetFavorite('dvorak::symphonie nr. 9::largo', True);
    S.IsDirty := False;            // a crash: no snapshot
  finally
    S.Free;
  end;
  AssertFalse('No snapshot written', FileExists(FDir + 'stats.adb'));
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    P := S.PeekStats('miles davis::kind of blue::so what');
    AssertNotNull('Entry from the journal', P);
    AssertEquals('Rating', 4, P^.Rating);
    AssertEquals('Plays', 2, P^.PlayCount);
    AssertTrue('Last played set', P^.LastPlayed > 0);
    P := S.PeekStats('dvorak::symphonie nr. 9::largo');
    AssertNotNull('Favorite from the journal', P);
    AssertTrue('Favorite', P^.IsFavorite);
    AssertEquals('A favorite has 5 stars', 5, P^.Rating);
  finally
    S.Free;
  end;
  AssertTrue('Merged into a snapshot on exit', FileExists(FDir + 'stats.adb'));
end;

{ ---- a track with two statistics keys ---- }

const
  COMP_PATH     = 'D:\Music\Jazz Hour\0%d.flac';
  COMP_PRIMARY  = 'various artists::jazz hour::sinnerman';
  COMP_FALLBACK = 'nina simone::jazz hour::sinnerman';

// A library with the five tracks of a compilation: track 1 is "Sinnerman" by
// Nina Simone, the album artist of all is Various Artists
function CompilationLibrary(const ADir: string): TLibraryManager;
const
  TITLES: array[1..5] of string = ('Sinnerman', 'Two', 'Three', 'Four', 'Five');
var
  SL: TStringList;
  I: Integer;
begin
  Result := TLibraryManager.Create(ADir + 'compilation.adb');
  SL := TStringList.Create;
  try
    SL.Add('?FOLDER?D:\Music');
    for I := 1 to 5 do
      SL.Add(TrackLine([Format(COMP_PATH, [I]), 'D:\Music\Jazz Hour', TITLES[I], 'Nina Simone',
        'Jazz Hour', 'Jazz', IntToStr(I), '1500000000', '03:00', 'Various Artists', '1', '2000',
        '2000', '44100', '16', '1700000000', 'False', '1000', '', '', '']));
    SL.SaveToFile(ADir + 'compilation.txt', TEncoding.UTF8);
    if ImportTextDatabase(Result, ADir + 'compilation.txt') <> 5 then
      raise Exception.Create('The compilation could not be imported');
    Result.IsDirty := False;
  finally
    SL.Free;
  end;
end;

// Statistics kept under the fallback key (given while the files had no album
// artist tag) go on counting when the track is played
procedure TTestLibraryStore.APlayKeepsWhatTheFallbackKeyHolds;
var
  Stats: TUserStatsManager;
  Lib: TLibraryManager;
  P: PUserTrackStats;
  Primary, Fallback: string;
  I: Integer;
begin
  Stats := TUserStatsManager.Create(FDir + 'stats.adb');
  UserStatsManager := Stats;
  Lib := nil;
  try
    Stats.SetRating(COMP_FALLBACK, 4);
    for I := 1 to 10 do
      Stats.LogPlay(COMP_FALLBACK);
    Lib := CompilationLibrary(FDir);
    AssertTrue('The track has its keys', Lib.TrackStatsKeys(Format(COMP_PATH, [1]), Primary, Fallback));
    AssertEquals('Primary key', COMP_PRIMARY, Primary);
    AssertEquals('Fallback key', COMP_FALLBACK, Fallback);
    P := Stats.PeekStatsOf(Primary, Fallback);
    AssertNotNull('Found through the fallback key', P);
    AssertEquals('Rating before', 4, P^.Rating);

    Stats.LogPlayOf(Primary, Fallback);
    P := Stats.PeekStatsOf(Primary, Fallback);
    AssertNotNull('Found after the play', P);
    AssertEquals('The rating is still there', 4, P^.Rating);
    AssertEquals('The play counts on', 11, P^.PlayCount);

    Stats.SetRatingOf(Primary, Fallback, 3);
    P := Stats.PeekStatsOf(Primary, Fallback);
    AssertEquals('A new rating', 3, P^.Rating);
    AssertEquals('The plays stay', 11, P^.PlayCount);
  finally
    Lib.Free;
    UserStatsManager := nil;
    Stats.IsDirty := False;
    Stats.Free;
  end;
end;

// The heart of an earlier version left a favourite under both keys. A rating
// set to none must not come back from the fallback key after a restart.
procedure TTestLibraryStore.ARatingSetToNoneStaysSoUnderBothKeys;
var
  S: TUserStatsManager;
  P: PUserTrackStats;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.SetFavorite(COMP_PRIMARY, True);
    S.SetFavorite(COMP_FALLBACK, True);
    S.SetRatingOf(COMP_PRIMARY, COMP_FALLBACK, 0);
    S.SaveToFile;
  finally
    S.Free;
  end;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    P := S.PeekStatsOf(COMP_PRIMARY, COMP_FALLBACK);
    if P <> nil then
    begin
      AssertEquals('No rating after the restart', 0, P^.Rating);
      AssertFalse('No favourite after the restart', P^.IsFavorite);
    end;
  finally
    S.Free;
  end;
end;

// Heart on: 5 stars for the playing track and for the tracks without a
// rating; a rating of 1 to 4 stars stays. Heart off takes back the 5 stars.
procedure TTestLibraryStore.TheHeartKeepsRatingsOfOneToFourStars;
var
  Stats: TUserStatsManager;
  Lib: TLibraryManager;

  function RatingOf(ATrack: Integer): Integer;
  var
    Primary, Fallback: string;
    P: PUserTrackStats;
  begin
    Result := 0;
    AssertTrue('Keys', Lib.TrackStatsKeys(Format(COMP_PATH, [ATrack]), Primary, Fallback));
    P := Stats.PeekStatsOf(Primary, Fallback);
    if P <> nil then
    begin
      Result := P^.Rating;
      AssertEquals('Favourite = 5 stars (track ' + IntToStr(ATrack) + ')', Result >= 5, P^.IsFavorite);
    end;
  end;

  procedure Rate(ATrack, ARating: Integer);
  var
    Primary, Fallback: string;
  begin
    AssertTrue('Keys', Lib.TrackStatsKeys(Format(COMP_PATH, [ATrack]), Primary, Fallback));
    Stats.SetRatingOf(Primary, Fallback, ARating);
  end;

begin
  Stats := TUserStatsManager.Create(FDir + 'stats.adb');
  UserStatsManager := Stats;
  Lib := nil;
  try
    Lib := CompilationLibrary(FDir);
    Rate(2, 2);
    Rate(3, 3);
    Rate(4, 4);

    AssertTrue('Heart on', Lib.ToggleAlbumFavorite('Various Artists', 'Jazz Hour', 'Sinnerman'));
    AssertEquals('The playing track', 5, RatingOf(1));
    AssertEquals('2 stars stay', 2, RatingOf(2));
    AssertEquals('3 stars stay', 3, RatingOf(3));
    AssertEquals('4 stars stay', 4, RatingOf(4));
    AssertEquals('A track without a rating', 5, RatingOf(5));

    AssertFalse('Heart off', Lib.ToggleAlbumFavorite('Various Artists', 'Jazz Hour', 'Sinnerman'));
    AssertEquals('The playing track again', 0, RatingOf(1));
    AssertEquals('2 stars still', 2, RatingOf(2));
    AssertEquals('3 stars still', 3, RatingOf(3));
    AssertEquals('4 stars still', 4, RatingOf(4));
    AssertEquals('The unrated track again', 0, RatingOf(5));

    // a playing track with a rating of its own takes the heart's 5 stars
    Rate(1, 3);
    AssertTrue('Heart on again', Lib.ToggleAlbumFavorite('Various Artists', 'Jazz Hour', 'Sinnerman'));
    AssertEquals('The playing track takes 5 stars', 5, RatingOf(1));
  finally
    Lib.Free;
    UserStatsManager := nil;
    Stats.IsDirty := False;
    Stats.Free;
  end;
end;

// An entry without activity under the old primary key does not hide what the
// old fallback key holds
procedure TTestLibraryStore.AMoveOfTheStatisticsLooksPastAnEmptyEntry;
var
  S: TUserStatsManager;
  P: PUserTrackStats;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.SetRating('old::album::title', 0);          // an entry, nothing in it
    S.SetRating('old artist::album::title', 4);
    S.MigrateStats('old::album::title', 'old artist::album::title', 'new::album::title');
    P := S.PeekStats('new::album::title');
    AssertNotNull('Moved from the fallback key', P);
    AssertEquals('Its rating', 4, P^.Rating);
    S.IsDirty := False;
  finally
    S.Free;
  end;
end;

type
  TPlayingTrack = class
    Stats: TUserStatsManager;
    procedure Count;
  end;

procedure TPlayingTrack.Count;
begin
  Stats.LogPlay('a::b::c');
end;

// Windows ends the session while a track plays: its play is counted before
// the statistics are saved, and the process may be ended right after
procedure TTestLibraryStore.TheSessionEndCountsThePlayingTrack;
var
  S: TUserStatsManager;
  Playing: TPlayingTrack;
  P: PUserTrackStats;
begin
  Playing := TPlayingTrack.Create;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    Playing.Stats := S;
    SaveAtSessionEnd(@Playing.Count, nil, S);
    AssertFalse('Nothing is left to save', S.IsDirty);
  finally
    S.Free;
    Playing.Free;
  end;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    P := S.PeekStats('a::b::c');
    AssertNotNull('The play is in the file', P);
    AssertEquals('One play', 1, P^.PlayCount);
  finally
    S.Free;
  end;
end;

procedure TTestLibraryStore.StatsSnapshotKeepsEveryValue;
var
  S: TUserStatsManager;
  P: PUserTrackStats;
begin
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    S.SetRating('a::b::c', 3);
    S.LogPlay('a::b::c');
    S.SetRating('only::viewed::once', 0);   // no activity: not stored
    S.SaveToFile;
    AssertFalse('Clean after the save', S.IsDirty);
  finally
    S.Free;
  end;
  S := TUserStatsManager.Create(FDir + 'stats.adb');
  try
    S.LoadFromFile;
    AssertFalse('Nothing to merge', S.IsDirty);
    P := S.PeekStats('a::b::c');
    AssertNotNull('Entry', P);
    AssertEquals('Rating', 3, P^.Rating);
    AssertEquals('Plays', 1, P^.PlayCount);
    AssertNull('An entry without activity is not stored', S.PeekStats('only::viewed::once'));
  finally
    S.Free;
  end;
end;

procedure TTestLibraryStore.ReaderRefusesShortData;
var
  W: TDbWriter;
  R: TDbReader;
  B: TBytes;
  Failed: Boolean;
begin
  W := TDbWriter.Create;
  try
    W.Str('Dvořák');
    W.I64(-5);
    W.U32(7);
    B := W.Bytes;
  finally
    W.Free;
  end;
  R := TDbReader.Create(B);
  try
    AssertEquals('Text', 'Dvořák', R.Str);
    AssertEquals('Int64', -5, R.I64);
    AssertEquals('UInt32', 7, R.U32);
    AssertTrue('At the end', R.AtEnd);
  finally
    R.Free;
  end;
  SetLength(B, Length(B) - 2);
  R := TDbReader.Create(B);
  try
    R.Str;
    R.I64;
    Failed := False;
    try
      R.U32;
    except
      on EDbFormat do Failed := True;
    end;
    AssertTrue('A value past the end is refused', Failed);
  finally
    R.Free;
  end;
  { a length larger than the data }
  B := nil;
  SetLength(B, 4);
  B[0] := $FF;
  B[1] := $FF;
  R := TDbReader.Create(B);
  try
    Failed := False;
    try
      R.Str;
    except
      on EDbFormat do Failed := True;
    end;
    AssertTrue('A text longer than the data is refused', Failed);
  finally
    R.Free;
  end;
end;

initialization
  RegisterTest(TTestLibraryDatabase);
  RegisterTest(TTestLibraryAccess);
  RegisterTest(TTestLibraryStore);

end.
