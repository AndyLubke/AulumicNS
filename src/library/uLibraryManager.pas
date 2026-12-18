unit uLibraryManager;

{$mode ObjFPC}{$H+}

// =============================================================================
// AulumicNS - uLibraryManager
// Copyright (C) 2026 Andy
// Licensed under the GNU General Public License, version 3 (see LICENSE).
//
// The backend data layer. Manages the in-memory track dictionary, coordinates
// the background TLibraryScannerThread, and handles committing the physical
// database to disk.
//
// The track record and sort functions are in uLibraryTypes, the
// auto-playlist filter in uLibraryQuery and the scanner thread in
// uLibraryScanner.
//
// Stored in the format of uDbStore: a snapshot (library.adb: string pool, library
// folders, virtual folders, tracks) and a journal (library.jnl) of the
// records changed since (UpdateRecord, the ReplayGain flags). SaveDatabase
// writes a new snapshot and starts a new journal, all under the library lock.
// =============================================================================

interface

uses
  Classes, SysUtils, SyncObjs, StrUtils,
  Dialogs, DateUtils, uTagParser, uUserStatsManager, AuDialogs, uDbStore,
  // TTrackInfo, the scan events and the sort / compare
  // functions are in uLibraryTypes; the scanner thread in uLibraryScanner
  uLibraryTypes, uLibraryScanner;

const
  { the kind of the snapshot file, as its first bytes say (also for a backup's check) }
  LIBRARY_SNAPSHOT_MAGIC = 'AUNSLIBR';

type
  { TLibraryManager }

  TLibraryManager = class
  private
    FTracks            : TList;
    FTrackDict         : TStringList;
    FOnDatabaseChanged : TNotifyEvent;
    FScanFolders       : TStringList;
    FDatabaseFile      : string;

    // The names of the Artists / Genres / Albums nodes (ValidateCaches):
    // only the names, no counts or album lists
    FArtistSummaryCache : TStringList;
    FGenreSummaryCache  : TStringList;
    FComposerSummaryCache: TStringList;
    FAlbumSummaryCache  : TStringList;
    FCachesValid        : boolean;

    // Virtual folders (.aullink files) of the library: link file -> TStringList
    // of target folders (owned). Filled by the scan, stored in the snapshot
    // (library.adb), so the tree never has to read the link files.
    FLinks                  : TStringList;
    // Links created, edited or deleted while a scan was running: their
    // current state wins over the scan result
    FLinksChangedDuringScan : TStringList;
    // Folder tree of the library, built from the tracks' folders: folder ->
    // TStringList of the names of its subfolders and virtual folders (owned).
    // Only folders with music (somewhere below them) are in it.
    FFolderIndex            : TStringList;
    FFolderIndexValid       : Boolean;

    // Which tracks belong to a folder, an artist, a genre and an album:
    // per name (lower case) the indices into FTracks. The tree asks these
    // questions once per node; without the lists every answer is a pass over
    // the whole library. Built at the first question after a change (it
    // goes with the other caches) and only a short list of candidates: each
    // one is tested again with the condition of the question itself.
    FTrackIndexValid        : Boolean;
    FTrackIndexCount        : Integer;
    FIdxFolder, FIdxArtist, FIdxGenre, FIdxAlbum, FIdxComposer: TStringList;
    // Library folders that could not be reached during the last scan
    FUnavailableRoots       : TStringList;

    FScannerThread    : TLibraryScannerThread;
    // Holds the completed scanner thread for deferred destruction
    // outside its own OnTerminate (Synchronize) handler
    FFinishedScanner  : TLibraryScannerThread;
    // A scanner that had not ended when StopScan's wait was over (blocked by
    // a drive that does not answer). It still uses the lock and the records,
    // so they stay until it has ended; see ScannerLeftBehind and Destroy.
    FAsideScanner     : TLibraryScannerThread;
    FScanStopWaitMs   : Cardinal;
    // Against a deadlock: the scanner whose OnTerminate (Synchronize) is
    // currently executing. CleanupFinishedScanner must never WaitFor this thread,
    // because it cannot exit until HandleScannerFinished returns.
    FTerminatingScanner : TLibraryScannerThread;
    FIsScanning       : boolean;

    FPendingScanRequested   : boolean;
    FPendingScanFullRebuild : boolean;
    // The running scan reads every file again (a rebuild)
    FScanIsFull             : boolean;
    // Every track's work is known: the library was read from its files by a
    // program that knows the Work field (see the snapshot's works block)
    FWorksKnown             : boolean;
    // Set by BeginShutdown; StartScan does nothing from then on
    FShuttingDown           : boolean;

    // Paths whose record was updated (tag editor) while a scan
    // was running. The scanner may already have copied the old record, so these
    // records are carried over into the new track list when the scan finishes.
    FUpdatedDuringScan      : TStringList;

    FIsDirty            : boolean;
    // Prevents overwriting a valid database file if LoadDatabase failed
    FDatabaseLoadFailed : boolean;
    // The database file is there and could not be opened (another program
    // holds it): nothing is written, neither the file nor its journal
    FDatabaseInUse      : boolean;
    // The last snapshot could not be written, why, and the tick before which
    // the size of the journal starts no new one
    FSnapshotFailed     : boolean;
    FSnapshotError      : string;
    FSnapshotRetryAt    : QWord;
    // True when the last scan skipped a library folder that was
    // not reachable (at the start or during the scan); read in OnScanDone
    FLastScanHadUnavailableRoots : boolean;

    FOnScanProgress : TScanProgressEvent;
    FOnScanDone     : TScanDoneEvent;

    // Phase timing of the last LoadDatabase (milliseconds), for the log line
    FLoadReadMs, FLoadParseMs, FLoadDictMs : QWord;

    // The journal of the records changed since the snapshot
    // of generation FGeneration
    FJournal    : TDbJournal;
    FGeneration : QWord;

    FStartTick : QWord;
    FChangeCount: Integer;       // ChangeCount

    // Appends the record (under the lock); a new snapshot when
    // the journal has grown
    procedure JournalTrack(Track: PTrackInfo);
    function  BuildSnapshotBody: TBytes;
    procedure ReadSnapshotBody(const ABody: TBytes);
    function  ApplyJournal(AAtStart: Boolean = True): Integer;
    function  ReadUnreadJournal: Boolean;
    procedure ClearCaches;
    procedure ValidateCaches;
    procedure ClearFolderIndex;
    procedure ClearTrackIndex;
    procedure ValidateTrackIndex;
    function  TrackCandidates(AIndex: TStringList; const AName: string): TFPList;
    procedure ValidateFolderIndex;
    function  MergeScannedLinks(AScanner: TLibraryScannerThread): Boolean;
    procedure HandleScannerFinished(Sender: TObject);
    procedure CleanupFinishedScanner(Data: PtrInt);
    procedure RebuildTrackDictionary;
    procedure ExecuteAsyncSave(Data: PtrInt);
    // The scanner's progress (main thread); passes it on to
    // OnScanProgress as it is at the moment of the call
    procedure DoScanProgress(const ScanMsg, CurrentFolder: string;
      TrackCount, TotalTracks: Integer);
    // The library's own
    // record of APath (nil = not in the library). Only valid while
    // FCriticalSection is held: a finished scan disposes all records. Other
    // units use TryGetTrack / ContainsTrack (copies / a yes-no answer).
    function  FindTrack(const APath: string): PTrackInfo;

  private
    // Guards FTracks, FTrackDict and the records. Other units use the
    // thread-safe methods below (TryGetTrack, SnapshotTracks,
    // SetReplayGainFlag, ...); TLibraryScannerThread (uLibraryScanner)
    // is handed it when it is created.
    FCriticalSection: TCriticalSection;

  public
    constructor Create(const ADbFile: string);
    destructor Destroy; override;

    // Track lists are copies. The GetTracks... methods,
    // GetAllTracks and SearchLibrary fill a TTrackList (uLibraryTypes) with
    // copies of the library's records; TryGetTrack and SnapshotTracks return
    // copies as well. The library's own records are never handed out: a
    // finished scan disposes all of them, so a pointer kept across anything
    // that processes messages would point to freed memory. The copies stay valid
    // as long as the caller keeps them and need no lock.

    // Number of tracks in the library
    function  GetTrackCount: Integer;
    // Copies of all tracks, in library order
    procedure GetAllTracks(ATracks: TTrackList);

    procedure LoadDatabase;
    procedure SaveDatabase;
    // Replaces the whole library - the records (completed as
    // after a scan: search fields, fingerprints), the library folders and the
    // virtual folders (ALinks: the link files, Objects = a TStrings of each
    // one's target folders or nil) - and marks it changed. For tools and
    // tests that need a library with known content. Returns the number of
    // tracks, -1 while a scan runs (the library is unchanged).
    function  ReplaceContent(const ATracks: TTrackInfoArray; AFolders, ALinks: TStrings): Integer;

    procedure SetScanFolders(Folders: TStrings);
    procedure GetScanFolders(ResultList: TStrings);
    function  HasScanFolders: Boolean;

    procedure AddScanFolder(const AFolder: string);

    procedure StartScan(FullRebuild: boolean = False);
    procedure StopScan;
    // True while a scanner that StopScan gave up waiting for is still running
    function  ScannerLeftBehind: Boolean;
    // How long StopScan waits for the scanner (SCAN_STOP_WAIT_MS)
    property  ScanStopWaitMs: Cardinal read FScanStopWaitMs write FScanStopWaitMs;
    // AulumicNS is closing: no new scan may start any more (e.g. a
    // queued scan dispatched while the teardown waits for a worker thread)
    procedure BeginShutdown;
    function  IsScanning: boolean;
    procedure ProcessPendingScans;

    // Tracks directly in FolderDir (copies, library order)
    procedure GetTracksInFolder(const FolderDir: string; ATracks: TTrackList);

    // Names of the subfolders (with music) and virtual folders (.aullink file
    // names) of a library folder, from the library itself (no disk access)
    procedure GetSubFolders(const FolderDir: string; ResultList: TStrings);
    // Target folders of a virtual folder. From the library when the link is
    // known (no disk access; AOnlyWithMusic leaves out targets without
    // music), otherwise read from the .aullink file. False = not in the library.
    function  GetVirtualLinkTargets(const ALinkPath: string; ATargets: TStringList;
      AOnlyWithMusic: Boolean = False): Boolean;
    // Reads a .aullink file again after it was created / edited / deleted in
    // AulumicNS (a deleted file is removed from the library)
    procedure RefreshVirtualLink(const ALinkPath: string);
    // The virtual folders (.aullink files) in AFolder and its sub folders,
    // from the library (no disk access)
    procedure GetVirtualLinksUnder(const AFolder: string; ALinks: TStrings);
    // The tracks of a folder and its sub folders (APath may also be the
    // .aullink file of a virtual folder) together with those the virtual
    // folders in them lead to, as the tree shows them there. Each track once;
    // a virtual folder is followed once, so links that point at each other end.
    procedure GetTracksInFolderWithLinks(const APath: string; ATracks: TTrackList);
    // Library folder reachable? Drive letters via GetLogicalDrives (no disk
    // access), network folders from the last scan
    function  IsRootAvailable(const ARoot: string): Boolean;

    procedure GetUniqueArtists(ResultList: TStrings);
    procedure GetUniqueAlbums(ResultList: TStrings);
    // The GetTracksBy... methods: copies, in library order
    procedure GetTracksByArtist(const ArtistName: string; ATracks: TTrackList);
    procedure GetTracksByAlbum(const AlbumName: string; ATracks: TTrackList);

    procedure GetUniqueGenres(ResultList: TStrings);
    procedure GetTracksByGenre(const GenreName: string; ATracks: TTrackList);

    procedure GetAlbumsByArtist(const ArtistName: string; ResultList: TStrings);
    procedure GetAlbumsByGenre(const GenreName: string; ResultList: TStrings);
    procedure GetTracksByArtistAndAlbum(const ArtistName, AlbumName: string;
      ATracks: TTrackList);
    procedure GetTracksByGenreAndAlbum(const GenreName, AlbumName: string;
      ATracks: TTrackList);

    // The Composers group. The composers of the Composer tag (several,
    // separated by ';', are each listed) and LBL_UNKNOWN_COMPOSER for the
    // tracks without one. A composer's albums are named "Artist - Album" as
    // in the Albums group, so recordings of one work by different performers
    // stay apart; such a name goes back into GetTracksByComposerAndAlbum.
    procedure GetUniqueComposers(ResultList: TStrings);
    procedure GetTracksByComposer(const AComposer: string; ATracks: TTrackList);
    procedure GetAlbumsByComposer(const AComposer: string; ResultList: TStrings);
    procedure GetTracksByComposerAndAlbum(const AComposer, AAlbum: string;
      ATracks: TTrackList);
    // The composers of the tracks of a list (those a search found), each
    // once, in the order of the Composers group; tracks without one add none
    procedure GetComposersOfTracks(ATracks: TTrackList; ResultList: TStrings);

    // True when APath is in the library
    function ContainsTrack(const APath: string): Boolean;
    // Tracks matching an auto-playlist query (copies). ASort = False skips the
    // default sort (the caller sorts the copies itself, e.g. with
    // CompareTrackInfo for the library order).
    procedure GetTracksByQuery(const Query: string; ATracks: TTrackList; ASort: Boolean = True);
    // Log text with the track count and phase timing of the last LoadDatabase
    function GetLoadSummary: string;

    procedure UpdateRecord(const UpdatedData: TTrackInfo);

    // Thread-safe access for other units (any thread). The lock is
    // taken inside; results are copies, so they stay valid after a scan.
    // A copy of the track with this path; False (and an empty record) when it
    // is not in the library
    function  TryGetTrack(const APath: string; out ATrack: TTrackInfo): Boolean;
    // Counts the changes of the records (every one goes through ClearCaches);
    // read on the main thread to know that lists made from the library are old
    property  ChangeCount: Integer read FChangeCount;
    // Copies of all tracks, in library order (for searches over the library)
    function  SnapshotTracks: TTrackInfoArray;
    // True when at least one of AFiles is in the library without ReplayGain;
    // files that are not in the library are not counted
    function  AnyTrackMissingReplayGain(AFiles: TStrings): Boolean;
    // Sets HasReplayGain of the track APath; with AFileTime > 0 also its date
    // and size (after AulumicNS saved the file). Marks the library changed when
    // anything changed. False when the track is not in the library.
    function  SetReplayGainFlag(const APath: string; AHasReplayGain: Boolean;
      AFileTime: Int64 = 0; AFileSize: Int64 = 0): Boolean;
    // SetReplayGainFlag for each of AFiles; returns the number of tracks changed
    function  SetReplayGainFlags(AFiles: TStrings; AHasReplayGain: Boolean): Integer;
    // Clears HasReplayGain of every track whose album is in AAlbums (AAlbums.
    // IndexOf); returns the number of tracks changed
    function  ClearReplayGainForAlbums(AAlbums: TStrings): Integer;

    function ToggleAlbumFavorite(const AAlbumArtist, AAlbum, ATitle: string): Boolean;
    // The two statistics keys of a library track (AFallback '' when the
    // artist gives no other key). False when the track is not in the library.
    function TrackStatsKeys(const APath: string; out APrimary, AFallback: string): Boolean;

    property OnDatabaseChanged: TNotifyEvent read FOnDatabaseChanged write FOnDatabaseChanged;

    // MatchTracks: copies, in library order
    procedure SearchLibrary(const Query: string;
      MatchArtists, MatchAlbums, MatchGenres, MatchFolders: TStrings; MatchTracks: TTrackList);
    // Every track of the albums that the tracks of ATracks belong to (copies,
    // library order): an album is what AlbumKeyOf says. One walk over the
    // library, however many albums there are.
    procedure GetAlbumsOfTracks(ATracks, AResult: TTrackList);

    procedure QueueOrStartScan(FullRebuild: boolean = False; SilentQueue: boolean = False);
    procedure TryDispatchPendingQueue;

    property OnScanProgress: TScanProgressEvent
      read FOnScanProgress write FOnScanProgress;
    property OnScanDone: TScanDoneEvent read FOnScanDone write FOnScanDone;
    // The library was written by a version without the Work field (or a
    // rebuild since then did not reach every folder): the works of its
    // tracks are not known until it is rebuilt. Never for an empty library.
    function NeedsRebuildForWorks: Boolean;
    property IsDirty: Boolean read FIsDirty write FIsDirty;
    // The database file could not be opened by LoadDatabase because another
    // program holds it. The library is empty and saves nothing until
    // LoadDatabase has read the file.
    property DatabaseInUse: Boolean read FDatabaseInUse;
    property DatabaseFile: string read FDatabaseFile;
    // Something is not on the disk as it should be: the last snapshot could
    // not be written (what is not journaled - the folders, a scan's result -
    // is then in memory only), or a change since the last snapshot could not
    // be journaled. Over with the next snapshot that is written. A library
    // that writes nothing because its file was in use at the start
    // (DatabaseInUse) has not failed.
    function SaveFailed: Boolean;
    // Why, as the system said it ('' when nothing has failed)
    function SaveError: string;
    property LastScanHadUnavailableRoots: Boolean read FLastScanHadUnavailableRoots;

    // Tracks in FolderDir and all folders below it (copies, library order)
    procedure GetTracksInFolderRecursive(const FolderDir: string; ATracks: TTrackList);
    procedure GetDistinctAlbumBuckets(out AlbumBuckets: TList; out TotalMissingGain: Integer);
  end;

// What makes tracks one album for the album tiles: album artist and album;
// without an album artist the folder too (two albums of one name stay apart);
// without an album tag the folder alone. Letters count without their case.
function AlbumKeyOf(const ATrack: TTrackInfo): string;

type
  TSessionEndStep = procedure of object;

{ The last saves when Windows ends the session: after this the process may be
  ended at any moment. ACountPlay counts the track that is playing. }
procedure SaveAtSessionEnd(ACountPlay: TSessionEndStep; ALibrary: TLibraryManager;
  AStats: TUserStatsManager);

{ The album of a track for a ReplayGain scan: its folder, album artist and
  album, trimmed and in lower case. A record whose file has no album artist
  tag carries its artist in that place, so an album artist that only repeats
  the artist does not count as one: such a track belongs to the album of its
  folder and album name - or, when AAlbumArtists (filled by
  NoteReplayGainAlbumArtist) knows that other tracks of that folder and album
  name it as their album artist, to that album. }
function ReplayGainAlbumKey(const ATrack: TTrackInfo; AAlbumArtists: TStrings = nil): string;
{ Adds the track's album to AAlbumArtists (a sorted list without duplicates)
  when its album artist is not just its artist }
procedure NoteReplayGainAlbumArtist(const ATrack: TTrackInfo; AAlbumArtists: TStrings);
{ An empty list for NoteReplayGainAlbumArtist }
function NewReplayGainAlbumArtists: TStringList;

implementation

uses
  Windows, forms, contnrs, uAppStrings, uAppConsts, uEngineStateManager, uAudioUtils, uDriveKeepAlive,
  uMetaUtils, uOSUtils, AuLog, LazUTF8,
  uLibraryQuery;     // EvaluateTrack (auto-playlist filter)

const
  // The snapshot and the journal (see LoadDatabase)
  LIB_MAGIC                  = LIBRARY_SNAPSHOT_MAGIC;
  LIB_JOURNAL_MAGIC          = 'AUNSLJNL';
  LIB_JOURNAL_COMPACT_BYTES  = 4 * 1024 * 1024;
  JR_TRACK_PUT               = 1;
  TRACK_TEXTS                = 12;     // the pooled texts of a track (without the path)
  { the first of them are in a track's record of the snapshot and the journal;
    the work (the last one) follows behind, see the snapshot's description }
  TRACK_TEXTS_IN_RECORD      = 11;
  TRACK_MIN_BYTES            = 4 + TRACK_TEXTS_IN_RECORD * 4 + 5 * 4 + 3 * 8 + 1;
  { the block of the works behind the tracks of a snapshot ('WRK1') }
  WORKS_BLOCK_MAGIC          = $314B5257;
  WORKS_BLOCK_COMPLETE       = 1;      // its flag: every file was read for its work
  { how long StopScan waits for the scanner: it looks at Terminated between
    two files, so only one that is blocked by its drive takes longer }
  SCAN_STOP_WAIT_MS          = 3000;

{ TNameSet }

type
  // Distinct strings (exact spelling) in the order they were
  // noted first. The library's name lists (artists, albums, genres, folders)
  // are sorted with Windows' language-aware comparison, which is slow; with
  // this set that comparison runs once per distinct name, not several
  // times per track (ValidateCaches, SearchLibrary). AddTo gives the same
  // list as adding every name of every track to it would.
  TNameSet = class
  private
    FSeen : TFPDataHashTable;
    FNames: TStringList;
  public
    // AExpected: about how many different names will come (the table is made
    // that large; more names only make its chains longer)
    constructor Create(AExpected: Integer);
    destructor Destroy; override;
    procedure Note(const S: string);
    // The ';'-separated items of ARaw, trimmed, empty ones left out. False:
    // there was none.
    function  NoteItems(const ARaw: string): Boolean;
    // Adds the names to AList (a sorted list that ignores duplicates)
    procedure AddTo(AList: TStrings);
  end;

constructor TNameSet.Create(AExpected: Integer);
begin
  inherited Create;
  FSeen  := TFPDataHashTable.CreateWith(Max(389, AExpected), @RSHash);
  FNames := TStringList.Create;
end;

destructor TNameSet.Destroy;
begin
  FNames.Free;
  FSeen.Free;
  inherited Destroy;
end;

procedure TNameSet.Note(const S: string);
begin
  if S = '' then
    Exit;
  if FSeen.Items[S] = nil then
  begin
    FSeen.Add(S, Pointer(1));
    FNames.Add(S);
  end;
end;

function TNameSet.NoteItems(const ARaw: string): Boolean;
var
  Rem, S: string;
  P: Integer;
begin
  Result := False;
  Rem := Trim(ARaw);
  if Rem = '' then
    Exit;
  // the usual case: one name
  if Pos(';', Rem) = 0 then
  begin
    Note(Rem);
    Exit(True);
  end;
  while True do
  begin
    P := Pos(';', Rem);
    if P > 0 then
    begin
      S := Trim(Copy(Rem, 1, P - 1));
      if S <> '' then
      begin
        Note(S);
        Result := True;
      end;
      Rem := Trim(Copy(Rem, P + 1, Length(Rem)));
    end
    else
    begin
      if Rem <> '' then
      begin
        Note(Rem);
        Result := True;
      end;
      Break;
    end;
  end;
end;

// Into an empty sorted list the names go in one piece: sorted here, each
// name converted for the comparison once, and then appended in order. Adding
// them one by one would search the list for every name, and the list's
// comparison converts both of its strings every time. The order and the
// choice among names that compare as equal (the one noted first stays) are
// those of the list itself.
procedure TNameSet.AddTo(AList: TStrings);
var
  I, N, K: Integer;
  W: array of UnicodeString;
  Idx, Tmp: array of Integer;
  SL: TStringList;

  function Before(A, B: Integer): Boolean;
  var
    C: PtrInt;
  begin
    C := WideCompareText(W[A], W[B]);
    Result := (C < 0) or ((C = 0) and (A < B));
  end;

  procedure MergeSort(L, R: Integer);
  var
    M, P, Q, O: Integer;
  begin
    if R - L < 1 then Exit;
    M := (L + R) div 2;
    MergeSort(L, M);
    MergeSort(M + 1, R);
    if Before(Idx[M], Idx[M + 1]) then Exit;      // already in order
    P := L;
    Q := M + 1;
    O := L;
    while (P <= M) and (Q <= R) do
    begin
      if Before(Idx[Q], Idx[P]) then begin Tmp[O] := Idx[Q]; Inc(Q); end
      else begin Tmp[O] := Idx[P]; Inc(P); end;
      Inc(O);
    end;
    while P <= M do begin Tmp[O] := Idx[P]; Inc(P); Inc(O); end;
    while Q <= R do begin Tmp[O] := Idx[Q]; Inc(Q); Inc(O); end;
    for O := L to R do Idx[O] := Tmp[O];
  end;

begin
  N := FNames.Count;
  SL := nil;
  if (AList is TStringList) and (AList.Count = 0) and TStringList(AList).Sorted and
     (not TStringList(AList).CaseSensitive) and TStringList(AList).UseLocale and
     (TStringList(AList).Duplicates = dupIgnore) then
    SL := TStringList(AList);
  if (SL = nil) or (N < 2) then
  begin
    for I := 0 to N - 1 do
      AList.Add(FNames[I]);
    Exit;
  end;
  W := nil;
  Idx := nil;
  Tmp := nil;
  SetLength(W, N);
  SetLength(Idx, N);
  SetLength(Tmp, N);
  for I := 0 to N - 1 do
  begin
    W[I] := UTF8Decode(FNames[I]);
    Idx[I] := I;
  end;
  MergeSort(0, N - 1);
  // in order, without the names that compare as equal to the one before
  // (of those the one noted first comes first: it is the one that stays)
  SL.Sorted := False;
  SL.Capacity := N;
  K := -1;
  for I := 0 to N - 1 do
  begin
    if (K >= 0) and (WideCompareText(W[Idx[I]], W[K]) = 0) then Continue;
    K := Idx[I];
    SL.Add(FNames[K]);
  end;
  // the list is in its own order: it may say so again without sorting
  // itself, which a list of one line or none does at once
  if SL.Count < 2 then SL.Sorted := True;
end;
{ TLibraryManager }

function NewTrackIndexList: TStringList; forward;

constructor TLibraryManager.Create(const ADbFile: string);
begin
  inherited Create;
  FTracks                              := TList.Create;
  FTrackDict                           := TStringList.Create;
  FTrackDict.Sorted                    := True;
  FTrackDict.Duplicates                := dupIgnore;
  FTrackDict.CaseSensitive             := False;
  // Plain (non-locale) comparison for the path dictionary. Sorting it
  // with the locale comparison would take over a second for a large
  // library. Case-insensitive for A..Z only, which is fine for file paths.
  FTrackDict.UseLocale                 := False;
  FIsDirty                             := False;
  FDatabaseLoadFailed                  := False;
  FFinishedScanner                     := nil;
  FAsideScanner                        := nil;
  FScanStopWaitMs                      := SCAN_STOP_WAIT_MS;
  FTerminatingScanner                  := nil;

  FScanFolders                         := TStringList.Create;
  FScanFolders.CaseSensitive           := False;

  FUpdatedDuringScan                   := TStringList.Create;
  FUpdatedDuringScan.Sorted            := True;
  FUpdatedDuringScan.Duplicates        := dupIgnore;
  FUpdatedDuringScan.CaseSensitive     := False;
  FDatabaseFile                        := ADbFile;
  FCriticalSection                     := SyncObjs.TCriticalSection.Create;
  FIsScanning                          := False;

  FArtistSummaryCache                  := TStringList.Create;
  FArtistSummaryCache.Sorted           := True;
  FArtistSummaryCache.Duplicates       := dupIgnore;
  FArtistSummaryCache.CaseSensitive    := False;

  FGenreSummaryCache                   := TStringList.Create;
  FGenreSummaryCache.Sorted            := True;
  FGenreSummaryCache.Duplicates        := dupIgnore;
  FGenreSummaryCache.CaseSensitive     := False;

  FComposerSummaryCache                := TStringList.Create;
  FComposerSummaryCache.Sorted         := True;
  FComposerSummaryCache.Duplicates     := dupIgnore;
  FComposerSummaryCache.CaseSensitive  := False;

  FAlbumSummaryCache                   := TStringList.Create;
  FAlbumSummaryCache.Sorted            := True;
  FAlbumSummaryCache.Duplicates        := dupIgnore;
  FAlbumSummaryCache.CaseSensitive     := False;

  FCachesValid                         := False;
  FWorksKnown                          := True;

  FLinks                               := TStringList.Create;
  FLinks.Sorted                        := True;
  FLinks.Duplicates                    := dupIgnore;
  FLinks.CaseSensitive                 := False;
  FLinks.UseLocale                     := False;
  FLinks.OwnsObjects                   := True;

  FLinksChangedDuringScan              := TStringList.Create;
  FLinksChangedDuringScan.Sorted       := True;
  FLinksChangedDuringScan.Duplicates   := dupIgnore;
  FLinksChangedDuringScan.CaseSensitive := False;
  FLinksChangedDuringScan.UseLocale    := False;

  // Plain (non-locale) comparison: internal path lists
  FFolderIndex                         := TStringList.Create;
  FFolderIndex.Sorted                  := True;
  FFolderIndex.Duplicates              := dupIgnore;
  FFolderIndex.CaseSensitive           := False;
  FFolderIndex.UseLocale               := False;
  FFolderIndex.OwnsObjects             := True;
  FFolderIndexValid                    := False;
  FIdxFolder                           := NewTrackIndexList;
  FIdxArtist                           := NewTrackIndexList;
  FIdxGenre                            := NewTrackIndexList;
  FIdxComposer                         := NewTrackIndexList;
  FIdxAlbum                            := NewTrackIndexList;
  FTrackIndexValid                     := False;

  FUnavailableRoots                    := TStringList.Create;
  FUnavailableRoots.Sorted             := True;
  FUnavailableRoots.Duplicates         := dupIgnore;
  FUnavailableRoots.CaseSensitive      := False;

  FJournal := TDbJournal.Create(ChangeFileExt(ADbFile, '.jnl'), LIB_JOURNAL_MAGIC);
end;

destructor TLibraryManager.Destroy;
var
  I: integer;
begin
  StopScan;

  if Assigned(Application) then
    Application.RemoveAsyncCalls(Self);

  CleanupFinishedScanner(0);

  if FIsDirty then
    SaveDatabase;

  ClearCaches;
  FreeAndNil(FIdxFolder);
  FreeAndNil(FIdxArtist);
  FreeAndNil(FIdxGenre);
  FreeAndNil(FIdxComposer);
  FreeAndNil(FIdxAlbum);
  FTrackDict.Free;
  FArtistSummaryCache.Free;
  FGenreSummaryCache.Free;
  FComposerSummaryCache.Free;
  FAlbumSummaryCache.Free;
  FFolderIndex.Free;
  FLinks.Free;
  FLinksChangedDuringScan.Free;
  FUnavailableRoots.Free;
  FJournal.Free;
  FScanFolders.Free;
  FUpdatedDuringScan.Free;

  { a scanner that is still blocked by its drive uses the lock and the
    records when the drive answers: they stay (the program is about to end,
    and Windows takes them back) }
  if ScannerLeftBehind then
  begin
    inherited Destroy;
    Exit;
  end;
  FCriticalSection.Free;

  if Assigned(FTracks) then
  begin
    for I := 0 to FTracks.Count - 1 do
      if Assigned(FTracks[I]) then
        Dispose(PTrackInfo(FTracks[I]));

    FTracks.Free;
  end;

  inherited Destroy;
end;

// Deferred scanner destruction outside OnTerminate
procedure TLibraryManager.CleanupFinishedScanner(Data: PtrInt);
begin
  // Against a deadlock: skip the scanner that is still inside its own
  // OnTerminate handler (e.g. HandleScannerFinished -> TryDispatchPendingQueue ->
  // StartScan, or a modal dialog pumping async calls). HandleScannerFinished
  // re-queues this cleanup once it has returned.
  if Assigned(FFinishedScanner) and (FFinishedScanner = FTerminatingScanner) then
    Exit;

  if Assigned(FFinishedScanner) then
  begin
    FFinishedScanner.WaitFor;
    TThread.RemoveQueuedEvents(FFinishedScanner);
    FreeAndNil(FFinishedScanner);
  end;
end;

procedure TLibraryManager.QueueOrStartScan(FullRebuild: boolean = False; SilentQueue: boolean = False);
var
  BusyReason: string;
begin
  // 1. Prevent redundant back-to-back normal scans!
  if FIsScanning and (not FullRebuild) then
  begin
    if not SilentQueue then
      ALMessageDlg(TITLE_SCAN_IN_PROGRESS, sLineBreak + MSG_SCAN_IN_PROGRESS, [mbOK]);
    Exit;
  end;

  // 2. Queue the scan if the engine is busy with OTHER tasks
  if FIsScanning or (not AppStateManager.IsIdle) then
  begin
    FPendingScanRequested   := True;
    FPendingScanFullRebuild := FullRebuild;

    if not SilentQueue then
    begin
      BusyReason := AppStateManager.GetBusyMessage;

      if BusyReason = '' then
        BusyReason := MSG_BACKGROUND_TASK_RUNNING;

      ALMessageDlg(TITLE_SCAN_QUEUED,
        BusyReason + sLineBreak + sLineBreak + MSG_SCAN_QUEUED, [mbOK]);
    end;
    Exit;
  end;

  // 3. The engine is totally idle; start instantly.
  StartScan(FullRebuild);
end;

procedure TLibraryManager.TryDispatchPendingQueue;
begin
  if FPendingScanRequested and AppStateManager.IsIdle and (not FIsScanning) then
  begin
    StartScan(FPendingScanFullRebuild);
  end;
end;

procedure TLibraryManager.GetTracksInFolderRecursive(const FolderDir: string;
  ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  TargetDir: string;
begin
  ATracks.Clear;
  TargetDir := IncludeTrailingPathDelimiter(FolderDir);
  FCriticalSection.Enter;
  try
    for I := 0 to FTracks.Count - 1 do
    begin
      Track := PTrackInfo(FTracks[I]);
      if StartsText(TargetDir, IncludeTrailingPathDelimiter(Track^.FolderDir)) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

function TLibraryManager.GetTrackCount: Integer;
begin
  FCriticalSection.Enter;
  try
    Result := FTracks.Count;
  finally
    FCriticalSection.Leave;
  end;
end;

function AlbumKeyOf(const ATrack: TTrackInfo): string;
var
  Alb, Art: string;
begin
  Alb := Trim(ATrack.Album);
  Art := Trim(ATrack.AlbumArtist);
  if (Alb = '') or SameText(Alb, LBL_UNKNOWN_ALBUM) then
    Result := #2 + UTF8LowerCase(ExcludeTrailingPathDelimiter(ATrack.FolderDir))
  else if Art = '' then
    Result := #1 + UTF8LowerCase(Alb) + #1 + UTF8LowerCase(ExcludeTrailingPathDelimiter(ATrack.FolderDir))
  else
    Result := UTF8LowerCase(Art) + #1 + UTF8LowerCase(Alb);
end;

procedure TLibraryManager.GetAlbumsOfTracks(ATracks, AResult: TTrackList);
var
  Keys: TStringList;
  I, At: Integer;
  Last, Key: string;
  LastIn: Boolean;
  T, Prev: PTrackInfo;
begin
  AResult.Clear;
  if (ATracks = nil) or (ATracks.Count = 0) then Exit;
  Keys := TStringList.Create;
  try
    Keys.UseLocale := False;
    Keys.CaseSensitive := True;
    Keys.Sorted := True;
    Keys.Duplicates := dupIgnore;
    // (tracks of one album follow each other: the key of the track before
    // saves most of the look-ups)
    Last := #0;
    for I := 0 to ATracks.Count - 1 do
    begin
      Key := AlbumKeyOf(ATracks[I]^);
      if Key = Last then Continue;
      Last := Key;
      Keys.Add(Key);
    end;
    FCriticalSection.Enter;
    try
      Prev := nil;
      LastIn := False;
      for I := 0 to FTracks.Count - 1 do
      begin
        T := PTrackInfo(FTracks[I]);
        if T = nil then Continue;
        // (the same album, album artist and folder as the track before: the
        // same answer, without making the key)
        if (Prev = nil) or (T^.Album <> Prev^.Album) or (T^.AlbumArtist <> Prev^.AlbumArtist) or
           (T^.FolderDir <> Prev^.FolderDir) then
          LastIn := Keys.Find(AlbumKeyOf(T^), At);
        Prev := T;
        if LastIn then AResult.Add(T^);
      end;
    finally
      FCriticalSection.Leave;
    end;
  finally
    Keys.Free;
  end;
end;

procedure TLibraryManager.GetAllTracks(ATracks: TTrackList);
var
  I: Integer;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    ATracks.List.Capacity := FTracks.Count;
    for I := 0 to FTracks.Count - 1 do
      if Assigned(FTracks[I]) then
        ATracks.Add(PTrackInfo(FTracks[I])^);
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.ContainsTrack(const APath: string): Boolean;
begin
  FCriticalSection.Enter;
  try
    Result := Assigned(FindTrack(APath));
  finally
    FCriticalSection.Leave;
  end;
end;

function RGKeyParts(const ATrack: TTrackInfo; out AFolder, AArtist, AAlbumArtist, AAlbum: string): Boolean;
begin
  AFolder      := LowerCase(Trim(ExtractFileDir(ATrack.FilePath)));
  AArtist      := LowerCase(Trim(ATrack.Artist));
  AAlbumArtist := LowerCase(Trim(ATrack.AlbumArtist));
  AAlbum       := LowerCase(Trim(ATrack.Album));
  // True: the album artist says more than the artist does
  Result := (AAlbumArtist <> '') and (AAlbumArtist <> AArtist);
end;

function NewReplayGainAlbumArtists: TStringList;
begin
  Result               := TStringList.Create;
  Result.Sorted        := True;
  Result.Duplicates    := dupIgnore;
  Result.CaseSensitive := True;
  Result.UseLocale     := False;
end;

procedure NoteReplayGainAlbumArtist(const ATrack: TTrackInfo; AAlbumArtists: TStrings);
var
  Folder, Artist, AlbumArtist, Album: string;
begin
  if RGKeyParts(ATrack, Folder, Artist, AlbumArtist, Album) then
    AAlbumArtists.Add(Folder + '|' + AlbumArtist + '|' + Album);
end;

function ReplayGainAlbumKey(const ATrack: TTrackInfo; AAlbumArtists: TStrings): string;
var
  Folder, Artist, AlbumArtist, Album: string;
begin
  if RGKeyParts(ATrack, Folder, Artist, AlbumArtist, Album) then
    Exit(Folder + '|' + AlbumArtist + '|' + Album);
  Result := Folder + '|' + AlbumArtist + '|' + Album;
  // the tracks of an album artist who is also their artist stay with the
  // tracks that name the same album artist beside a guest
  if Assigned(AAlbumArtists) and (AlbumArtist <> '') and (AAlbumArtists.IndexOf(Result) >= 0) then
    Exit;
  Result := Folder + '||' + Album;
end;

procedure TLibraryManager.GetDistinctAlbumBuckets(out AlbumBuckets: TList; out TotalMissingGain: Integer);
var
  Dict, Named: TStringList;
  I, Idx: Integer;
  Track: PTrackInfo;
  Hash: string;
  Bucket: TStringList;
begin
  TotalMissingGain := 0;
  AlbumBuckets     := TList.Create;
  Dict             := TStringList.Create;
  Named            := NewReplayGainAlbumArtists;

  FCriticalSection.Enter;
  try
    try
      Dict.Sorted        := True;
      Dict.Duplicates    := dupIgnore;
      Dict.CaseSensitive := False;
      Dict.UseLocale     := False; // internal lookup list (never displayed)

      // the albums that have an album artist of their own
      for I := 0 to FTracks.Count - 1 do
        if Assigned(FTracks[I]) then
          NoteReplayGainAlbumArtist(PTrackInfo(FTracks[I])^, Named);

      for I := 0 to FTracks.Count - 1 do
      begin
        Track := PTrackInfo(FTracks[I]);
        if not Assigned(Track) then
          Continue;

        Hash := ReplayGainAlbumKey(Track^, Named);

        Idx := Dict.IndexOf(Hash);
        if Idx < 0 then
        begin
          Bucket := TStringList.Create;
          Dict.AddObject(Hash, TObject(Bucket));
          AlbumBuckets.Add(Bucket);
        end
        else
        begin
          Bucket := TStringList(Dict.Objects[Idx]);
        end;

        Bucket.Add(Track^.FilePath);

        if (not Track^.HasReplayGain) and (Bucket.Objects[0] = nil) then
        begin
          Bucket.Objects[0] := TObject(PtrInt(1));
          Inc(TotalMissingGain);
        end;
      end;
    except
      // Clean up AlbumBuckets if an exception occurs mid-build
      for I := 0 to AlbumBuckets.Count - 1 do
        if Assigned(AlbumBuckets[I]) then
          TObject(AlbumBuckets[I]).Free;
      FreeAndNil(AlbumBuckets);
      raise;
    end;
  finally
    FCriticalSection.Leave;
    Dict.Free;
    Named.Free;
  end;
end;

// Whether S holds ATok when the full stops and commas of S are passed over
// ("op 27" in "op. 27", "js" in "j.s. bach"). ATok has none itself.
function ContainsPastStops(const ATok, S: string): Boolean;
var
  I, J, K, LT, LS: Integer;
begin
  Result := False;
  LT := Length(ATok);
  LS := Length(S);
  if (LT = 0) or (LS < LT) then
    Exit;
  for I := 1 to LS do
  begin
    if S[I] <> ATok[1] then
      Continue;
    J := I;
    K := 1;
    while (J <= LS) and (K <= LT) do
    begin
      if S[J] = ATok[K] then
      begin
        Inc(J);
        Inc(K);
      end
      else if (S[J] = '.') or (S[J] = ',') then
        Inc(J)
      else
        Break;
    end;
    if K > LT then
      Exit(True);
  end;
end;

procedure TLibraryManager.SearchLibrary(const Query: string;
  MatchArtists, MatchAlbums, MatchGenres, MatchFolders: TStrings; MatchTracks: TTrackList);

  // A word of the search in a text: as it is, or with the text's full stops
  // and commas passed over
  function Has(const ATok, S: string): Boolean; inline;
  begin
    Result := (Pos(ATok, S) > 0) or ContainsPastStops(ATok, S);
  end;

  procedure GetTokens(const S: string; TargetList: TStringList);
  var
    Temp, Word: string;
    P: integer;
  begin
    Temp := Trim(S);
    while Temp <> '' do
    begin
      P := Pos(' ', Temp);
      if P > 0 then
      begin
        Word := Trim(Copy(Temp, 1, P - 1));
        if Word <> '' then
          TargetList.Add(Word);
        Temp := Trim(Copy(Temp, P + 1, Length(Temp)));
      end
      else
      begin
        TargetList.Add(Temp);
        Break;
      end;
    end;
    // Full stops and commas are not part of a word ("op." = "op", "j.s." =
    // "js"); a word made of nothing else stays as typed
    for P := 0 to TargetList.Count - 1 do
    begin
      Word := StringReplace(StringReplace(TargetList[P], '.', '', [rfReplaceAll]), ',', '', [rfReplaceAll]);
      if Word <> '' then
        TargetList[P] := Word;
    end;
  end;

  // The names in the order of the library pane's lists (sorted with
  // Windows' comparison, each name once)
  procedure SortedNames(ASet: TNameSet; AResult: TStrings);
  var
    SL: TStringList;
  begin
    SL := TStringList.Create;
    try
      SL.Sorted     := True;
      SL.Duplicates := dupIgnore;
      ASet.AddTo(SL);
      AResult.Assign(SL);
    finally
      SL.Free;
    end;
  end;

var
  CleanQuery: string;
  I, J: integer;
  Track: PTrackInfo;
  Txt, RTok, CTok: string;
  // Name sets, not sorted lists filled for every hit (with many hits
  // nearly all the time would go into Windows' string comparison)
  Artists, Albums, Genres, Folders: TNameSet;
  CleanTokens: TStringList;
  IsMatch, TokenFound: Boolean;
begin
  MatchTracks.Clear;
  if Length(Trim(Query)) < 3 then
    Exit;

  CleanQuery  := SearchForm(Query);
  CleanTokens := TStringList.Create;
  GetTokens(CleanQuery, CleanTokens);

  { a search runs at every letter typed: the sets are sized by the library,
    not by the largest one there could be }
  Artists := TNameSet.Create(FTracks.Count div 8);
  Albums  := TNameSet.Create(FTracks.Count div 8);
  Genres  := TNameSet.Create(1024);
  Folders := TNameSet.Create(FTracks.Count div 8);

  try
    FCriticalSection.Enter;
    try
      for I := 0 to FTracks.Count - 1 do
      begin
        Track   := PTrackInfo(FTracks[I]);
        IsMatch := True;

        for J := 0 to CleanTokens.Count - 1 do
        begin
          CTok := CleanTokens[J];

          TokenFound :=
            Has(CTok, Track^.CleanTitle) or
            Has(CTok, Track^.CleanArtist) or
            Has(CTok, Track^.CleanAlbumArtist) or
            Has(CTok, Track^.CleanComposer) or
            Has(CTok, Track^.CleanPerformer) or
            Has(CTok, Track^.CleanAlbum) or
            Has(CTok, Track^.CleanGenre) or
            Has(CTok, Track^.CleanFolder);

          if not TokenFound then
          begin
            IsMatch := False;
            Break;
          end;
        end;

        if IsMatch then
        begin
          MatchTracks.Add(Track^);

          Txt := Trim(Track^.Artist);
          if Txt = '' then
            Txt := Trim(Track^.AlbumArtist);
          if Txt = '' then
            Txt := LBL_UNKNOWN_ARTIST;
          Artists.NoteItems(Txt);

          RTok := Trim(Track^.AlbumArtist);
          if RTok = '' then
            RTok := Trim(Track^.Artist);
          if RTok = '' then
            RTok := LBL_UNKNOWN_ARTIST;

          Txt := Trim(Track^.Album);
          if Txt = '' then
            Txt := LBL_UNKNOWN_ALBUM;

          Albums.Note(RTok + ' - ' + Txt);

          Txt := Trim(Track^.Genre);
          if Txt = '' then
            Txt := LBL_UNKNOWN_GENRE;
          Genres.NoteItems(Txt);

          Folders.Note(ExcludeTrailingPathDelimiter(Track^.FolderDir));
        end;
      end;
    finally
      FCriticalSection.Leave;
    end;

    // Copies, so sorted after the lock is released
    MatchTracks.Sort(@CompareTrackInfo);

    SortedNames(Artists, MatchArtists);
    SortedNames(Albums, MatchAlbums);
    SortedNames(Genres, MatchGenres);
    SortedNames(Folders, MatchFolders);

  finally
    Folders.Free;
    Genres.Free;
    Albums.Free;
    Artists.Free;
    CleanTokens.Free;
  end;
end;
procedure TLibraryManager.SetScanFolders(Folders: TStrings);
var
  I: Integer;
begin
  if FIsScanning then
    Exit;
  FCriticalSection.Enter;
  try
    FScanFolders.Clear;
    if Assigned(Folders) then
    begin
      for I := 0 to Folders.Count - 1 do
        AddScanFolder(Folders[I]);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetScanFolders(ResultList: TStrings);
begin
  FCriticalSection.Enter;
  try
    ResultList.Assign(FScanFolders);
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.HasScanFolders: Boolean;
begin
  FCriticalSection.Enter;
  try
    Result := FScanFolders.Count > 0;
  finally
    FCriticalSection.Leave;
  end;
end;

// Normalizes the scan folder and prevents overlapping / subfolder duplicates
procedure TLibraryManager.AddScanFolder(const AFolder: string);
var
  CleanNew, NewWithSep, ExistingWithSep: string;
  I: Integer;
begin
  if FIsScanning then
    Exit;

  CleanNew := ExcludeTrailingPathDelimiter(Trim(AFolder));
  if CleanNew = '' then
    Exit;

  NewWithSep := IncludeTrailingPathDelimiter(CleanNew);

  FCriticalSection.Enter;
  try
    for I := FScanFolders.Count - 1 downto 0 do
    begin
      ExistingWithSep := IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(FScanFolders[I]));

      // Ignore if exact folder or a parent folder is already in FScanFolders
      if SameText(NewWithSep, ExistingWithSep) or StartsText(ExistingWithSep, NewWithSep) then
        Exit;

      // If the newly added folder is a parent of an existing subfolder, replace the child
      if StartsText(NewWithSep, ExistingWithSep) then
        FScanFolders.Delete(I);
    end;

    FScanFolders.Add(CleanNew);
    FIsDirty := True;
  finally
    FCriticalSection.Leave;
  end;
end;

{ ---- The snapshot and the journal (uDbStore) ----

  Snapshot body (format 1):
    string pool
    library folders  : count, text ids
    virtual folders  : count, per link: text id, target count, text ids
    tracks           : count, per track: the file path (inline), 11 text ids
                       (FolderDir, Title, Artist, AlbumArtist, Album, Genre,
                       Composer, Performer, DurationStr, Comment, DateStr),
                       TrackNumber, DiscNumber, Year, SampleRate, BitDepth,
                       LastModified, FileSize, DateAdded, HasReplayGain
    works            : WORKS_BLOCK_MAGIC, a flag byte (WORKS_BLOCK_COMPLETE),
                       per track of the list above one text id (its work).
                       A reader that does not know the block stops before it,
                       so the tracks stay readable for it; a snapshot without
                       the block was written by such a program (FWorksKnown).
  Journal record JR_TRACK_PUT: the same track fields with the texts inline,
  and the work as one more text behind the numbers (missing in a record
  written without it); replayed over the snapshot (an existing path is
  replaced, else added). }

function TrackText(const T: TTrackInfo; I: Integer): string;
begin
  case I of
    0: Result := T.FolderDir;
    1: Result := T.Title;
    2: Result := T.Artist;
    3: Result := T.AlbumArtist;
    4: Result := T.Album;
    5: Result := T.Genre;
    6: Result := T.Composer;
    7: Result := T.Performer;
    8: Result := T.DurationStr;
    9: Result := T.Comment;
   10: Result := T.DateStr;
  else
    Result := T.Work;
  end;
end;

procedure SetTrackText(var T: TTrackInfo; I: Integer; const V: string);
begin
  case I of
    0: T.FolderDir   := V;
    1: T.Title       := V;
    2: T.Artist      := V;
    3: T.AlbumArtist := V;
    4: T.Album       := V;
    5: T.Genre       := V;
    6: T.Composer    := V;
    7: T.Performer   := V;
    8: T.DurationStr := V;
    9: T.Comment     := V;
   10: T.DateStr     := V;
  else
    T.Work := V;
  end;
end;

procedure WriteTrackNumbers(W: TDbWriter; const T: TTrackInfo);
begin
  W.I32(T.TrackNumber);
  W.I32(T.DiscNumber);
  W.I32(T.Year);
  W.I32(T.SampleRate);
  W.I32(T.BitDepth);
  W.I64(T.LastModified);
  W.I64(T.FileSize);
  W.I64(T.DateAdded);
  W.Bool(T.HasReplayGain);
end;

procedure ReadTrackNumbers(R: TDbReader; var T: TTrackInfo);
begin
  T.TrackNumber   := R.I32;
  T.DiscNumber    := R.I32;
  T.Year          := R.I32;
  T.SampleRate    := R.I32;
  T.BitDepth      := R.I32;
  T.LastModified  := R.I64;
  T.FileSize      := R.I64;
  T.DateAdded     := R.I64;
  T.HasReplayGain := R.Bool;
end;

{ the derived search fields and fingerprints }
// what is made of the search forms and the path: the file name, the fingerprints
procedure FinishDerived(var T: TTrackInfo);
begin
  T.FileNameOnly     := ExtractFileName(T.FilePath);
  T.PrimaryFingerprint  := '';
  T.FallbackFingerprint := '';
  if Assigned(UserStatsManager) then
  begin
    UserStatsManager.TrackFingerprints(T.Artist, T.AlbumArtist, T.Album, T.Title,
      T.CleanArtist, T.CleanAlbumArtist, T.CleanAlbum, T.CleanTitle,
      T.PrimaryFingerprint, T.FallbackFingerprint);
  end;
end;

procedure PrepareDerived(var T: TTrackInfo);
begin
  T.CleanTitle       := SearchForm(T.Title);
  T.CleanArtist      := SearchForm(T.Artist);
  T.CleanAlbumArtist := SearchForm(T.AlbumArtist);
  T.CleanAlbum       := SearchForm(T.Album);
  T.CleanGenre       := SearchForm(T.Genre);
  T.CleanComposer    := SearchForm(T.Composer);
  T.CleanPerformer   := SearchForm(T.Performer);
  T.CleanFolder      := SearchForm(T.FolderDir);
  FinishDerived(T);
end;

{ The texts that repeat from track to track (folder, artist,
  album, genre ...) are ONE string in memory, and so are the search forms made
  of them (Clean...). ACache: the search form per pool id. With 45,000 tracks
  the library takes about half the memory. }
type
  TTrackTextIds = array[0..TRACK_TEXTS - 1] of Cardinal;
  TCleanCache   = array of string;

{ the search form of the pooled text AId (ASource), made once and shared }
function PooledClean(const ASource: string; AId: Cardinal; var ACache: TCleanCache): string;
begin
  if (AId = 0) or (ASource = '') then
    Exit(SearchForm(ASource));
  if AId >= Cardinal(Length(ACache)) then
    SetLength(ACache, Max(Integer(AId) + 1, Length(ACache) * 2));
  if ACache[AId] = '' then ACache[AId] := SearchForm(ASource);
  Result := ACache[AId];
end;

{ PrepareDerived for a record whose texts came from the pool (AIds) }
procedure PrepareDerivedPooled(var T: TTrackInfo; const AIds: TTrackTextIds; var ACache: TCleanCache);
begin
  T.CleanTitle       := SearchForm(T.Title);
  T.CleanFolder      := PooledClean(T.FolderDir,   AIds[0], ACache);
  T.CleanArtist      := PooledClean(T.Artist,      AIds[2], ACache);
  T.CleanAlbumArtist := PooledClean(T.AlbumArtist, AIds[3], ACache);
  T.CleanAlbum       := PooledClean(T.Album,       AIds[4], ACache);
  T.CleanGenre       := PooledClean(T.Genre,       AIds[5], ACache);
  T.CleanComposer    := PooledClean(T.Composer,    AIds[6], ACache);
  T.CleanPerformer   := PooledClean(T.Performer,   AIds[7], ACache);
  FinishDerived(T);
end;

{ the records a scan made, into ADest as the library keeps them: the scanner
  thread built them in its own memory, between the temporary blocks of reading
  the tags, and every text as a string of its own. Here each record and each
  DIFFERENT text is allocated once, by the calling thread and one after the
  other (copying first and sharing afterwards left 90 MB of holes); ASource's
  records are disposed, so the scanner's memory goes back to Windows. }
procedure TakeOverScannedTracks(ASource, ADest: TList);

  procedure Fresh(var S: string); inline;
  begin
    if S <> '' then S := Copy(S, 1, Length(S));   // Copy always allocates
  end;

  procedure FreshClean(var AField: string; AId: Cardinal; var ACache: TCleanCache);
  begin
    if (AId = 0) or (AField = '') then
    begin
      Fresh(AField);
      Exit;
    end;
    if AId >= Cardinal(Length(ACache)) then
      SetLength(ACache, Max(Integer(AId) + 1, Length(ACache) * 2));
    if ACache[AId] = '' then ACache[AId] := Copy(AField, 1, Length(AField));
    AField := ACache[AId];
  end;

var
  Pool: TDbStrPool;
  Cache: TCleanCache;
  Ids: TTrackTextIds;
  I, K: Integer;
  Old, T: PTrackInfo;
begin
  Pool  := TDbStrPool.Create;
  Cache := nil;
  try
    ADest.Capacity := ADest.Count + ASource.Count;
    for I := 0 to ASource.Count - 1 do
    begin
      Old := PTrackInfo(ASource[I]);
      if Old = nil then Continue;
      New(T);
      T^ := Old^;
      for K := 0 to TRACK_TEXTS - 1 do
      begin
        Ids[K] := Pool.InternCopy(TrackText(T^, K));
        SetTrackText(T^, K, Pool.Str(Ids[K]));
      end;
      FreshClean(T^.CleanFolder,      Ids[0], Cache);
      FreshClean(T^.CleanArtist,      Ids[2], Cache);
      FreshClean(T^.CleanAlbumArtist, Ids[3], Cache);
      FreshClean(T^.CleanAlbum,       Ids[4], Cache);
      FreshClean(T^.CleanGenre,       Ids[5], Cache);
      FreshClean(T^.CleanComposer,    Ids[6], Cache);
      FreshClean(T^.CleanPerformer,   Ids[7], Cache);
      Fresh(T^.FilePath);
      Fresh(T^.CleanTitle);
      Fresh(T^.FileNameOnly);
      Fresh(T^.PrimaryFingerprint);
      Fresh(T^.FallbackFingerprint);
      ADest.Add(T);
      Dispose(Old);
      ASource[I] := nil;
    end;
  finally
    Pool.Free;
  end;
end;

function TLibraryManager.BuildSnapshotBody: TBytes;var
  Pool: TDbStrPool;
  Rest, W: TDbWriter;
  I, J, K: Integer;
  Targets: TStringList;
  T: PTrackInfo;
begin
  Pool := TDbStrPool.Create;
  Rest := TDbWriter.Create;
  W    := TDbWriter.Create;
  try
    Rest.U32(FScanFolders.Count);
    for I := 0 to FScanFolders.Count - 1 do
      Rest.U32(Pool.Intern(FScanFolders[I]));
    Rest.U32(FLinks.Count);
    for I := 0 to FLinks.Count - 1 do
    begin
      Targets := TStringList(FLinks.Objects[I]);
      Rest.U32(Pool.Intern(FLinks[I]));
      Rest.U32(Targets.Count);
      for J := 0 to Targets.Count - 1 do
        Rest.U32(Pool.Intern(Targets[J]));
    end;
    Rest.U32(FTracks.Count);
    for I := 0 to FTracks.Count - 1 do
    begin
      T := PTrackInfo(FTracks[I]);
      Rest.Str(T^.FilePath);
      for K := 0 to TRACK_TEXTS_IN_RECORD - 1 do
        Rest.U32(Pool.Intern(TrackText(T^, K)));
      WriteTrackNumbers(Rest, T^);
    end;
    { the works, behind what a reader without them reads }
    Rest.U32(WORKS_BLOCK_MAGIC);
    if FWorksKnown then Rest.U8(WORKS_BLOCK_COMPLETE) else Rest.U8(0);
    for I := 0 to FTracks.Count - 1 do
      Rest.U32(Pool.Intern(PTrackInfo(FTracks[I])^.Work));
    { the pool first: the reader needs it for the ids }
    Pool.WriteTo(W);
    Result := W.Bytes;
    I := Length(Result);
    SetLength(Result, I + Rest.Size);
    if Rest.Size > 0 then
      Move(Rest.Bytes[0], Result[I], Rest.Size);
  finally
    W.Free;
    Rest.Free;
    Pool.Free;
  end;
end;

procedure TLibraryManager.ReadSnapshotBody(const ABody: TBytes);
var
  Pool: TDbStrPool;
  R: TDbReader;
  N, I, J, K, NT: Integer;
  Targets: TStringList;
  Link: string;
  PTrack: PTrackInfo;
  Ids: TTrackTextIds;
  Cache: TCleanCache;
  InOrder: array of PTrackInfo;   // the tracks in the order of the snapshot (nil: left out)
  WorkId: Cardinal;
begin
  Cache := nil;
  InOrder := nil;
  Pool := TDbStrPool.Create;
  R    := TDbReader.Create(ABody);
  try
    Pool.ReadFrom(R);
    N := R.Count(4);
    for I := 0 to N - 1 do
      AddScanFolder(Pool.Str(R.U32));
    N := R.Count(8);
    for I := 0 to N - 1 do
    begin
      Link := Pool.Str(R.U32);
      NT   := R.Count(4);
      Targets := TStringList.Create;
      Targets.CaseSensitive := False;
      for J := 0 to NT - 1 do
        Targets.Add(Pool.Str(R.U32));
      if (Link = '') or (FLinks.IndexOf(Link) >= 0) then
        Targets.Free
      else
        FLinks.AddObject(Link, Targets);
    end;
    N := R.Count(TRACK_MIN_BYTES);
    FTracks.Capacity := N;
    SetLength(InOrder, N);
    for I := 0 to N - 1 do
    begin
      InOrder[I] := nil;
      New(PTrack);
      try
        PTrack^ := Default(TTrackInfo);
        PTrack^.FilePath := R.Str;
        for K := 0 to TRACK_TEXTS_IN_RECORD - 1 do
        begin
          Ids[K] := R.U32;
          SetTrackText(PTrack^, K, Pool.Str(Ids[K]));
        end;
        ReadTrackNumbers(R, PTrack^);
        PrepareDerivedPooled(PTrack^, Ids, Cache);
      except
        Dispose(PTrack);
        raise;
      end;
      if PTrack^.FilePath = '' then
        Dispose(PTrack)
      else
      begin
        FTracks.Add(PTrack);
        InOrder[I] := PTrack;
      end;
    end;
    { the works of these tracks. Without the block the snapshot was written
      by a program that does not know them: nothing is known about them
      (an empty library has nothing to know). }
    FWorksKnown := N = 0;
    if (not R.AtEnd) and (R.U32 = WORKS_BLOCK_MAGIC) then
    begin
      FWorksKnown := (R.U8 and WORKS_BLOCK_COMPLETE) <> 0;
      for I := 0 to N - 1 do
      begin
        WorkId := R.U32;
        if InOrder[I] <> nil then InOrder[I]^.Work := Pool.Str(WorkId);
      end;
    end;
  finally
    R.Free;
    Pool.Free;
  end;
end;

{ the journal of the current snapshot, over the loaded records; the track
  dictionary must be built. Returns the number of records applied.
  AAtStart: the journals kept aside first, and the journal's file given half
  a second to become free; else one try of the journal alone. }
function TLibraryManager.ApplyJournal(AAtStart: Boolean): Integer;
var
  Payloads: TList;
  I, K, Idx: Integer;
  R: TDbReader;
  T: TTrackInfo;
  PTrack: PTrackInfo;
begin
  Result := 0;
  Payloads := TList.Create;
  try
    if AAtStart then
    begin
      FJournal.ReplayAside(FGeneration, Payloads);
      FJournal.Replay(FGeneration, Payloads);
    end
    else
      FJournal.Replay(FGeneration, Payloads, 1);
    for I := 0 to Payloads.Count - 1 do
    begin
      R := TDbReader.Create(PDbPayload(Payloads[I])^.Data);
      try
        try
          if R.U8 <> JR_TRACK_PUT then
            Continue;                      // a record of a newer version
          T := Default(TTrackInfo);
          T.FilePath := R.Str;
          for K := 0 to TRACK_TEXTS_IN_RECORD - 1 do
            SetTrackText(T, K, R.Str);
          ReadTrackNumbers(R, T);
          if not R.AtEnd then
            T.Work := R.Str;
          if T.FilePath = '' then
            Continue;
          PrepareDerived(T);
          Idx := FTrackDict.IndexOf(T.FilePath);
          if Idx >= 0 then
            PTrackInfo(FTrackDict.Objects[Idx])^ := T
          else
          begin
            New(PTrack);
            PTrack^ := T;
            FTracks.Add(PTrack);
            FTrackDict.AddObject(PTrack^.FilePath, TObject(PTrack));
          end;
          Inc(Result);
        except
          // a damaged record (its CRC was right): skipped
        end;
      finally
        R.Free;
      end;
    end;
  finally
    FreePayloads(Payloads);
    Payloads.Free;
  end;
end;

{ The journal could not be opened when the library was loaded: read now, under
  the lock, before something is written (which would put the file aside
  unread). True when records were applied. }
function TLibraryManager.ReadUnreadJournal: Boolean;
begin
  Result := False;
  if not FJournal.Unread then
    Exit;
  Result := ApplyJournal(False) > 0;
  if Result then
  begin
    ClearCaches;
    FIsDirty := True;
  end;
end;

procedure TLibraryManager.JournalTrack(Track: PTrackInfo);
var
  W: TDbWriter;
  K: Integer;
  Newer: TTrackInfo;
  WasFailed: Boolean;
begin
  if Track = nil then
    Exit;
  if FJournal.Unread then
  begin
    // the record about to be written is newer than any the journal holds
    Newer := Track^;
    if ReadUnreadJournal then
      Track^ := Newer;
  end;
  W := TDbWriter.Create;
  try
    W.U8(JR_TRACK_PUT);
    W.Str(Track^.FilePath);
    for K := 0 to TRACK_TEXTS_IN_RECORD - 1 do
      W.Str(TrackText(Track^, K));
    WriteTrackNumbers(W, Track^);
    W.Str(Track^.Work);
    // A record that cannot be written leaves its change in memory only
    // (SaveFailed): logged the first time since the last snapshot. A held
    // journal takes nothing on purpose and is no failure.
    WasFailed := FJournal.Failed;
    FJournal.Append(W.Bytes);
    if FJournal.Failed and not WasFailed then
      AddLog(SafeFormat(FMT_LOG_DB_JOURNAL_FAILED, [FJournal.LastError]), False, True);
  finally
    W.Free;
  end;
  // A snapshot that could not be written is not tried again at every change:
  // each try builds and writes the whole library for nothing
  if (FJournal.Size > LIB_JOURNAL_COMPACT_BYTES) and (not FIsScanning) and Assigned(Application) and
     ((not FSnapshotFailed) or (GetTickCount64 >= FSnapshotRetryAt)) then
    Application.QueueAsyncCall(@ExecuteAsyncSave, 0);
end;

procedure TLibraryManager.LoadDatabase;
var
  Body: TBytes;
  Err, BackupPath: string;
  Gen: QWord;
  I: Integer;
  TPhase: QWord;
  Found: TDbLoad;
  Loaded: Boolean;
begin
  FLoadReadMs  := 0;
  FLoadParseMs := 0;
  FLoadDictMs  := 0;

  if FIsScanning then
    Exit;

  TPhase := GetTickCount64;
  Found  := LoadSnapshotEx(FDatabaseFile, LIB_MAGIC, Gen, Body, Err);
  Loaded := Found = dlLoaded;
  FLoadReadMs := GetTickCount64 - TPhase;

  FCriticalSection.Enter;
  try
    for I := 0 to FTracks.Count - 1 do
      if Assigned(FTracks[I]) then
        Dispose(PTrackInfo(FTracks[I]));
    FTracks.Clear;
    ClearCaches;
    FScanFolders.Clear;
    FLinks.Clear;
    FDatabaseLoadFailed := False;
    FDatabaseInUse := Found = dlInUse;
    FJournal.Held := False;
    FGeneration := 0;
    FWorksKnown := True;        // (a library that is not there has nothing to rebuild)

    TPhase := GetTickCount64;
    if Loaded then
      try
        ReadSnapshotBody(Body);
        FGeneration := Gen;
      except
        on E: Exception do
        begin
          for I := 0 to FTracks.Count - 1 do
            if Assigned(FTracks[I]) then
              Dispose(PTrackInfo(FTracks[I]));
          FTracks.Clear;
          FScanFolders.Clear;
          FLinks.Clear;
          Err := E.Message;
        end;
      end;
    FLoadParseMs := GetTickCount64 - TPhase;

    if FDatabaseInUse then
    begin
      // Held by another program, not damaged: no copy, and nothing is
      // written until the file has been read
      FDatabaseLoadFailed := True;
      AddLog(SafeFormat(FMT_LOG_DB_IN_USE, [Err]), False, True);
    end
    else if Err <> '' then
    begin
      // SaveDatabase refuses to overwrite a database that
      // could not be read, unless it was kept as a backup first
      FDatabaseLoadFailed := True;
      AddLog(SafeFormat(FMT_LOG_DB_LOAD_FAILED, [Err]), False, True);
      if BackupFileOnce(FDatabaseFile, BackupPath) then
      begin
        AddLog(SafeFormat(FMT_LOG_DB_BACKUP, [BackupPath]), False, True);
        BackupFileOnce(FJournal.FileName, BackupPath);
        FDatabaseLoadFailed := False;
      end;
    end;
    // a journal next to a database that was not read belongs to that
    // database: it is neither read nor written
    FJournal.Held := FDatabaseLoadFailed;

    TPhase := GetTickCount64;
    RebuildTrackDictionary;
    // the changes since the snapshot (also without a snapshot: generation 0)
    FIsDirty := (not FDatabaseLoadFailed) and (ApplyJournal > 0);
    FLoadDictMs := GetTickCount64 - TPhase;
  finally
    FCriticalSection.Leave;
  end;
end;

// The tests fill a library this way (Tests\uLibraryDatabase.pas)
function TLibraryManager.ReplaceContent(const ATracks: TTrackInfoArray;
  AFolders, ALinks: TStrings): Integer;
var
  I, J, Idx: Integer;
  PTrack: PTrackInfo;
  Targets: TStringList;
  Given: TStrings;
begin
  Result := -1;
  if FIsScanning then
    Exit;
  FCriticalSection.Enter;
  try
    for I := 0 to FTracks.Count - 1 do
      if Assigned(FTracks[I]) then
        Dispose(PTrackInfo(FTracks[I]));
    FTracks.Clear;
    FTracks.Capacity := Length(ATracks);
    ClearCaches;
    FScanFolders.Clear;
    FLinks.Clear;

    if Assigned(AFolders) then
      for I := 0 to AFolders.Count - 1 do
        AddScanFolder(AFolders[I]);

    if Assigned(ALinks) then
      for I := 0 to ALinks.Count - 1 do
      begin
        if ALinks[I] = '' then
          Continue;
        Idx := FLinks.IndexOf(ALinks[I]);
        if Idx < 0 then
        begin
          Targets := TStringList.Create;
          Targets.CaseSensitive := False;
          Idx := FLinks.AddObject(ALinks[I], Targets);
        end;
        Targets := TStringList(FLinks.Objects[Idx]);
        if ALinks.Objects[I] is TStrings then
        begin
          Given := TStrings(ALinks.Objects[I]);
          for J := 0 to Given.Count - 1 do
            if (Given[J] <> '') and (Targets.IndexOf(Given[J]) < 0) then
              Targets.Add(Given[J]);
        end;
      end;

    for I := 0 to High(ATracks) do
    begin
      if ATracks[I].FilePath = '' then
        Continue;
      New(PTrack);
      try
        PTrack^ := ATracks[I];
        PrepareDerived(PTrack^);
      except
        Dispose(PTrack);
        raise;
      end;
      FTracks.Add(PTrack);
    end;
    RebuildTrackDictionary;
    FIsDirty := True;
    Result   := FTracks.Count;
  finally
    FCriticalSection.Leave;
  end;
end;
procedure TLibraryManager.SaveDatabase;
var
  ErrorMsg  : string;
  StartTick, BuiltTick: QWord;
  BuildMs, WriteMs    : Int64;
  TrackCount          : integer;
  Body                : TBytes;
begin
  if not FIsDirty then
    Exit;
  if FIsScanning then
    Exit;

  // Never overwrite an existing database file after a failed
  // load unless LoadDatabase managed to preserve it as a backup first
  if FDatabaseLoadFailed and (FDatabaseInUse or FileExists(FDatabaseFile)) then
  begin
    AddLog(LOG_DB_NOT_SAVED, False, True);
    Exit;
  end;

  StartTick := GetTickCount64;
  // Under the lock from the snapshot to the new journal, so
  // no change of another thread falls in between
  FCriticalSection.Enter;
  try
    ReadUnreadJournal;
    TrackCount := FTracks.Count;
    Body       := BuildSnapshotBody;
    BuiltTick  := GetTickCount64;
    if SaveSnapshot(FDatabaseFile, LIB_MAGIC, FGeneration + 1, Body, ErrorMsg) then
    begin
      Inc(FGeneration);
      FJournal.StartAfterSnapshot(FGeneration);
      FSnapshotFailed     := False;
      FSnapshotError      := '';
      FIsDirty            := False;
      FDatabaseLoadFailed := False;
      BuildMs := BuiltTick - StartTick;
      WriteMs := GetTickCount64 - BuiltTick;
      AddLogMeasure(
        SafeFormat(FMT_LOG_DB_SAVED_DETAIL,
          [TrackCount,
           Length(Body) div 1048576, ((Length(Body) mod 1048576) * 10) div 1048576,
           BuildMs div 1000, BuildMs mod 1000,
           WriteMs div 1000, WriteMs mod 1000]),
        SafeFormat(FMT_LOG_DB_SAVED,
          [TrackCount,
           Length(Body) div 1048576, ((Length(Body) mod 1048576) * 10) div 1048576]));
    end
    else
    begin
      FSnapshotFailed  := True;
      FSnapshotError   := ErrorMsg;
      FSnapshotRetryAt := GetTickCount64 + SNAPSHOT_RETRY_MS;
      AddLog(SafeFormat(FMT_LOG_DB_SAVE_FAILED, [ErrorMsg]), False, True);
    end;
  finally
    FCriticalSection.Leave;
  end;

  if Assigned(UserStatsManager) and UserStatsManager.IsDirty then
    UserStatsManager.SaveToFile;
end;

function TLibraryManager.SaveFailed: Boolean;
begin
  Result := FSnapshotFailed or FJournal.Failed;
end;

function TLibraryManager.SaveError: string;
begin
  FCriticalSection.Enter;
  try
    if FSnapshotFailed then
      Result := FSnapshotError
    else if FJournal.Failed then
      Result := FJournal.LastError
    else
      Result := '';
    UniqueString(Result);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.StartScan(FullRebuild: boolean = False);
begin
  if FIsScanning or FShuttingDown then
    Exit;

  CleanupFinishedScanner(0);

  FPendingScanRequested := False;
  FStartTick            := GetTickCount64;

  FCriticalSection.Enter;
  try
    // before the scan takes its copy of the records
    ReadUnreadJournal;
    FUpdatedDuringScan.Clear;
    FLinksChangedDuringScan.Clear;
  finally
    FCriticalSection.Leave;
  end;

  if FullRebuild then
    AddLog(LOG_DB_REPAIR_STARTED)
  else
    AddLog(LOG_DB_SCAN_STARTED);

  AppStateManager.PushState(esLibraryBusy);

  FIsScanning    := True;
  FScanIsFull    := FullRebuild;
  FScannerThread := TLibraryScannerThread.Create(FCriticalSection, @DoScanProgress,
                        FScanFolders, FTracks, not FullRebuild);

  FScannerThread.OnTerminate := @HandleScannerFinished;
  FScannerThread.Start;
end;

procedure TLibraryManager.HandleScannerFinished(Sender: TObject);

  // Says WHY a library folder is unavailable, so a disconnected
  // drive or a changed drive letter is easy to recognise in the log
  function UnavailableReason(const AFolder: string): string;
  var
    Drive: string;
  begin
    Drive := ExtractFileDrive(AFolder);
    if (Drive <> '') and IsDriveRootMissing(AFolder) then
      Result := SafeFormat(FMT_LOG_REASON_DRIVE_MISSING, [Drive])
    else
      Result := LOG_REASON_FOLDER_MISSING;
  end;

var
  I: integer;
  LHasChanges   : boolean;
  DeadScanner   : TLibraryScannerThread;
  OldTrackCount, NewTrackCount: Integer;
  TracksAdded, TracksModified, TracksDeleted: Integer;
  ScanFailed    : boolean;
  SavedRecs     : TTrackList;
  OldRec, NewRec, SavedRec: PTrackInfo;
begin
  if not FIsScanning then
    Exit;

  ScanFailed := False;
  FLastScanHadUnavailableRoots := False;
  if Sender is TLibraryScannerThread then
    FTerminatingScanner := TLibraryScannerThread(Sender);
  try
  try
    LHasChanges    := False;
    TracksAdded    := 0;
    TracksModified := 0;
    TracksDeleted  := 0;

    if not (Sender is TLibraryScannerThread) then
      Exit;
    DeadScanner := TLibraryScannerThread(Sender);

    if FScannerThread = DeadScanner then
      FScannerThread := nil;

    if Assigned(DeadScanner) then
    begin
      FCriticalSection.Enter;
      try
        OldTrackCount  := FTracks.Count;
        NewTrackCount  := DeadScanner.ScannedTracks.Count;
        TracksAdded    := DeadScanner.TracksAdded;
        TracksModified := DeadScanner.TracksModified;

        // An aborted scan never replaces the library. Its partial
        // results are disposed below (LHasChanges stays False).
        if DeadScanner.ScanFailed or Assigned(DeadScanner.FatalException) then
        begin
          ScanFailed := True;
        end
        else if DeadScanner.HasChanges or (OldTrackCount <> NewTrackCount) or
                (FScanIsFull and not FWorksKnown) then
        begin
          // (a rebuild for the works takes the new records also when nothing
          // else differs: the work is what was read anew)
          FIsDirty            := True;
          LHasChanges         := True;
        end;

        // Virtual folders (.aullink) found by the scan. A change (also only
        // in the links) is saved and rebuilds the tree.
        if not ScanFailed then
        begin
          try
            if MergeScannedLinks(DeadScanner) then
            begin
              FIsDirty    := True;
              LHasChanges := True;
            end;
          except
            // Keep the current links (the swap is the last step of the merge)
          end;
        end;

        if LHasChanges then
        begin
          // Keep a copy of the records that were updated while
          // the scan ran (the scanner may hold their old version)
          SavedRecs := TTrackList.Create;
          try
            for I := 0 to FUpdatedDuringScan.Count - 1 do
            begin
              OldRec := FindTrack(FUpdatedDuringScan[I]);
              if Assigned(OldRec) then
                SavedRecs.Add(OldRec^);
            end;

            for I := 0 to FTracks.Count - 1 do
              if Assigned(FTracks[I]) then
                Dispose(PTrackInfo(FTracks[I]));

            FTracks.Clear;
            FTracks.Capacity := 0;
            ClearCaches;

            // Into this thread's memory, the texts that repeat as one
            // string, as after loading the database (without it a repair
            // would leave the library at twice its size until the next start)
            TakeOverScannedTracks(DeadScanner.ScannedTracks, FTracks);
            DeadScanner.ScannedTracks.Clear;
            DeadScanner.ScannedTracks.Capacity := 0;

            RebuildTrackDictionary;

            // Put the updated records back (only for files that still exist in
            // the new list)
            for I := 0 to SavedRecs.Count - 1 do
            begin
              SavedRec := SavedRecs[I];
              NewRec   := FindTrack(SavedRec^.FilePath);
              if Assigned(NewRec) then
                NewRec^ := SavedRec^;
            end;

            // Files whose tags another program changed: rating and plays go
            // along to the key of the new tags. Not for a record that was
            // edited here meanwhile - that edit moved them itself.
            if Assigned(UserStatsManager) then
              for I := 0 to High(DeadScanner.StatsMoves) do
                if FUpdatedDuringScan.IndexOf(DeadScanner.StatsMoves[I].FilePath) < 0 then
                  UserStatsManager.MigrateStats(DeadScanner.StatsMoves[I].OldPrimary,
                    DeadScanner.StatsMoves[I].OldFallback, DeadScanner.StatsMoves[I].NewPrimary);
          finally
            SavedRecs.Free;  // disposes the copies
          end;
        end
        else
        begin
          for I := 0 to DeadScanner.ScannedTracks.Count - 1 do
            if Assigned(DeadScanner.ScannedTracks[I]) then
              Dispose(PTrackInfo(DeadScanner.ScannedTracks[I]));

          DeadScanner.ScannedTracks.Clear;
        end;

        FUpdatedDuringScan.Clear;
      finally
        FCriticalSection.Leave;
      end;

      // Library folders that could not be reached (for the "(not available)"
      // label of network folders, see IsRootAvailable)
      FCriticalSection.Enter;
      try
        FUnavailableRoots.Clear;
        if Assigned(DeadScanner.RootsLostDuringScan) then
          FUnavailableRoots.AddStrings(DeadScanner.RootsLostDuringScan);
        if Assigned(DeadScanner.RootsOfflineAtStart) then
          FUnavailableRoots.AddStrings(DeadScanner.RootsOfflineAtStart);
      finally
        FCriticalSection.Leave;
      end;

      // Report scan folders that went offline during the scan
      FLastScanHadUnavailableRoots :=
        (Assigned(DeadScanner.RootsLostDuringScan) and (DeadScanner.RootsLostDuringScan.Count > 0)) or
        (Assigned(DeadScanner.RootsOfflineAtStart) and (DeadScanner.RootsOfflineAtStart.Count > 0));

      // A rebuild that read every folder knows the work of every track
      if FScanIsFull and (not ScanFailed) and (not FLastScanHadUnavailableRoots) and (not FWorksKnown) then
      begin
        FWorksKnown := True;
        FIsDirty    := True;
      end;

      if Assigned(DeadScanner.RootsLostDuringScan) then
        for I := 0 to DeadScanner.RootsLostDuringScan.Count - 1 do
          AddWarning(SafeFormat(FMT_LOG_LIB_ROOT_LOST, [DeadScanner.RootsLostDuringScan[I],
                     UnavailableReason(DeadScanner.RootsLostDuringScan[I])]));

      if Assigned(DeadScanner.RootsOfflineAtStart) then
        for I := 0 to DeadScanner.RootsOfflineAtStart.Count - 1 do
          AddWarning(SafeFormat(FMT_LOG_LIB_ROOT_OFFLINE, [DeadScanner.RootsOfflineAtStart[I],
                     UnavailableReason(DeadScanner.RootsOfflineAtStart[I])]));

      if DeadScanner.ThumbsRemoved > 0 then
        AddLogMeasure(SafeFormat(FMT_LOG_LIB_THUMBS_REMOVED, [DeadScanner.ThumbsRemoved]));

      // What the scan found of tag saves that did not end
      if Assigned(DeadScanner.AsideNotes) then
      begin
        for I := 0 to DeadScanner.AsideNotes.Count - 1 do
          case PtrInt(DeadScanner.AsideNotes.Objects[I]) of
            ASIDE_PUT_BACK:
              AddWarning(SafeFormat(FMT_LOG_LIB_ASIDE_BACK, [DeadScanner.AsideNotes[I]]));
            ASIDE_NOT_PUT_BACK:
              AddWarning(SafeFormat(FMT_LOG_LIB_ASIDE_FAILED, [DeadScanner.AsideNotes[I]]));
          else
            AddLog(SafeFormat(FMT_LOG_LIB_ASIDE_LEFT, [DeadScanner.AsideNotes[I]]));
          end;
        if DeadScanner.AsideUnlisted > 0 then
          AddLog(SafeFormat(FMT_LOG_LIB_ASIDE_MORE, [DeadScanner.AsideUnlisted]));
      end;

      // DeadScanner is freed later via QueueAsyncCall: the thread instance is
      // never destroyed inside its own OnTerminate (Synchronize) call
      CleanupFinishedScanner(0);
      FFinishedScanner := DeadScanner;
      if Assigned(Application) then
        Application.QueueAsyncCall(@CleanupFinishedScanner, 0);
    end;

  finally
    FIsScanning := False;
    AppStateManager.PopState(esLibraryBusy);
  end;

  if ScanFailed then
  begin
    // Report the aborted scan; the library is left untouched
    AddLog(LOG_LIB_SCAN_ABORTED, FStartTick, False, True);
  end
  else if LHasChanges then
  begin
    TracksDeleted := OldTrackCount - NewTrackCount + TracksAdded;

    AddLog(SafeFormat(FMT_LOG_SCAN_CHANGES,
                     [NewTrackCount, TracksAdded, TracksModified, TracksDeleted],
                     FMT_LOG_SCAN_CHANGES), FStartTick);

    Application.QueueAsyncCall(@ExecuteAsyncSave, 0);

    if Assigned(FOnDatabaseChanged) then
      FOnDatabaseChanged(Self);
  end
  else
  begin
    AddLog(SafeFormat(FMT_LOG_SCAN_NO_CHANGES,
                     [NewTrackCount],
                     FMT_LOG_SCAN_NO_CHANGES), FStartTick);
  end;

  if Assigned(FOnScanDone) then
    FOnScanDone(Self, LHasChanges);

  TryDispatchPendingQueue;

  finally
    FTerminatingScanner := nil;
    // Re-queue the deferred cleanup in case an async call already fired (and
    // skipped) while this handler was still running
    if Assigned(FFinishedScanner) and Assigned(Application) then
      Application.QueueAsyncCall(@CleanupFinishedScanner, 0);
  end;
end;

procedure TLibraryManager.RebuildTrackDictionary;
var
  I: integer;
  Track: PTrackInfo;
begin
  FTrackDict.Sorted := False;
  FTrackDict.BeginUpdate;
  try
    FTrackDict.Clear;
    FTrackDict.Capacity := FTracks.Count;

    for I := 0 to FTracks.Count - 1 do
    begin
      Track := PTrackInfo(FTracks[I]);
      FTrackDict.AddObject(Track^.FilePath, TObject(Track));
    end;
  finally
    FTrackDict.Sorted := True;
    FTrackDict.EndUpdate;
  end;
end;

procedure TLibraryManager.ExecuteAsyncSave(Data: PtrInt);
begin
  SaveDatabase;
end;

function TLibraryManager.FindTrack(const APath: string): PTrackInfo;
var
  Idx: integer;
begin
  Result := nil;
  if APath = '' then
    Exit;

  FCriticalSection.Enter;
  try
    if Pos('/', APath) > 0 then
      Idx := FTrackDict.IndexOf(SetDirSeparators(APath))
    else
      Idx := FTrackDict.IndexOf(APath);

    if Idx >= 0 then
      Result := PTrackInfo(FTrackDict.Objects[Idx]);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetTracksByQuery(const Query: string; ATracks: TTrackList; ASort: Boolean = True);
var
  I: integer;
  Track: PTrackInfo;
  UStats: PUserTrackStats;
  ParsedConditions: TQueryConditionArray;
  NeedsStats: Boolean;
begin
  ATracks.Clear;
  if Trim(Query) = '' then
    Exit;

  ParsedConditions := ParseQuery(Query);
  if Length(ParsedConditions) = 0 then
    Exit;

  NeedsStats := False;
  for I := 0 to High(ParsedConditions) do
  begin
    if ParsedConditions[I].TagID in [tiRating, tiFavorite, tiPlayCount, tiLastPlayed] then
    begin
      NeedsStats := True;
      Break;
    end;
  end;

  FCriticalSection.Enter;
  try
    for I := 0 to FTracks.Count - 1 do
    begin
      Track  := PTrackInfo(FTracks[I]);
      UStats := nil;

      if NeedsStats and Assigned(UserStatsManager) then
      begin
        UStats := UserStatsManager.PeekStats(Track^.PrimaryFingerprint);
        if (not Assigned(UStats)) and (Track^.FallbackFingerprint <> '') then
          UStats := UserStatsManager.PeekStats(Track^.FallbackFingerprint);
      end;

      if EvaluateTrack(ParsedConditions, Track, UStats) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;

  // Copies, so sorted after the lock is released
  if ASort then
    ATracks.Sort(@CompareTrackInfo);
end;

function TLibraryManager.NeedsRebuildForWorks: Boolean;
begin
  FCriticalSection.Enter;
  try
    Result := (not FWorksKnown) and (FTracks.Count > 0);
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.GetLoadSummary: string;
begin
  Result := SafeFormat(FMT_LOG_DB_LOADED_DETAIL,
    [FTracks.Count,
     FLoadReadMs div 1000,  FLoadReadMs mod 1000,
     FLoadParseMs div 1000, FLoadParseMs mod 1000,
     FLoadDictMs div 1000,  FLoadDictMs mod 1000]);
end;

procedure TLibraryManager.UpdateRecord(const UpdatedData: TTrackInfo);
var
  Track: PTrackInfo;
  ParsedYear: Integer;
  OldPrimary, OldFallback: string;
begin
  FCriticalSection.Enter;
  try
    Track := FindTrack(UpdatedData.FilePath);

    if Assigned(Track) then
    begin
      OldPrimary  := Track^.PrimaryFingerprint;
      OldFallback := Track^.FallbackFingerprint;

      // ExcludeTrailingPathDelimiter(ExtractFileDir(...)), so FolderDir
      // never gains a trailing backslash after a tag edit
      Track^.FolderDir    := ExcludeTrailingPathDelimiter(ExtractFileDir(Track^.FilePath));
      Track^.FileNameOnly := ExtractFileName(Track^.FilePath);

      if Trim(UpdatedData.Title) <> '' then
        Track^.Title := Trim(UpdatedData.Title)
      else
        Track^.Title := Track^.FileNameOnly;

      Track^.Artist := NormalizeSemicolons(UpdatedData.Artist);
      if Track^.Artist = '' then
        Track^.Artist := LBL_UNKNOWN_ARTIST;

      Track^.AlbumArtist := NormalizeSemicolons(UpdatedData.AlbumArtist);
      if Track^.AlbumArtist = '' then
        Track^.AlbumArtist := Track^.Artist;

      Track^.Album := NormalizeSemicolons(Trim(UpdatedData.Album));
      if Track^.Album = '' then
        Track^.Album := LBL_UNKNOWN_ALBUM;

      Track^.Genre       := NormalizeSemicolons(UpdatedData.Genre);
      Track^.Composer    := NormalizeSemicolons(UpdatedData.Composer);
      Track^.Performer   := NormalizeSemicolons(UpdatedData.Performer);
      Track^.Work        := Trim(UpdatedData.Work);
      Track^.DateStr     := Trim(UpdatedData.DateStr);

      ParsedYear := StrToIntDef(Copy(Track^.DateStr, 1, 4), 0);
      if ParsedYear > 0 then
        Track^.Year := ParsedYear
      else if UpdatedData.Year > 0 then
        Track^.Year := UpdatedData.Year
      else
        Track^.Year := 0;

      Track^.TrackNumber := UpdatedData.TrackNumber;
      Track^.DiscNumber  := UpdatedData.DiscNumber;
      Track^.Comment     := UpdatedData.Comment;

      if UpdatedData.LastModified > 0 then
        Track^.LastModified := UpdatedData.LastModified;
      if UpdatedData.FileSize > 0 then
        Track^.FileSize := UpdatedData.FileSize;

      Track^.CleanTitle       := SearchForm(Track^.Title);
      Track^.CleanArtist      := SearchForm(Track^.Artist);
      Track^.CleanAlbumArtist := SearchForm(Track^.AlbumArtist);
      Track^.CleanAlbum       := SearchForm(Track^.Album);
      Track^.CleanGenre       := SearchForm(Track^.Genre);
      Track^.CleanComposer    := SearchForm(Track^.Composer);
      Track^.CleanPerformer   := SearchForm(Track^.Performer);
      Track^.CleanFolder      := SearchForm(Track^.FolderDir);

      if Assigned(UserStatsManager) then
      begin
        UserStatsManager.TrackFingerprints(Track^.Artist, Track^.AlbumArtist, Track^.Album, Track^.Title,
          Track^.CleanArtist, Track^.CleanAlbumArtist, Track^.CleanAlbum, Track^.CleanTitle,
          Track^.PrimaryFingerprint, Track^.FallbackFingerprint);

        UserStatsManager.MigrateStats(OldPrimary, OldFallback, Track^.PrimaryFingerprint);
      end;

      ClearCaches;
      FIsDirty := True;
      JournalTrack(Track);

      // The running scan may already hold the old record
      if FIsScanning then
        FUpdatedDuringScan.Add(Track^.FilePath);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.TryGetTrack(const APath: string; out ATrack: TTrackInfo): Boolean;
var
  Track: PTrackInfo;
begin
  ATrack := Default(TTrackInfo);
  FCriticalSection.Enter;
  try
    Track  := FindTrack(APath);
    Result := Assigned(Track);
    if Result then
      ATrack := Track^;
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.SnapshotTracks: TTrackInfoArray;
var
  I, N: Integer;
begin
  Result := nil;
  FCriticalSection.Enter;
  try
    SetLength(Result, FTracks.Count);
    N := 0;
    for I := 0 to FTracks.Count - 1 do
      if Assigned(FTracks[I]) then
      begin
        Result[N] := PTrackInfo(FTracks[I])^;
        Inc(N);
      end;
    SetLength(Result, N);
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.AnyTrackMissingReplayGain(AFiles: TStrings): Boolean;
var
  I: Integer;
  Track: PTrackInfo;
begin
  Result := False;
  if not Assigned(AFiles) then
    Exit;
  FCriticalSection.Enter;
  try
    for I := 0 to AFiles.Count - 1 do
    begin
      Track := FindTrack(AFiles[I]);
      if Assigned(Track) and (not Track^.HasReplayGain) then
        Exit(True);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.SetReplayGainFlag(const APath: string; AHasReplayGain: Boolean;
  AFileTime: Int64; AFileSize: Int64): Boolean;
var
  Track: PTrackInfo;
  Changed: Boolean;
begin
  FCriticalSection.Enter;
  try
    Track  := FindTrack(APath);
    Result := Assigned(Track);
    if not Result then
      Exit;

    Changed := False;
    if Track^.HasReplayGain <> AHasReplayGain then
    begin
      Track^.HasReplayGain := AHasReplayGain;
      Changed := True;
    end;

    // The date and size the scanner will see, so the next scan does not take
    // AulumicNS's own save for a change
    if (AFileTime > 0) and
       ((Track^.LastModified <> AFileTime) or (Track^.FileSize <> AFileSize)) then
    begin
      Track^.LastModified := AFileTime;
      Track^.FileSize     := AFileSize;
      Changed := True;
    end;
    if Changed then
    begin
      FIsDirty := True;
      JournalTrack(Track);
      // The running scan may already hold the old record
      if FIsScanning then
        FUpdatedDuringScan.Add(Track^.FilePath);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.SetReplayGainFlags(AFiles: TStrings; AHasReplayGain: Boolean): Integer;
var
  I: Integer;
  Track: PTrackInfo;
begin
  Result := 0;
  if not Assigned(AFiles) then
    Exit;
  FCriticalSection.Enter;
  FJournal.BeginBatch;
  try
    for I := 0 to AFiles.Count - 1 do
    begin
      Track := FindTrack(AFiles[I]);
      if Assigned(Track) and (Track^.HasReplayGain <> AHasReplayGain) then
      begin
        Track^.HasReplayGain := AHasReplayGain;
        JournalTrack(Track);
        if FIsScanning then
          FUpdatedDuringScan.Add(Track^.FilePath);
        Inc(Result);
      end;
    end;
    if Result > 0 then
      FIsDirty := True;
  finally
    FJournal.EndBatch;
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.ClearReplayGainForAlbums(AAlbums: TStrings): Integer;
var
  I: Integer;
  Track: PTrackInfo;
begin
  Result := 0;
  if (not Assigned(AAlbums)) or (AAlbums.Count = 0) then
    Exit;
  FCriticalSection.Enter;
  FJournal.BeginBatch;
  try
    for I := 0 to FTracks.Count - 1 do
    begin
      Track := PTrackInfo(FTracks[I]);
      if Assigned(Track) and Track^.HasReplayGain and (AAlbums.IndexOf(Track^.Album) >= 0) then
      begin
        Track^.HasReplayGain := False;
        JournalTrack(Track);
        if FIsScanning then
          FUpdatedDuringScan.Add(Track^.FilePath);
        Inc(Result);
      end;
    end;
    if Result > 0 then
      FIsDirty := True;
  finally
    FJournal.EndBatch;
    FCriticalSection.Leave;
  end;
end;

function TLibraryManager.ToggleAlbumFavorite(const AAlbumArtist, AAlbum, ATitle: string): Boolean;
var
  Fingerprint      : string;
  I                : Integer;
  Track            : PTrackInfo;
  TrackFingerprint : string;
  PlayFallback     : string;
  Stats            : PUserTrackStats;
begin
  Result := False;
  if not Assigned(UserStatsManager) then
    Exit;

  // The track the heart was clicked for: its key from the tags, and - when
  // the library has it - the second key of its record
  Fingerprint  := UserStatsManager.GenerateFingerprint(AAlbumArtist, AAlbum, ATitle);
  PlayFallback := '';

  FCriticalSection.Enter;
  try
    for I := 0 to FTracks.Count - 1 do
    begin
      Track := PTrackInfo(FTracks[I]);
      if Assigned(Track) and (Track^.PrimaryFingerprint = Fingerprint) then
      begin
        PlayFallback := Track^.FallbackFingerprint;
        Break;
      end;
    end;

    // 1. Its new state: the opposite of what is shown for it
    Stats  := UserStatsManager.PeekStatsOf(Fingerprint, PlayFallback);
    Result := not (Assigned(Stats) and Stats^.IsFavorite);
    UserStatsManager.SetFavoriteOf(Fingerprint, PlayFallback, Result);

    // 2. The other tracks of the album. On: 5 stars where a track has no
    // rating - a rating of 1 to 4 stars was given on purpose and stays.
    // Off: the favourites lose their 5 stars, the other ratings stay.
    for I := 0 to FTracks.Count - 1 do
    begin
      Track := PTrackInfo(FTracks[I]);
      if Assigned(Track) and
         SameText(Track^.AlbumArtist, AAlbumArtist) and
         SameText(Track^.Album, AAlbum) then
      begin
        TrackFingerprint := Track^.PrimaryFingerprint;
        if TrackFingerprint = '' then
          TrackFingerprint := UserStatsManager.GenerateFingerprint(
            Track^.AlbumArtist,
            Track^.Album,
            Track^.Title);
        if TrackFingerprint = Fingerprint then
          Continue;

        if Result then
        begin
          Stats := UserStatsManager.PeekStatsOf(TrackFingerprint, Track^.FallbackFingerprint);
          if Assigned(Stats) and (Stats^.Rating > 0) then
            Continue;
        end;
        UserStatsManager.SetFavoriteOf(TrackFingerprint, Track^.FallbackFingerprint, Result);
      end;
    end;
  finally
    FCriticalSection.Leave;
  end;

  // 3. Commit to disk immediately
  UserStatsManager.SaveToFile;
end;

function TLibraryManager.TrackStatsKeys(const APath: string; out APrimary, AFallback: string): Boolean;
var
  Track: PTrackInfo;
begin
  APrimary  := '';
  AFallback := '';
  FCriticalSection.Enter;
  try
    Track  := FindTrack(APath);
    Result := Assigned(Track) and (Track^.PrimaryFingerprint <> '');
    if Result then
    begin
      APrimary  := Track^.PrimaryFingerprint;
      AFallback := Track^.FallbackFingerprint;
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

procedure SaveAtSessionEnd(ACountPlay: TSessionEndStep; ALibrary: TLibraryManager;
  AStats: TUserStatsManager);
begin
  if Assigned(ACountPlay) then ACountPlay();
  if (ALibrary <> nil) and ALibrary.IsDirty then ALibrary.SaveDatabase;
  if (AStats <> nil) and AStats.IsDirty then AStats.SaveToFile;
end;

// Pops esLibraryBusy if FIsScanning was True when StopScan is called
procedure TLibraryManager.StopScan;
var
  WasScanning: Boolean;
begin
  WasScanning := FIsScanning;
  FIsScanning := False;

  if Assigned(FScannerThread) then
  begin
    FScannerThread.OnTerminate := nil;
    FScannerThread.Terminate;
    if WaitForSingleObject(FScannerThread.Handle, FScanStopWaitMs) = WAIT_OBJECT_0 then
    begin
      FScannerThread.WaitFor;
      TThread.RemoveQueuedEvents(FScannerThread);
      FreeAndNil(FScannerThread);
    end
    else
    begin
      { blocked by a drive that does not answer: its file access is aborted
        where Windows can, and it is left to end by itself. Its results are
        not taken over. }
      FScannerThread.Abandon;
      TThread.RemoveQueuedEvents(FScannerThread);
      CancelThreadFileAccess(FScannerThread);
      FAsideScanner  := FScannerThread;
      FScannerThread := nil;
    end;
  end;

  CleanupFinishedScanner(0);

  if WasScanning and Assigned(AppStateManager) then
    AppStateManager.PopState(esLibraryBusy);
end;

function TLibraryManager.ScannerLeftBehind: Boolean;
begin
  if Assigned(FAsideScanner) and
     (WaitForSingleObject(FAsideScanner.Handle, 0) = WAIT_OBJECT_0) then
  begin
    TThread.RemoveQueuedEvents(FAsideScanner);
    FreeAndNil(FAsideScanner);
  end;
  Result := Assigned(FAsideScanner);
end;

procedure TLibraryManager.DoScanProgress(const ScanMsg, CurrentFolder: string;
  TrackCount, TotalTracks: Integer);
begin
  if Assigned(FOnScanProgress) then
    FOnScanProgress(Self, ScanMsg, CurrentFolder, TrackCount, TotalTracks);
end;

procedure TLibraryManager.BeginShutdown;
begin
  FShuttingDown         := True;
  FPendingScanRequested := False;
end;

function TLibraryManager.IsScanning: boolean;
begin
  Result := FIsScanning;
end;

procedure TLibraryManager.ProcessPendingScans;
begin
  if FPendingScanRequested then
  begin
    FPendingScanRequested := False;
    QueueOrStartScan(FPendingScanFullRebuild, True);
  end;
end;

procedure TLibraryManager.GetTracksInFolder(const FolderDir: string; ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
  TargetDir: string;
begin
  ATracks.Clear;
  TargetDir := ExcludeTrailingPathDelimiter(FolderDir);
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxFolder, TargetDir);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if Track = nil then
        Continue;
      if SameText(ExcludeTrailingPathDelimiter(Track^.FolderDir), TargetDir) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.GetUniqueArtists(ResultList: TStrings);
begin
  FCriticalSection.Enter;
  try
    ValidateCaches;
    ResultList.Assign(FArtistSummaryCache);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetUniqueAlbums(ResultList: TStrings);
begin
  FCriticalSection.Enter;
  try
    ValidateCaches;
    ResultList.Assign(FAlbumSummaryCache);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetTracksByArtist(const ArtistName: string; ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxArtist, ArtistName);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if Track = nil then
        Continue;
      if ContainsDelimitedItem(Track^.AlbumArtist, ArtistName) or
         ContainsDelimitedItem(Track^.Artist, ArtistName) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.GetTracksByAlbum(const AlbumName: string; ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
  TargetAlb, TrackArt, CompositeStr: string;
begin
  ATracks.Clear;
  TargetAlb := Trim(AlbumName);
  if TargetAlb = '' then
    Exit;

  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxAlbum, TargetAlb);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if Track = nil then
        Continue;

      TrackArt := Trim(Track^.AlbumArtist);
      if TrackArt = '' then
        TrackArt := Trim(Track^.Artist);
      if TrackArt = '' then
        TrackArt := LBL_UNKNOWN_ARTIST;

      CompositeStr := Format('%s - %s', [TrackArt, Trim(Track^.Album)]);

      if SameText(CompositeStr, TargetAlb) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.GetUniqueGenres(ResultList: TStrings);
begin
  FCriticalSection.Enter;
  try
    ValidateCaches;
    ResultList.Assign(FGenreSummaryCache);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetTracksByGenre(const GenreName: string; ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxGenre, GenreName);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if Track = nil then
        Continue;
      if ContainsDelimitedItem(Track^.Genre, GenreName) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.GetAlbumsByArtist(const ArtistName: string;
  ResultList: TStrings);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
  TempList: TStringList;
  AAlbum: string;
begin
  TempList            := TStringList.Create;
  TempList.Sorted     := True;
  TempList.Duplicates := dupIgnore;
  // TempList is freed in the try..finally
  try
    FCriticalSection.Enter;
    try
      Hits := TrackCandidates(FIdxArtist, ArtistName);
      if Hits <> nil then
      for K := 0 to Hits.Count - 1 do
      begin
        I := PtrInt(Hits[K]);
        if I >= FTracks.Count then
          Continue;
        Track := PTrackInfo(FTracks[I]);
        if Track = nil then
          Continue;
        if ContainsDelimitedItem(Track^.AlbumArtist, ArtistName) or
           ContainsDelimitedItem(Track^.Artist, ArtistName) then
        begin
          AAlbum := Trim(Track^.Album);
          if AAlbum = '' then
            AAlbum := LBL_UNKNOWN_ALBUM;
          TempList.Add(AAlbum);
        end;
      end;
    finally
      FCriticalSection.Leave;
    end;
    ResultList.Assign(TempList);
  finally
    TempList.Free;
  end;
end;

procedure TLibraryManager.GetAlbumsByGenre(const GenreName: string;
  ResultList: TStrings);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
  TempList: TStringList;
  AAlbum: string;
begin
  TempList            := TStringList.Create;
  TempList.Sorted     := True;
  TempList.Duplicates := dupIgnore;
  // TempList is freed in the try..finally
  try
    FCriticalSection.Enter;
    try
      Hits := TrackCandidates(FIdxGenre, GenreName);
      if Hits <> nil then
      for K := 0 to Hits.Count - 1 do
      begin
        I := PtrInt(Hits[K]);
        if I >= FTracks.Count then
          Continue;
        Track := PTrackInfo(FTracks[I]);
        if Track = nil then
          Continue;
        if ContainsDelimitedItem(Track^.Genre, GenreName) then
        begin
          AAlbum := Trim(Track^.Album);
          if AAlbum = '' then
            AAlbum := LBL_UNKNOWN_ALBUM;
          TempList.Add(AAlbum);
        end;
      end;
    finally
      FCriticalSection.Leave;
    end;
    ResultList.Assign(TempList);
  finally
    TempList.Free;
  end;
end;

procedure TLibraryManager.GetTracksByArtistAndAlbum(const ArtistName, AlbumName: string;
  ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
  Alb: string;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxArtist, ArtistName);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if Track = nil then
        Continue;
      Alb   := Trim(Track^.Album);
      if Alb = '' then
        Alb := LBL_UNKNOWN_ALBUM;
      if (ContainsDelimitedItem(Track^.AlbumArtist, ArtistName) or
          ContainsDelimitedItem(Track^.Artist, ArtistName)) and
         SameText(Alb, Trim(AlbumName)) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.GetTracksByGenreAndAlbum(const GenreName, AlbumName: string;
  ATracks: TTrackList);
var
  I: integer;
  Track: PTrackInfo;
  Hits: TFPList;
  K: Integer;
  Alb: string;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxGenre, GenreName);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if Track = nil then
        Continue;
      Alb   := Trim(Track^.Album);
      if Alb = '' then
        Alb := LBL_UNKNOWN_ALBUM;
      if ContainsDelimitedItem(Track^.Genre, GenreName) and
         SameText(Alb, Trim(AlbumName)) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

// Whether a track belongs to a name of the Composers group
function ComposerHas(Track: PTrackInfo; const AName: string): Boolean;
begin
  if Trim(Track^.Composer) = '' then
    Result := SameText(Trim(AName), LBL_UNKNOWN_COMPOSER)
  else
    Result := ContainsDelimitedItem(Track^.Composer, Trim(AName));
end;

// The album of a track as a composer's node lists it: "Artist - Album" (the
// album artist, else the artist)
function ComposerAlbumOf(Track: PTrackInfo): string;
var
  Art, Alb: string;
begin
  Alb := Trim(Track^.Album);
  if Alb = '' then
    Alb := LBL_UNKNOWN_ALBUM;
  Art := Trim(Track^.AlbumArtist);
  if Art = '' then
    Art := Trim(Track^.Artist);
  if Art = '' then
    Art := LBL_UNKNOWN_ARTIST;
  Result := Art + ' - ' + Alb;
end;

procedure TLibraryManager.GetUniqueComposers(ResultList: TStrings);
begin
  FCriticalSection.Enter;
  try
    ValidateCaches;
    ResultList.Assign(FComposerSummaryCache);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetTracksByComposer(const AComposer: string; ATracks: TTrackList);
var
  I, K: Integer;
  Track: PTrackInfo;
  Hits: TFPList;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxComposer, AComposer);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if (Track <> nil) and ComposerHas(Track, AComposer) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.GetAlbumsByComposer(const AComposer: string; ResultList: TStrings);
var
  I, K: Integer;
  Track: PTrackInfo;
  Hits: TFPList;
  Names: TNameSet;
  Sorted: TStringList;
begin
  Names := TNameSet.Create(1024);
  Sorted := TStringList.Create;
  try
    Sorted.Sorted        := True;
    Sorted.Duplicates    := dupIgnore;
    Sorted.CaseSensitive := False;
    FCriticalSection.Enter;
    try
      Hits := TrackCandidates(FIdxComposer, AComposer);
      if Hits <> nil then
      for K := 0 to Hits.Count - 1 do
      begin
        I := PtrInt(Hits[K]);
        if I >= FTracks.Count then
          Continue;
        Track := PTrackInfo(FTracks[I]);
        if (Track <> nil) and ComposerHas(Track, AComposer) then
          Names.Note(ComposerAlbumOf(Track));
      end;
    finally
      FCriticalSection.Leave;
    end;
    // Only the distinct names go into the language-aware sorted list
    Names.AddTo(Sorted);
    ResultList.Assign(Sorted);
  finally
    Sorted.Free;
    Names.Free;
  end;
end;

procedure TLibraryManager.GetComposersOfTracks(ATracks: TTrackList; ResultList: TStrings);
var
  I: Integer;
  Names: TNameSet;
  Sorted: TStringList;
begin
  Names := TNameSet.Create(ATracks.Count);
  Sorted := TStringList.Create;
  try
    Sorted.Sorted        := True;
    Sorted.Duplicates    := dupIgnore;
    Sorted.CaseSensitive := False;
    for I := 0 to ATracks.Count - 1 do
      Names.NoteItems(ATracks[I]^.Composer);
    Names.AddTo(Sorted);
    ResultList.Assign(Sorted);
  finally
    Sorted.Free;
    Names.Free;
  end;
end;

procedure TLibraryManager.GetTracksByComposerAndAlbum(const AComposer, AAlbum: string;
  ATracks: TTrackList);
var
  I, K: Integer;
  Track: PTrackInfo;
  Hits: TFPList;
begin
  ATracks.Clear;
  FCriticalSection.Enter;
  try
    Hits := TrackCandidates(FIdxComposer, AComposer);
    if Hits <> nil then
    for K := 0 to Hits.Count - 1 do
    begin
      I := PtrInt(Hits[K]);
      if I >= FTracks.Count then
        Continue;
      Track := PTrackInfo(FTracks[I]);
      if (Track <> nil) and ComposerHas(Track, AComposer) and
         SameText(ComposerAlbumOf(Track), Trim(AAlbum)) then
        ATracks.Add(Track^);
    end;
  finally
    FCriticalSection.Leave;
  end;
  // Copies, so sorted after the lock is released
  ATracks.Sort(@CompareTrackInfo);
end;

procedure TLibraryManager.ClearCaches;

  // Empty, and a sorted list again: TNameSet.AddTo fills an empty sorted
  // list in one piece and leaves it marked as unsorted (the names are in
  // order, but a list cannot be told so without sorting itself again). An
  // empty list is sorted at once.
  procedure Reset(AList: TStringList);
  begin
    AList.Clear;
    AList.Capacity := 0;
    AList.Sorted := True;
  end;

begin
  Reset(FArtistSummaryCache);
  Reset(FGenreSummaryCache);
  Reset(FComposerSummaryCache);
  Reset(FAlbumSummaryCache);

  ClearFolderIndex;
  ClearTrackIndex;

  FCachesValid := False;
  if FChangeCount = High(Integer) then FChangeCount := 0 else Inc(FChangeCount);
end;

function NewTrackIndexList: TStringList;
begin
  Result := TStringList.Create;
  Result.CaseSensitive := True;      // the names are stored in lower case
  Result.UseLocale := False;
  Result.Sorted := True;
  Result.OwnsObjects := True;        // the TFPList of each name
end;

procedure TLibraryManager.ClearTrackIndex;
begin
  FIdxFolder.Clear;
  FIdxArtist.Clear;
  FIdxGenre.Clear;
  FIdxComposer.Clear;
  FIdxAlbum.Clear;
  FTrackIndexValid := False;
end;

// The album of a track as the Albums category names it
function AlbumCompositeOf(Track: PTrackInfo): string;
var
  TrackArt: string;
begin
  TrackArt := Trim(Track^.AlbumArtist);
  if TrackArt = '' then
    TrackArt := Trim(Track^.Artist);
  if TrackArt = '' then
    TrackArt := LBL_UNKNOWN_ARTIST;
  Result := Format('%s - %s', [TrackArt, Trim(Track^.Album)]);
end;

// Called under FCriticalSection.
//
// The tracks of an album follow each other and share the strings of their
// tags (one string per distinct text in the library), so most tracks have the
// very same folder, artist, genre, composer and album strings as the track
// before. Each tag therefore remembers the lists its last string led to
// (TTagMemo): for the next track the look-up is a pointer comparison, and
// lower-casing, splitting and searching the index run once per album instead
// of once per track.
procedure TLibraryManager.ValidateTrackIndex;
type
  TTagMemo = record
    Valid: Boolean;
    Raw: Pointer;                 // the string the lists were found for
    Lists: array of TFPList;      // the lists of its names
  end;
var
  I: Integer;
  Track: PTrackInfo;
  MFolder, MAlbumArtist, MArtist, MGenre, MComposer: TTagMemo;
  // the album's name is made of three tags
  MAlbum: TTagMemo;
  AlbumArt, AlbumArtist2: Pointer;

  function ListOf(AIndex: TStringList; const AName: string): TFPList;
  var
    Idx: Integer;
    Key: string;
  begin
    Key := LowerCase(AName);
    if AIndex.Find(Key, Idx) then
      Result := TFPList(AIndex.Objects[Idx])
    else
    begin
      Result := TFPList.Create;
      AIndex.AddObject(Key, Result);
    end;
  end;

  procedure Keep(var M: TTagMemo; L: TFPList);
  begin
    SetLength(M.Lists, Length(M.Lists) + 1);
    M.Lists[High(M.Lists)] := L;
  end;

  // The track goes into the lists of the memo
  // (a track named twice in one tag is listed once)
  procedure AddTo(const M: TTagMemo);
  var
    K: Integer;
    L: TFPList;
  begin
    for K := 0 to High(M.Lists) do
    begin
      L := M.Lists[K];
      if (L.Count = 0) or (PtrUInt(L.Last) <> PtrUInt(I)) then
        L.Add(Pointer(PtrInt(I)));
    end;
  end;

  function Same(var M: TTagMemo; const ARaw: string): Boolean;
  begin
    Result := M.Valid and (M.Raw = Pointer(ARaw));
    if Result then Exit;
    M.Valid := True;
    M.Raw := Pointer(ARaw);
    SetLength(M.Lists, 0);
  end;

  // One name
  procedure Put(var M: TTagMemo; AIndex: TStringList; const AName: string);
  begin
    if not Same(M, AName) then
      Keep(M, ListOf(AIndex, AName));
    AddTo(M);
  end;

  // The items of a tag as ContainsDelimitedItem sees them: separated by
  // ';', trimmed; an empty tag stands for both "unknown" names (or, with
  // AUnknown, for that one name)
  procedure PutItems(var M: TTagMemo; AIndex: TStringList; const ARaw: string; const AUnknown: string = '');
  var
    Rem, S: string;
    P: Integer;
  begin
    if not Same(M, ARaw) then
    begin
      Rem := Trim(ARaw);
      if Rem = '' then
      begin
        if AUnknown <> '' then
          Keep(M, ListOf(AIndex, AUnknown))
        else
        begin
          Keep(M, ListOf(AIndex, LBL_UNKNOWN_ARTIST));
          Keep(M, ListOf(AIndex, LBL_UNKNOWN_GENRE));
        end;
      end
      else
        repeat
          P := Pos(';', Rem);
          if P > 0 then
          begin
            S := Trim(Copy(Rem, 1, P - 1));
            Rem := Trim(Copy(Rem, P + 1, Length(Rem)));
          end
          else
          begin
            S := Trim(Rem);
            Rem := '';
          end;
          if S <> '' then
            Keep(M, ListOf(AIndex, S));
        until P = 0;
    end;
    AddTo(M);
  end;

begin
  if FTrackIndexValid and (FTrackIndexCount = FTracks.Count) then
    Exit;
  ClearTrackIndex;
  MFolder := Default(TTagMemo);
  MAlbumArtist := Default(TTagMemo);
  MArtist := Default(TTagMemo);
  MGenre := Default(TTagMemo);
  MComposer := Default(TTagMemo);
  MAlbum := Default(TTagMemo);
  AlbumArt := nil;
  AlbumArtist2 := nil;
  for I := 0 to FTracks.Count - 1 do
  begin
    Track := PTrackInfo(FTracks[I]);
    if Track = nil then
      Continue;
    if not Same(MFolder, Track^.FolderDir) then
      Keep(MFolder, ListOf(FIdxFolder, ExcludeTrailingPathDelimiter(Track^.FolderDir)));
    AddTo(MFolder);
    PutItems(MAlbumArtist, FIdxArtist, Track^.AlbumArtist);
    PutItems(MArtist, FIdxArtist, Track^.Artist);
    PutItems(MGenre, FIdxGenre, Track^.Genre);
    PutItems(MComposer, FIdxComposer, Track^.Composer, LBL_UNKNOWN_COMPOSER);
    // the album as the Albums category names it: of the album, the album
    // artist and the artist
    if not (MAlbum.Valid and (MAlbum.Raw = Pointer(Track^.Album)) and
            (AlbumArt = Pointer(Track^.AlbumArtist)) and (AlbumArtist2 = Pointer(Track^.Artist))) then
    begin
      MAlbum.Valid := True;
      MAlbum.Raw := Pointer(Track^.Album);
      AlbumArt := Pointer(Track^.AlbumArtist);
      AlbumArtist2 := Pointer(Track^.Artist);
      SetLength(MAlbum.Lists, 0);
      Keep(MAlbum, ListOf(FIdxAlbum, AlbumCompositeOf(Track)));
    end;
    AddTo(MAlbum);
  end;
  FTrackIndexCount := FTracks.Count;
  FTrackIndexValid := True;
end;
// The indices into FTracks of the tracks that may belong to AName (nil:
// none). Called under FCriticalSection; the caller tests each one.
function TLibraryManager.TrackCandidates(AIndex: TStringList; const AName: string): TFPList;
var
  Idx: Integer;
begin
  ValidateTrackIndex;
  if AIndex.Find(LowerCase(Trim(AName)), Idx) then
    Result := TFPList(AIndex.Objects[Idx])
  else
    Result := nil;
end;

procedure TLibraryManager.ClearFolderIndex;
begin
  FFolderIndex.Clear; // OwnsObjects: frees the child lists
  FFolderIndexValid := False;
end;

// Builds the folder tree of the library from the tracks' folders (and the
// virtual folders that point to music). Called under FCriticalSection.
procedure TLibraryManager.ValidateFolderIndex;
var
  Roots: TStringList;

  function ChildrenAt(AIdx: Integer): TStringList;
  begin
    Result := TStringList(FFolderIndex.Objects[AIdx]);
  end;

  function AddFolder(const ADir: string): Integer;
  var
    Children: TStringList;
  begin
    Children               := TStringList.Create;
    Children.Sorted        := True;
    Children.Duplicates    := dupIgnore;
    Children.CaseSensitive := False;
    Children.UseLocale     := False;
    Result := FFolderIndex.AddObject(ADir, Children);
  end;

  // Adds ADir and every folder above it, up to its library root (stops as
  // soon as a folder is already known: everything above it is too)
  procedure AddFolderChain(const ADir: string);
  var
    D, P: string;
    Idx: Integer;
    Existed: Boolean;
  begin
    D := ExcludeTrailingPathDelimiter(ADir);
    if (D = '') or FFolderIndex.Find(D, Idx) then
      Exit;
    AddFolder(D);

    while not Roots.Find(D, Idx) do
    begin
      P := ExcludeTrailingPathDelimiter(ExtractFileDir(D));
      if (P = '') or SameText(P, D) then
        Break;
      Existed := FFolderIndex.Find(P, Idx);
      if not Existed then
        Idx := AddFolder(P);
      ChildrenAt(Idx).Add(ExtractFileName(D));
      if Existed then
        Break;
      D := P;
    end;
  end;

var
  I, J, Idx: Integer;
  Targets: TStringList;
  LinkDir: string;
begin
  if FFolderIndexValid then
    Exit;

  ClearFolderIndex;
  Roots := TStringList.Create;
  try
    Roots.Sorted        := True;
    Roots.Duplicates    := dupIgnore;
    Roots.CaseSensitive := False;
    Roots.UseLocale     := False;
    for I := 0 to FScanFolders.Count - 1 do
      Roots.Add(ExcludeTrailingPathDelimiter(FScanFolders[I]));

    FFolderIndex.BeginUpdate;
    try
      for I := 0 to FTracks.Count - 1 do
        if Assigned(FTracks[I]) then
          AddFolderChain(PTrackInfo(FTracks[I])^.FolderDir);

      // A virtual folder is shown when at least one of its targets has music
      for I := 0 to FLinks.Count - 1 do
      begin
        Targets := TStringList(FLinks.Objects[I]);
        for J := 0 to Targets.Count - 1 do
        begin
          if FFolderIndex.Find(ExcludeTrailingPathDelimiter(Targets[J]), Idx) then
          begin
            LinkDir := ExcludeTrailingPathDelimiter(ExtractFileDir(FLinks[I]));
            AddFolderChain(LinkDir);
            if FFolderIndex.Find(LinkDir, Idx) then
              ChildrenAt(Idx).Add(ExtractFileName(FLinks[I]));
            Break;
          end;
        end;
      end;
    finally
      FFolderIndex.EndUpdate;
    end;
  finally
    Roots.Free;
  end;

  FFolderIndexValid := True;
end;

procedure TLibraryManager.GetSubFolders(const FolderDir: string; ResultList: TStrings);
var
  Idx, I: Integer;
  Children: TStringList;
begin
  ResultList.BeginUpdate;
  try
    ResultList.Clear;
    FCriticalSection.Enter;
    try
      ValidateFolderIndex;
      if FFolderIndex.Find(ExcludeTrailingPathDelimiter(FolderDir), Idx) then
      begin
        Children := TStringList(FFolderIndex.Objects[Idx]);
        for I := 0 to Children.Count - 1 do
          ResultList.Add(Children[I]);
      end;
    finally
      FCriticalSection.Leave;
    end;
  finally
    ResultList.EndUpdate;
  end;
end;

function TLibraryManager.GetVirtualLinkTargets(const ALinkPath: string;
  ATargets: TStringList; AOnlyWithMusic: Boolean): Boolean;
var
  Idx, I, Dummy: Integer;
  Targets: TStringList;
begin
  ATargets.Clear;
  FCriticalSection.Enter;
  try
    Idx    := FLinks.IndexOf(ALinkPath);
    Result := Idx >= 0;
    if Result then
    begin
      if AOnlyWithMusic then
        ValidateFolderIndex;
      Targets := TStringList(FLinks.Objects[Idx]);
      for I := 0 to Targets.Count - 1 do
        if (not AOnlyWithMusic) or
           FFolderIndex.Find(ExcludeTrailingPathDelimiter(Targets[I]), Dummy) then
          ATargets.Add(Targets[I]);
    end;
  finally
    FCriticalSection.Leave;
  end;

  // Not in the library (yet): read the link file itself
  if not Result then
    ParseAulLinkFile(ALinkPath, ATargets);
end;

procedure TLibraryManager.GetVirtualLinksUnder(const AFolder: string; ALinks: TStrings);
var
  Dir: string;
  I: Integer;
begin
  ALinks.Clear;
  Dir := IncludeTrailingPathDelimiter(AFolder);
  FCriticalSection.Enter;
  try
    for I := 0 to FLinks.Count - 1 do
      if StartsText(Dir, FLinks[I]) then
        ALinks.Add(FLinks[I]);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TLibraryManager.GetTracksInFolderWithLinks(const APath: string; ATracks: TTrackList);
var
  Keys, Followed, Folders, Links, Targets: TStringList;
  Buckets: array of TTrackList;
  I, J, At, Best: Integer;
  Track: PTrackInfo;
  LastDir: Pointer;

  function NewSet: TStringList;
  begin
    Result := TStringList.Create;
    Result.UseLocale := False;
    Result.CaseSensitive := True;
    Result.Sorted := True;
    Result.Duplicates := dupIgnore;
  end;

  function KeyOf(const AFolder: string): string;
  begin
    Result := UTF8LowerCase(IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(AFolder)));
  end;

  // A folder whose tracks belong to the result; its place in Folders is the
  // order of its tracks in the result
  procedure TakeFolder(const AFolder: string);
  var
    Key: string;
  begin
    Key := KeyOf(AFolder);
    if Keys.Find(Key, At) then
      Exit;
    Keys.AddObject(Key, TObject(PtrInt(Folders.Count)));
    Folders.Add(AFolder);
  end;

  procedure FollowLink(const ALink: string);
  var
    M: Integer;
  begin
    if Followed.Find(UTF8LowerCase(ALink), At) then
      Exit;
    Followed.Add(UTF8LowerCase(ALink));
    GetVirtualLinkTargets(ALink, Targets);
    for M := 0 to Targets.Count - 1 do
      TakeFolder(Targets[M]);
  end;

  // The first folder taken that ADir is, or lies in (-1: none)
  function FolderOf(const ADir: string): Integer;
  var
    Key: string;
    P, N: Integer;
  begin
    Result := -1;
    Key := KeyOf(ADir);
    for P := 1 to Length(Key) do
      if (Key[P] = PathDelim) and Keys.Find(Copy(Key, 1, P), At) then
      begin
        N := PtrInt(Keys.Objects[At]);
        if (Result < 0) or (N < Result) then
          Result := N;
      end;
  end;

begin
  ATracks.Clear;
  if APath = '' then
    Exit;
  Keys := NewSet;
  Followed := NewSet;
  Folders := TStringList.Create;
  Links := TStringList.Create;
  Targets := TStringList.Create;
  Buckets := nil;
  try
    // The folders first, from the names alone: the folder itself (or the
    // targets of the virtual folder), then what the virtual folders in each
    // of them lead to; those join the end of the list
    if EndsText('.aullink', APath) then
      FollowLink(APath)
    else
      TakeFolder(APath);
    I := 0;
    while I < Folders.Count do
    begin
      GetVirtualLinksUnder(ExcludeTrailingPathDelimiter(Folders[I]), Links);
      for J := 0 to Links.Count - 1 do
        FollowLink(Links[J]);
      Inc(I);
    end;

    // Then the tracks, in one walk over the library however many folders
    // there are (a walk per folder took seconds for a virtual folder with a
    // hundred targets). Tracks of one folder mostly follow each other and
    // share the string of their folder, so the folder is looked up once.
    SetLength(Buckets, Folders.Count);
    LastDir := nil;
    Best := -1;
    FCriticalSection.Enter;
    try
      for I := 0 to FTracks.Count - 1 do
      begin
        Track := PTrackInfo(FTracks[I]);
        if (I = 0) or (Pointer(Track^.FolderDir) <> LastDir) then
        begin
          LastDir := Pointer(Track^.FolderDir);
          Best := FolderOf(Track^.FolderDir);
        end;
        if Best < 0 then
          Continue;
        if Buckets[Best] = nil then
          Buckets[Best] := TTrackList.Create;
        Buckets[Best].Add(Track^);
      end;
    finally
      FCriticalSection.Leave;
    end;

    // Copies, so sorted after the lock is released: folder by folder
    for I := 0 to High(Buckets) do
      if Buckets[I] <> nil then
      begin
        Buckets[I].Sort(@CompareTrackInfo);
        ATracks.AddList(Buckets[I]);
      end;
  finally
    for I := 0 to High(Buckets) do
      Buckets[I].Free;
    Targets.Free;
    Links.Free;
    Folders.Free;
    Followed.Free;
    Keys.Free;
  end;
end;

procedure TLibraryManager.RefreshVirtualLink(const ALinkPath: string);
var
  Targets: TStringList;
  Idx: Integer;
begin
  if ALinkPath = '' then
    Exit;

  Targets := nil;
  try
    if FileExists(ALinkPath) then
    begin
      Targets := TStringList.Create;
      Targets.CaseSensitive := False;
      ParseAulLinkFile(ALinkPath, Targets, False);
    end;

    FCriticalSection.Enter;
    try
      Idx := FLinks.IndexOf(ALinkPath);
      if Idx >= 0 then
        FLinks.Delete(Idx); // OwnsObjects: frees the old target list
      if Assigned(Targets) then
      begin
        FLinks.AddObject(ALinkPath, Targets);
        Targets := nil; // owned by FLinks now
      end;
      if FIsScanning then
        FLinksChangedDuringScan.Add(ALinkPath);
      ClearFolderIndex;
      FIsDirty := True;
    finally
      FCriticalSection.Leave;
    end;
  finally
    Targets.Free;
  end;

  // Saved after the scan when one is running (SaveDatabase waits for it)
  if (not FIsScanning) and Assigned(Application) then
    Application.QueueAsyncCall(@ExecuteAsyncSave, 0);
end;

function TLibraryManager.IsRootAvailable(const ARoot: string): Boolean;
var
  Drive: string;
  Bit: Integer;
begin
  Drive := ExtractFileDrive(ARoot);
  if (Length(Drive) = 2) and (Drive[2] = ':') then
  begin
    // Drive letter: present? (GetLogicalDrives does not touch the disks)
    Bit := Ord(UpCase(Drive[1])) - Ord('A');
    if (Bit < 0) or (Bit > 25) or ((GetLogicalDrives and (DWORD(1) shl Bit)) = 0) then
      Exit(False);
    // A local drive that is present is available; a mapped network drive
    // stays listed while the server is off, so it is judged by the last scan
    if GetDriveType(PChar(Drive + PathDelim)) <> DRIVE_REMOTE then
      Exit(True);
  end;

  FCriticalSection.Enter;
  try
    Result := FUnavailableRoots.IndexOf(ExcludeTrailingPathDelimiter(ARoot)) < 0;
  finally
    FCriticalSection.Leave;
  end;
end;

// Puts the links found by the scan in place (main thread, under
// FCriticalSection). Keeps the existing links the scan could not read, and
// the links changed in AulumicNS during the scan. True when anything changed.
function TLibraryManager.MergeScannedLinks(AScanner: TLibraryScannerThread): Boolean;

  function CopyTargets(ASource: TObject): TStringList;
  begin
    Result := TStringList.Create;
    Result.CaseSensitive := False;
    Result.Assign(TStringList(ASource));
  end;

var
  NewLinks: TStringList;
  I, Idx: Integer;
begin
  NewLinks := AScanner.ScannedLinks;

  for I := 0 to FLinks.Count - 1 do
    if (NewLinks.IndexOf(FLinks[I]) < 0) and AScanner.KeepsExistingLink(FLinks[I]) then
      NewLinks.AddObject(FLinks[I], CopyTargets(FLinks.Objects[I]));

  for I := 0 to FLinksChangedDuringScan.Count - 1 do
  begin
    Idx := NewLinks.IndexOf(FLinksChangedDuringScan[I]);
    if Idx >= 0 then
      NewLinks.Delete(Idx);
    Idx := FLinks.IndexOf(FLinksChangedDuringScan[I]);
    if Idx >= 0 then
      NewLinks.AddObject(FLinks[Idx], CopyTargets(FLinks.Objects[Idx]));
  end;
  FLinksChangedDuringScan.Clear;

  Result := NewLinks.Count <> FLinks.Count;
  if not Result then
    for I := 0 to FLinks.Count - 1 do
      if (not SameText(FLinks[I], NewLinks[I])) or
         (TStringList(FLinks.Objects[I]).Text <> TStringList(NewLinks.Objects[I]).Text) then
      begin
        Result := True;
        Break;
      end;

  // Swap: the scanner frees the old list with its own
  FLinks := AScanner.SwapScannedLinks(FLinks);
  ClearFolderIndex;
end;

// The names for the Artists / Albums / Genres nodes. The distinct spellings
// are collected first (TNameSet) and only those go into the language-aware
// sorted lists: searching and filling such a list for every track (IndexOf /
// Add: a Windows comparison per step) would take most of a second on the UI
// thread for a large library, at the first opening of such a node and after
// every change of the library.
procedure TLibraryManager.ValidateCaches;
var
  Albums, Artists, Genres, Composers: TNameSet;
  I: Integer;
  Track: PTrackInfo;
  Art, Alb: string;
  // the tag strings of the track before
  Seen: Boolean;
  PAlbum, PAlbumArtist, PArtist, PGenre, PComposer: Pointer;
begin
  if FCachesValid then
    Exit;

  ClearCaches;
  Seen := False;
  PAlbum := nil;
  PAlbumArtist := nil;
  PArtist := nil;
  PGenre := nil;
  PComposer := nil;
  Albums  := TNameSet.Create(FTracks.Count);
  Artists := TNameSet.Create(FTracks.Count);
  Genres  := TNameSet.Create(FTracks.Count);
  Composers := TNameSet.Create(FTracks.Count);
  try
    for I := 0 to FTracks.Count - 1 do
    begin
      Track := PTrackInfo(FTracks[I]);

      // The tracks of an album follow each other and share the strings of
      // their tags: a tag that is the very same string as the track before
      // had has been noted already (a set: noting it again changes nothing).

      // The album as the tree shows it: "Artist - Album" (the album artist,
      // else the artist)
      if (not Seen) or (PAlbum <> Pointer(Track^.Album)) or (PAlbumArtist <> Pointer(Track^.AlbumArtist)) or
         (PArtist <> Pointer(Track^.Artist)) then
      begin
        Alb := Trim(Track^.Album);
        if Alb = '' then
          Alb := LBL_UNKNOWN_ALBUM;
        Art := Trim(Track^.AlbumArtist);
        if Art = '' then
          Art := Trim(Track^.Artist);
        if Art = '' then
          Art := LBL_UNKNOWN_ARTIST;
        Albums.Note(Art + ' - ' + Alb);
      end;

      if (not Seen) or (PAlbumArtist <> Pointer(Track^.AlbumArtist)) then
        if not Artists.NoteItems(Track^.AlbumArtist) then
          Artists.Note(LBL_UNKNOWN_ARTIST);
      if (not Seen) or (PGenre <> Pointer(Track^.Genre)) then
        if not Genres.NoteItems(Track^.Genre) then
          Genres.Note(LBL_UNKNOWN_GENRE);
      if (not Seen) or (PComposer <> Pointer(Track^.Composer)) then
        if not Composers.NoteItems(Track^.Composer) then
          Composers.Note(LBL_UNKNOWN_COMPOSER);

      Seen := True;
      PAlbum := Pointer(Track^.Album);
      PAlbumArtist := Pointer(Track^.AlbumArtist);
      PArtist := Pointer(Track^.Artist);
      PGenre := Pointer(Track^.Genre);
      PComposer := Pointer(Track^.Composer);
    end;

    Albums.AddTo(FAlbumSummaryCache);
    Artists.AddTo(FArtistSummaryCache);
    Genres.AddTo(FGenreSummaryCache);
    Composers.AddTo(FComposerSummaryCache);
  finally
    Composers.Free;
    Genres.Free;
    Artists.Free;
    Albums.Free;
  end;

  FCachesValid := True;
end;
end.
