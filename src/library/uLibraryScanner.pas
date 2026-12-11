unit uLibraryScanner;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - uLibraryScanner
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  TLibraryScannerThread recursively scans the library folders in the
  background, reads the tags of new and changed files and builds the new
  track list (and the virtual folders) without freezing the UI.
  TLibraryManager starts it (StartScan) and takes over its results when it
  has ended (HandleScannerFinished); it hands the thread its lock (for the
  existing records) and a progress method when it creates it.
  Covered by Tests\TestLibraryScanner.pas.
  =============================================================================}

interface

uses
  Classes, SysUtils, SyncObjs, ALMetadata, uLibraryTypes, uDbStore;

type
  // Progress of a scan, called on the main thread (TThread.Queue).
  // TLibraryManager passes a method that looks up its OnScanProgress at the
  // moment of the call, so clearing that event also stops the reports.
  TScanProgressProc = procedure(const ScanMsg, CurrentFolder: string;
    TrackCount, TotalTracks: Integer) of object;

  // A known file whose tags give another statistics key than its record in
  // the library has: the entry of the old keys is to go along to the new one
  TStatsMove = record
    FilePath, OldPrimary, OldFallback, NewPrimary: string;
  end;
  TStatsMoves = array of TStatsMove;

  { TLibraryScannerThread }

  TLibraryScannerThread = class(TThread)
  private
    // The manager's lock and progress method
    FLock             : TCriticalSection;
    FOnProgress       : TScanProgressProc;
    FFoldersToScan    : TStringList;
    FTempMeta         : TAudioMetadata;
    FScannedTracks    : TList;
    FCurrentDir       : string;
    FScanMsg          : string;
    FProgressCounter  : integer;
    FExistingDict     : TStringList;
    FCheckedThumbs    : TStringList;
    FThumbUpgrade     : Boolean;      // the cache holds thumbnails of another size: they are made again
    FScanStarted      : TDateTime;    // a thumbnail written later is in use, whatever this scan knows
    FThumbsRemoved    : Integer;      // files TidyThumbnails took out of the thumbnail folder
    // The texts that repeat from track to track (folder,
    // artist, album ...) once, and their search forms per pool id: the
    // records of a scan take half the memory, and the search form of an
    // artist is made once, not for every track
    FTextPool         : TDbStrPool;
    FCleanTexts       : array of string;
    FIsRefresh        : boolean;
    // this scan looks into the long music files it knows for a cue sheet in
    // their tags (ALCueSheet.CueRecheckEmbedded at its start)
    FRecheckCue       : boolean;
    // this scan reads the tracks of the cue sheets that are in a code page
    // again (ALCueSheet.CueRecheckCodePages at its start)
    FRecheckCuePages  : boolean;
    FExistingDBRef    : TList;
    FHasChanges       : boolean;
    FTracksAdded      : integer;
    FTracksModified   : integer;
    // Set when Execute aborted on an unexpected exception, so the
    // (partial) results are discarded and never replace the library.
    FScanFailed       : boolean;
    FTotalFilesToScan : integer;
    FIsCounting       : boolean;
    FLastUITick       : QWord;
    // One flag per FExistingDict entry: True once that record is
    // represented in FScannedTracks (re-read, cloned or carried over), so a
    // carry-over never duplicates a track and works across subfolders.
    FExistingTaken    : array of Boolean;
    // Scan folders whose drive disappeared during the scan (reported by
    // HandleScannerFinished)
    FRootsLost        : TStringList;
    // Scan folders that were already unavailable when the scan started
    FRootsOffline     : TStringList;
    // The records this scan made for paths the library did not know (owned
    // by FScannedTracks)
    FNewTracks        : TList;
    // The library's records under the scan folders that were unavailable at
    // the start (the library's own records: read under FLock)
    FOfflineRecs      : TList;
    // Virtual folders (.aullink) found by this scan: link file -> TStringList
    // of target folders (owned). Swapped into the manager when the scan ends.
    FScannedLinks     : TStringList;
    // Folders whose links were not read this time (listing failed, drive
    // gone): their existing links are kept. Objects = 1: also the subfolders.
    FLinkKeepDirs     : TStringList;
    // Link files that could not be read this time: the existing entry is kept
    FLinkKeepFiles    : TStringList;
    // What the scan found of tag saves that did not end: a path with its
    // ASIDE_* kind as the object, at most ASIDE_NOTES_MAX of them
    FAsideNotes       : TStringList;
    FAsideUnlisted    : Integer;
    FStatsMoves       : TStatsMoves;

    procedure PreScanCount(const Dir: string);
    function  ScanRootGone(const APath: string): Boolean;
    procedure HandleLostRoots;
    procedure KeepDatesOfMovedFiles;
    function ThumbNeeded(const AHash: string; out AForce: Boolean): Boolean;
    procedure TidyThumbnails(AEveryFolderRead: Boolean);
    procedure ScanDirectory(const Dir: string);
    procedure MarkExistingTaken(const APath: string);
    procedure CarryOverExistingUnder(const ADir: string; IncludeSubDirs: Boolean);
    procedure CarryOverSingle(const APath: string);
    procedure AddLinkLocal(const ALinkPath: string);
    procedure NoteAside(const APath: string; AKind: Integer);
    function  PutBackAside(const ADir, AName: string; out ARealName: string): Boolean;
    function PooledText(const S: string; out AId: Cardinal): string;
    function CleanText(AId: Cardinal; const ASource: string): string;
    procedure AddTrackLocal(const AFilePath, AFolderDir: string;
      var AMeta: TAudioMetadata; AFileTime: int64; AFileSize: Int64);
    procedure SyncProgress;
  protected
    procedure Execute; override;

  public
    FScannedFolderCount : integer;

    // ALock: the manager's lock (guards ExistingDB's records); AOnProgress:
    // see TScanProgressProc; ExistingDB: the manager's current track list
    constructor Create(ALock: TCriticalSection; AOnProgress: TScanProgressProc;
      Folders: TStringList; ExistingDB: TList; IsRefresh: boolean);
    destructor Destroy; override;

    // Public: TLibraryManager.MergeScannedLinks uses it
    function  KeepsExistingLink(const ALinkPath: string): Boolean;
    // Hands over the virtual folders found by the scan (the list
    // ScannedLinks returns) and keeps AReplacement instead, which is freed
    // with this thread. Used by TLibraryManager.MergeScannedLinks.
    function  SwapScannedLinks(AReplacement: TStringList): TStringList;
    // The manager no longer listens: no progress call after this (called on
    // the main thread, where the progress calls run too)
    procedure Abandon;

    property ScannedTracks: TList read FScannedTracks;
    property RootsLostDuringScan: TStringList read FRootsLost;
    property RootsOfflineAtStart: TStringList read FRootsOffline;
    // Thumbnails no album has any more and leftover temporary files that the
    // scan deleted
    property ThumbsRemoved: Integer read FThumbsRemoved;
    // Results read by TLibraryManager.HandleScannerFinished
    property TracksAdded: integer read FTracksAdded;
    property TracksModified: integer read FTracksModified;
    property ScanFailed: boolean read FScanFailed;
    property HasChanges: boolean read FHasChanges;
    property ScannedLinks: TStringList read FScannedLinks;
    // The files of unfinished tag saves (see FAsideNotes), and how many more
    // there were than the list holds
    property AsideNotes: TStringList read FAsideNotes;
    property AsideUnlisted: Integer read FAsideUnlisted;
    // The files whose tags were changed by another program since the library
    // read them, with a sound of the same length (another length is another
    // recording under the same name, which starts without statistics)
    property StatsMoves: TStatsMoves read FStatsMoves;
  end;

const
  // The kinds of TLibraryScannerThread.AsideNotes
  ASIDE_PUT_BACK     = 0;   // the music file has its own name again (the path is that name)
  ASIDE_LEFTOVER     = 1;   // a file left beside its music file; it was not touched
  ASIDE_NOT_PUT_BACK = 2;   // the music file could not get its name back
  ASIDE_NOTES_MAX    = 50;

implementation

uses
  AuAudioTypes, ALCueSheet, StrUtils, DateUtils, uAppStrings, uAppConsts, uEngineStateManager,
  uAudioUtils, uMetaUtils, uOSUtils, AuLog, uUserStatsManager, basetag;

{ TLibraryScannerThread }

constructor TLibraryScannerThread.Create(ALock: TCriticalSection;
  AOnProgress: TScanProgressProc; Folders: TStringList; ExistingDB: TList;
  IsRefresh: boolean);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  Priority        := tpLower;

  FLock            := ALock;
  FOnProgress      := AOnProgress;
  FScannedTracks   := TList.Create;
  FFoldersToScan   := TStringList.Create;
  FFoldersToScan.Assign(Folders);
  FProgressCounter := 0;

  FExistingDict               := TStringList.Create;
  FExistingDict.CaseSensitive := False;
  FExistingDict.Duplicates    := dupIgnore;
  // Plain (non-locale) comparison for this internal path list.
  // The locale comparison converts both strings to UTF-16 and calls Windows on
  // every comparison, which makes sorting/lookups of ~50,000 paths slow.
  FExistingDict.UseLocale     := False;

  FTextPool                    := TDbStrPool.Create;
  FCheckedThumbs               := TStringList.Create;
  FCheckedThumbs.Sorted        := True;
  FCheckedThumbs.Duplicates    := dupIgnore;
  FCheckedThumbs.CaseSensitive := False;
  FCheckedThumbs.UseLocale     := False; // internal hash list

  FIsRefresh      := IsRefresh;
  FExistingDBRef  := ExistingDB;
  FHasChanges     := not IsRefresh;
  FTracksAdded    := 0;
  FTracksModified := 0;
  FScanFailed     := False;

  FRootsLost               := TStringList.Create;
  FRootsLost.Sorted        := True;
  FRootsLost.Duplicates    := dupIgnore;
  FRootsLost.CaseSensitive := False;

  FRootsOffline               := TStringList.Create;
  FRootsOffline.Sorted        := True;
  FRootsOffline.Duplicates    := dupIgnore;
  FRootsOffline.CaseSensitive := False;


  FNewTracks   := TList.Create;
  FOfflineRecs := TList.Create;

  FScannedLinks               := TStringList.Create;
  FScannedLinks.Sorted        := True;
  FScannedLinks.Duplicates    := dupIgnore;
  FScannedLinks.CaseSensitive := False;
  FScannedLinks.UseLocale     := False;
  FScannedLinks.OwnsObjects   := True;

  FLinkKeepDirs := TStringList.Create;

  FLinkKeepFiles               := TStringList.Create;
  FLinkKeepFiles.Sorted        := True;
  FLinkKeepFiles.Duplicates    := dupIgnore;
  FLinkKeepFiles.CaseSensitive := False;
  FLinkKeepFiles.UseLocale     := False;
  FAsideNotes := TStringList.Create;
  SetLength(FExistingTaken, 0);
end;

procedure TLibraryScannerThread.NoteAside(const APath: string; AKind: Integer);
begin
  // a file put back is always named; the others up to the limit
  if (AKind = ASIDE_PUT_BACK) or (FAsideNotes.Count < ASIDE_NOTES_MAX) then
    FAsideNotes.AddObject(APath, TObject(PtrInt(AKind)))
  else
    Inc(FAsideUnlisted);
end;

{ AName is a music file of ADir with the mark of a tag save in its name. Such
  a save writes the new file under a temporary name, moves the old file to an
  aside name where the file system cannot exchange the two in one step, and
  gives the new file the name. A save that ended between those steps leaves no
  file under the name: the old file then gets its name back here (True, with
  ARealName as that name), so the track is read as itself. In every other
  case the file is left as it is and only noted. Nothing is ever deleted. }
function TLibraryScannerThread.PutBackAside(const ADir, AName: string; out ARealName: string): Boolean;
const
  ASIDE_MARK = '.~.old';
var
  Ext, Base, Dir: string;
begin
  Result    := False;
  ARealName := '';
  // a save at work on another thread deals with its files itself
  if TagSavesRunning <> 0 then
    Exit;
  Dir  := IncludeTrailingPathDelimiter(ADir);
  Ext  := ExtractFileExt(AName);
  Base := Copy(AName, 1, Length(AName) - Length(Ext));
  if (Length(Base) > Length(ASIDE_MARK)) and
     SameText(Copy(Base, Length(Base) - Length(ASIDE_MARK) + 1, Length(ASIDE_MARK)), ASIDE_MARK) then
  begin
    ARealName := Copy(Base, 1, Length(Base) - Length(ASIDE_MARK)) + Ext;
    if not FileExists(LongPath(Dir + ARealName)) then
    begin
      if TagExchangeRename(LongPath(Dir + AName), LongPath(Dir + ARealName)) then
      begin
        NoteAside(Dir + ARealName, ASIDE_PUT_BACK);
        Exit(True);
      end;
      // the tag writer may have given it its name in the same moment
      if FileExists(LongPath(Dir + ARealName)) then
        Exit(True);
      NoteAside(Dir + AName, ASIDE_NOT_PUT_BACK);
      Exit;
    end;
  end;
  NoteAside(Dir + AName, ASIDE_LEFTOVER);
end;

procedure TLibraryScannerThread.Abandon;
begin
  FOnProgress := nil;
end;

destructor TLibraryScannerThread.Destroy;
var
  I: integer;
begin
  TThread.RemoveQueuedEvents(Self);
  FFoldersToScan.Free;
  FExistingDict.Free;
  FCheckedThumbs.Free;
  FTextPool.Free;
  FRootsLost.Free;
  FRootsOffline.Free;
  FNewTracks.Free;
  FOfflineRecs.Free;
  FScannedLinks.Free;
  FLinkKeepDirs.Free;
  FLinkKeepFiles.Free;
  FAsideNotes.Free;
  SetLength(FExistingTaken, 0);

  if Assigned(FScannedTracks) then
  begin
    for I := 0 to FScannedTracks.Count - 1 do
      if Assigned(FScannedTracks[I]) then
        Dispose(PTrackInfo(FScannedTracks[I]));

    FScannedTracks.Free;
  end;

  inherited Destroy;
end;

function TLibraryScannerThread.PooledText(const S: string; out AId: Cardinal): string;
begin
  AId    := FTextPool.InternCopy(S);
  Result := FTextPool.Str(AId);
end;

// the search form (lower case, without accents) of the pooled text AId
function TLibraryScannerThread.CleanText(AId: Cardinal; const ASource: string): string;
begin
  if AId = 0 then
    Exit('');
  if AId >= Cardinal(Length(FCleanTexts)) then
    SetLength(FCleanTexts, (Integer(AId) + 1) * 2);
  if FCleanTexts[AId] = '' then
    FCleanTexts[AId] := SearchForm(ASource);
  Result := FCleanTexts[AId];
end;

procedure TLibraryScannerThread.AddTrackLocal(const AFilePath,
  AFolderDir: string; var AMeta: TAudioMetadata; AFileTime: int64;
  AFileSize: Int64);

  function SanitizeTagField(const S: string; MaxLen: Integer = 1024): string;
  var
    I, DestIdx, Limit: Integer;
    C: Char;
  begin
    if S = '' then
      Exit('');

    Limit := Length(S);
    if Limit > MaxLen then
      Limit := MaxLen;

    SetLength(Result, Limit);
    DestIdx := 0;

    for I := 1 to Limit do
    begin
      C := S[I];
      if not (C in [#0..#8, #11, #12, #14..#31]) then
      begin
        Inc(DestIdx);
        Result[DestIdx] := C;
      end;
    end;

    SetLength(Result, DestIdx);
    Result := Trim(Result);
  end;

  function CompactStr(const S: string): string; inline;
  begin
    Result := '';
    if S <> '' then
    begin
      SetLength(Result, Length(S));
      Move(S[1], Result[1], Length(S));
    end;
  end;

var
  PTrack, ExistingTrack: PTrackInfo;
  Idx: Integer;
  HasRG: Boolean;
  ExistingDateAdded: Int64;
  UpperAllTags, CleanFolderDir: string;
  LTitle, LAlbum, LArtist, LAlbumArtist, LGenre, LComposer, LPerformer: string;
  Primary, Fallback: string;
  ExistingPrimary, ExistingFallback, ExistingDuration: string;
  LDuration, LComment, LDateStr, LWork: string;
  LTrackNum, LDiscNum, LYear, LSampleRate, LBitDepth: Integer;
  IdFolder, IdAlbum, IdArtist, IdAlbumArtist, IdGenre, IdComposer, IdPerformer, IdOther: Cardinal;
begin
  // 1. Extract ReplayGain boolean
  if Length(AMeta.AllTags) <= 65536 then
    UpperAllTags := UpperCase(AMeta.AllTags)
  else
    UpperAllTags := UpperCase(Copy(AMeta.AllTags, 1, 65536));

  // Both a track gain and an album gain are required, so a
  // file with only a track gain is offered by a normal ReplayGain scan.
  // A track without an album tag has no album gain to get
  // (the ReplayGain scan gives it its track gain only): the track gain is
  // all it needs
  HasRG := (Pos(TAG_RG_TRACK_GAIN, UpperAllTags) > 0) and
           ((Pos(TAG_RG_ALBUM_GAIN, UpperAllTags) > 0) or (Trim(AMeta.Album) = '')) and
           (Pos('DB', UpperAllTags) > 0);
  // A track of a cue sheet has the values its sheet gives it or none: the
  // scanner cannot store any for it, so it is never among the tracks that
  // still want a scan
  if IsCuePath(AFilePath) then
    HasRG := True;
  UpperAllTags := '';

  // 2. Sanitize values into temporary locals and IMMEDIATELY wipe AMeta
  LTitle := SanitizeTagField(AMeta.Title, 512);
  if LTitle = '' then
    LTitle := ExtractFileName(AFilePath);

  LAlbum := SanitizeTagField(AMeta.Album, 512);
  if LAlbum = '' then
    LAlbum := LBL_UNKNOWN_ALBUM;

  LArtist := NormalizeSemicolons(SanitizeTagField(AMeta.Artist, 512));
  if LArtist = '' then
    LArtist := LBL_UNKNOWN_ARTIST;

  LAlbumArtist := NormalizeSemicolons(SanitizeTagField(AMeta.AlbumArtist, 512));
  if LAlbumArtist = '' then
    LAlbumArtist := LArtist;

  LGenre      := NormalizeSemicolons(SanitizeTagField(AMeta.Genre, 512));
  LComposer   := NormalizeSemicolons(SanitizeTagField(AMeta.Composer, 512));
  LPerformer  := NormalizeSemicolons(SanitizeTagField(AMeta.Performer, 512));
  LWork       := SanitizeTagField(AMeta.Work, 512);
  LDuration   := SanitizeTagField(AMeta.DurationStr, 32);
  LComment    := SanitizeTagField(AMeta.Comment, 4096);
  LDateStr    := SanitizeTagField(AMeta.DateStr, 32);
  LTrackNum   := AMeta.TrackNumber;
  LDiscNum    := AMeta.DiscNumber;
  LYear       := AMeta.Year;
  LSampleRate := AMeta.SampleRate;
  LBitDepth   := AMeta.BitDepth;

  AMeta := Default(TAudioMetadata);

  // FolderDir is always stored without a trailing backslash
  CleanFolderDir := ExcludeTrailingPathDelimiter(AFolderDir);

  // 3. Allocate permanent PTrackInfo in clean low heap memory
  New(PTrack);
  PTrack^             := Default(TTrackInfo);
  PTrack^.FilePath    := CompactStr(AFilePath);
  PTrack^.FolderDir   := PooledText(CleanFolderDir, IdFolder);
  PTrack^.Title       := CompactStr(LTitle);
  PTrack^.Album       := PooledText(LAlbum, IdAlbum);
  PTrack^.Artist      := PooledText(LArtist, IdArtist);
  PTrack^.AlbumArtist := PooledText(LAlbumArtist, IdAlbumArtist);
  PTrack^.Genre       := PooledText(LGenre, IdGenre);
  PTrack^.Composer    := PooledText(LComposer, IdComposer);
  PTrack^.Performer   := PooledText(LPerformer, IdPerformer);
  PTrack^.DurationStr := PooledText(LDuration, IdOther);
  PTrack^.Comment     := PooledText(LComment, IdOther);
  PTrack^.DateStr     := PooledText(LDateStr, IdOther);
  PTrack^.Work        := PooledText(LWork, IdOther);

  LTitle       := '';
  LAlbum       := '';
  LArtist      := '';
  LAlbumArtist := '';
  LGenre       := '';
  LComposer    := '';
  LPerformer   := '';
  LDuration    := '';
  LComment     := '';
  LDateStr     := '';
  LWork        := '';

  PTrack^.TrackNumber  := LTrackNum;
  PTrack^.DiscNumber   := LDiscNum;
  PTrack^.LastModified := AFileTime;
  PTrack^.FileSize     := AFileSize;
  PTrack^.Year         := LYear;
  PTrack^.SampleRate   := LSampleRate;
  PTrack^.BitDepth     := LBitDepth;

  ExistingTrack     := nil;
  ExistingDateAdded := 0;
  Idx               := FExistingDict.IndexOf(AFilePath);
  if Idx >= 0 then
    ExistingTrack := PTrackInfo(FExistingDict.Objects[Idx]);

  // ExistingTrack is read under the manager's lock
  if Assigned(ExistingTrack) then
  begin
    FLock.Enter;
    try
      ExistingDateAdded := ExistingTrack^.DateAdded;
      ExistingPrimary   := ExistingTrack^.PrimaryFingerprint;
      ExistingFallback  := ExistingTrack^.FallbackFingerprint;
      ExistingDuration  := ExistingTrack^.DurationStr;
    finally
      FLock.Leave;
    end;
  end;

  if ExistingDateAdded > 0 then
    PTrack^.DateAdded := ExistingDateAdded
  else
    PTrack^.DateAdded := DateTimeToUnix(Now, False);

  PTrack^.HasReplayGain := HasRG;

  PTrack^.CleanTitle       := CompactStr(SearchForm(PTrack^.Title));
  PTrack^.CleanArtist      := CleanText(IdArtist, PTrack^.Artist);
  PTrack^.CleanAlbumArtist := CleanText(IdAlbumArtist, PTrack^.AlbumArtist);
  PTrack^.CleanAlbum       := CleanText(IdAlbum, PTrack^.Album);
  PTrack^.CleanGenre       := CleanText(IdGenre, PTrack^.Genre);
  PTrack^.CleanComposer    := CleanText(IdComposer, PTrack^.Composer);
  PTrack^.CleanPerformer   := CleanText(IdPerformer, PTrack^.Performer);
  PTrack^.CleanFolder      := CleanText(IdFolder, PTrack^.FolderDir);
  PTrack^.FileNameOnly     := CompactStr(ExtractFileName(PTrack^.FilePath));

  if Assigned(UserStatsManager) then
  begin
    UserStatsManager.TrackFingerprints(PTrack^.Artist, PTrack^.AlbumArtist, PTrack^.Album, PTrack^.Title,
      PTrack^.CleanArtist, PTrack^.CleanAlbumArtist, PTrack^.CleanAlbum, PTrack^.CleanTitle,
      Primary, Fallback);
    PTrack^.PrimaryFingerprint  := CompactStr(Primary);
    PTrack^.FallbackFingerprint := CompactStr(Fallback);

    if (ExistingPrimary <> '') and (ExistingPrimary <> Primary) and
       (ExistingDuration = PTrack^.DurationStr) then
    begin
      SetLength(FStatsMoves, Length(FStatsMoves) + 1);
      with FStatsMoves[High(FStatsMoves)] do
      begin
        FilePath    := AFilePath;
        OldPrimary  := ExistingPrimary;
        OldFallback := ExistingFallback;
        NewPrimary  := Primary;
      end;
    end;
  end;

  if Terminated or (FScannedTracks = nil) then
  begin
    Dispose(PTrack);
    Exit;
  end;

  FScannedTracks.Add(PTrack);
  if not Assigned(ExistingTrack) then
    FNewTracks.Add(PTrack);
  Inc(FProgressCounter);
end;

function TLibraryScannerThread.SwapScannedLinks(AReplacement: TStringList): TStringList;
begin
  Result        := FScannedLinks;
  FScannedLinks := AReplacement;
end;

procedure TLibraryScannerThread.SyncProgress;
var
  SafeMsg, SafeDir: string;
  SafeProgress, SafeTotal: integer;
begin
  FLock.Enter;
  try
    SafeMsg      := FScanMsg;
    SafeDir      := FCurrentDir;
    SafeProgress := FProgressCounter;
    SafeTotal    := FTotalFilesToScan;
    // The total of a refresh is the number of tracks the
    // library had: more files than that = the total grows with them
    if (SafeTotal > 0) and (SafeProgress > SafeTotal) then
      SafeTotal := SafeProgress;
  finally
    FLock.Leave;
  end;

  if Assigned(FOnProgress) then
    FOnProgress(SafeMsg, SafeDir, SafeProgress, SafeTotal);
end;

procedure TLibraryScannerThread.PreScanCount(const Dir: string);
var
  SR: TSearchRec;
  FullPath: string;
begin
  if Terminated then
    Exit;

  try
    if FindFirst(LongPath(IncludeTrailingPathDelimiter(Dir) + '*.*'), faAnyFile, SR) = 0 then
    begin
      try
        repeat
          if Terminated then
            Break;
          if (SR.Name = '.') or (SR.Name = '..') then
            Continue;
          {$PUSH}{$WARN 5044 OFF} // faHidden / faSysFile / faSymLink: Windows-only (so is AulumicNS)
          if (SR.Attr and faHidden) = faHidden then
            Continue;
          if (SR.Attr and faSysFile) = faSysFile then
            Continue;
          if StartsText('$', SR.Name) or StartsText('.', SR.Name) then
            Continue;

          FullPath := IncludeTrailingPathDelimiter(Dir) + SR.Name;

          if (SR.Attr and faDirectory) = faDirectory then
          begin
            if (SR.Attr and faSymLink) = 0 then
              PreScanCount(FullPath);
            {$POP}
          end
          else
          begin
            if IsValidMusicFile(SR.Name) then
            begin
              Inc(FTotalFilesToScan);
              RateLimitThreadUI(Self, FLastUITick, @SyncProgress);
            end;
          end;
        until FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
  except
    // Silently swallow Access Denied / Locked folder errors and keep scanning!
  end;
end;

// Root-folder rule. True when the scan folder (library root
// from Preferences) that APath belongs to cannot be reached: the drive was
// unplugged / the share went away. Everything under such a root is SKIPPED and
// its records are KEPT. When the root is still there, a missing subfolder or
// file really was deleted/renamed and its record may be dropped.
function TLibraryScannerThread.ScanRootGone(const APath: string): Boolean;
var
  I: integer;
  Root, P: string;
begin
  P := IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(APath));
  for I := 0 to FFoldersToScan.Count - 1 do
  begin
    Root := IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(FFoldersToScan[I]));
    if StartsText(Root, P) then
    begin
      Result := IsDriveRootMissing(Root) or (not DirectoryExists(LongPath(Root)));
      Exit;
    end;
  end;
  // Not below a known root (should not happen): only the drive itself counts
  Result := IsDriveRootMissing(P);
end;

// Moves every scan folder that cannot be reached any more from
// FFoldersToScan to FRootsLost and keeps all of its records that were not
// re-read yet. Called after the pre-count and again after the actual scan.
// An album's thumbnail has to be made: there is none, the file that is there
// is empty, or (while the cache is not current) it has another size - then
// AForce, to replace the file. A file with bytes that are no picture is not
// looked for here (every thumbnail would have to be opened at every scan):
// the tiles and the playlist delete it when they come to show it.
function TLibraryScannerThread.ThumbNeeded(const AHash: string; out AForce: Boolean): Boolean;
var
  F: string;
begin
  AForce := False;
  F := AppCacheThumbsDir + AHash + '.jpg';
  if ThumbnailMissingOrEmpty(F) then
    Exit(True);
  Result := FThumbUpgrade and ThumbnailHasOldSize(F);
  AForce := Result;
end;

// The thumbnail folder after the scan. Always: the temporary files of
// thumbnails that a write left behind more than a day ago. After a refresh
// that read every folder, also the thumbnails no album of the library has:
// only then does the list of this scan hold every album, and a rebuild has
// emptied the folder at its start. The names in use are those of the
// records as the tiles and the playlist ask for them (the artist where a
// record has no album artist), and those this scan checked or made. A
// library without tracks deletes no thumbnail.
procedure TLibraryScannerThread.TidyThumbnails(AEveryFolderRead: Boolean);
var
  Keep: TStringList;
  I: Integer;
  T, Prev: PTrackInfo;
begin
  Keep := nil;
  try
    if AEveryFolderRead and FIsRefresh and (FScannedTracks.Count > 0) then
    begin
      Keep := TStringList.Create;
      Keep.CaseSensitive := False;
      Keep.UseLocale := False;
      Keep.AddStrings(FCheckedThumbs);
      Prev := nil;
      for I := 0 to FScannedTracks.Count - 1 do
      begin
        T := PTrackInfo(FScannedTracks[I]);
        if T = nil then
          Continue;
        // the tracks of an album follow each other and share their texts
        if (Prev <> nil) and (Pointer(T^.AlbumArtist) = Pointer(Prev^.AlbumArtist)) and
           (Pointer(T^.Album) = Pointer(Prev^.Album)) and (Pointer(T^.FolderDir) = Pointer(Prev^.FolderDir)) and
           (Pointer(T^.Artist) = Pointer(Prev^.Artist)) then
          Continue;
        Prev := T;
        Keep.Add(GenerateAlbumHash(T^.AlbumArtist, T^.Album, T^.FolderDir));
        if T^.AlbumArtist = '' then
          Keep.Add(GenerateAlbumHash(T^.Artist, T^.Album, T^.FolderDir));
      end;
      Keep.Sorted := True;
    end;
    FThumbsRemoved := PruneThumbnailCache(Keep, FScanStarted);
  finally
    Keep.Free;
  end;
end;

procedure TLibraryScannerThread.HandleLostRoots;
var
  I: integer;
  Root: string;
begin
  for I := FFoldersToScan.Count - 1 downto 0 do
  begin
    if Terminated then
      Exit;
    Root := IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(FFoldersToScan[I]));
    if IsDriveRootMissing(Root) or (not DirectoryExists(LongPath(Root))) then
    begin
      FRootsLost.Add(ExcludeTrailingPathDelimiter(Root));
      CarryOverExistingUnder(Root, True);
      FFoldersToScan.Delete(I);
    end;
  end;
end;

// A record made for a path the library did not know may be a file it knew
// under another path: its folder was renamed or moved, or the library folder
// has another drive letter and was added a second time. Such a record takes
// the "date added" of a record with the same file name, size and file time
// that left the library in this scan or lies under a scan folder that cannot
// be reached. Of several such records the one whose path ends most alike
// gives its date, then the earliest.
procedure TLibraryScannerThread.KeepDatesOfMovedFiles;
var
  Old: TStringList;

  function KeyOf(const AName: string; ASize: Int64): string;
  begin
    Result := LowerCase(AName) + '|' + IntToStr(ASize);
  end;

  procedure AddOld(ARec: PTrackInfo);
  begin
    if Assigned(ARec) and (ARec^.DateAdded > 0) and (ARec^.FileSize > 0) then
      Old.AddObject(KeyOf(ExtractFileName(ARec^.FilePath), ARec^.FileSize), TObject(ARec));
  end;

  function UnderUnreachedRoot(ARec: PTrackInfo): Boolean;
  var
    R: Integer;
    Dir: string;
  begin
    Result := False;
    if FRootsLost.Count = 0 then
      Exit;
    Dir := IncludeTrailingPathDelimiter(ARec^.FolderDir);
    for R := 0 to FRootsLost.Count - 1 do
      if StartsText(IncludeTrailingPathDelimiter(FRootsLost[R]), Dir) then
        Exit(True);
  end;

  function SameTail(const A, B: string): Integer;
  var
    LA, LB: string;
  begin
    LA := LowerCase(A);
    LB := LowerCase(B);
    Result := 0;
    while (Result < Length(LA)) and (Result < Length(LB)) and
          (LA[Length(LA) - Result] = LB[Length(LB) - Result]) do
      Inc(Result);
  end;

var
  I, K, First, Tail, BestTail: Integer;
  NewRec, Rec, Best: PTrackInfo;
  Key: string;
begin
  if FNewTracks.Count = 0 then
    Exit;
  Old := TStringList.Create;
  try
    Old.CaseSensitive := True;
    Old.UseLocale     := False;
    FLock.Enter;
    try
      for K := 0 to FExistingDict.Count - 1 do
      begin
        Rec := PTrackInfo(FExistingDict.Objects[K]);
        if not Assigned(Rec) then
          Continue;
        if (K > High(FExistingTaken)) or (not FExistingTaken[K]) or UnderUnreachedRoot(Rec) then
          AddOld(Rec);
      end;
      for K := 0 to FOfflineRecs.Count - 1 do
        AddOld(PTrackInfo(FOfflineRecs[K]));
      if Old.Count = 0 then
        Exit;
      Old.Duplicates := dupAccept;
      Old.Sorted     := True;

      for I := 0 to FNewTracks.Count - 1 do
      begin
        NewRec := PTrackInfo(FNewTracks[I]);
        Key    := KeyOf(ExtractFileName(NewRec^.FilePath), NewRec^.FileSize);
        if not Old.Find(Key, First) then
          Continue;
        while (First > 0) and (Old[First - 1] = Key) do
          Dec(First);
        Best     := nil;
        BestTail := -1;
        K := First;
        while (K < Old.Count) and (Old[K] = Key) do
        begin
          Rec := PTrackInfo(Old.Objects[K]);
          if SameFileStamp(NewRec^.LastModified, NewRec^.FileSize, Rec^.LastModified, Rec^.FileSize) then
          begin
            Tail := SameTail(NewRec^.FilePath, Rec^.FilePath);
            if (Tail > BestTail) or ((Tail = BestTail) and (Rec^.DateAdded < Best^.DateAdded)) then
            begin
              Best     := Rec;
              BestTail := Tail;
            end;
          end;
          Inc(K);
        end;
        if Assigned(Best) and (Best^.DateAdded < NewRec^.DateAdded) then
          NewRec^.DateAdded := Best^.DateAdded;
      end;
    finally
      FLock.Leave;
    end;
  finally
    Old.Free;
  end;
end;

// Marks the existing library record for APath as represented
// in FScannedTracks (FExistingDict is sorted, so IndexOf is a binary search)
procedure TLibraryScannerThread.MarkExistingTaken(const APath: string);
var
  Idx: integer;
begin
  if (not Assigned(FExistingDict)) or (Length(FExistingTaken) = 0) then
    Exit;
  Idx := FExistingDict.IndexOf(APath);
  if (Idx >= 0) and (Idx <= High(FExistingTaken)) then
    FExistingTaken[Idx] := True;
end;

// Keeps the existing library records of a folder that cannot be scanned
// (access denied, network hiccup, drive unplugged during the scan);
// they are never deleted. IncludeSubDirs = also everything below ADir.
// Records that are already in FScannedTracks are skipped (FExistingTaken).
procedure TLibraryScannerThread.CarryOverExistingUnder(const ADir: string; IncludeSubDirs: Boolean);
var
  K: integer;
  Src, Dst: PTrackInfo;
  DirWithSep, TrackDir: string;
begin
  DirWithSep := IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(ADir));
  // The links in this folder were not read either: keep the existing ones
  FLinkKeepDirs.AddObject(DirWithSep, TObject(PtrInt(Ord(IncludeSubDirs))));

  if (not Assigned(FExistingDict)) or (Length(FExistingTaken) = 0) then
    Exit;

  FLock.Enter;
  try
    for K := 0 to FExistingDict.Count - 1 do
    begin
      if (K > High(FExistingTaken)) or FExistingTaken[K] then
        Continue;

      Src := PTrackInfo(FExistingDict.Objects[K]);
      if not Assigned(Src) then
        Continue;

      TrackDir := IncludeTrailingPathDelimiter(Src^.FolderDir);
      if IncludeSubDirs then
      begin
        if not StartsText(DirWithSep, TrackDir) then
          Continue;
      end
      else if not SameText(DirWithSep, TrackDir) then
        Continue;

      New(Dst);
      try
        Dst^ := Src^;
        FScannedTracks.Add(Dst);
      except
        Dispose(Dst);
        raise;
      end;
      FExistingTaken[K] := True;
    end;
  finally
    FLock.Leave;
  end;
end;

// Keeps the existing record of one file that vanished or could
// not be read during the scan
procedure TLibraryScannerThread.CarryOverSingle(const APath: string);
var
  Idx: integer;
  Src, Dst: PTrackInfo;
begin
  if (APath = '') or (not Assigned(FExistingDict)) or (Length(FExistingTaken) = 0) then
    Exit;
  Idx := FExistingDict.IndexOf(APath);
  if (Idx < 0) or (Idx > High(FExistingTaken)) or FExistingTaken[Idx] then
    Exit;

  FLock.Enter;
  try
    Src := PTrackInfo(FExistingDict.Objects[Idx]);
    if not Assigned(Src) then
      Exit;
    New(Dst);
    try
      Dst^ := Src^;
      FScannedTracks.Add(Dst);
    except
      Dispose(Dst);
      raise;
    end;
    FExistingTaken[Idx] := True;
  finally
    FLock.Leave;
  end;
end;

{ True when the file can be opened for reading right now }
function FileOpens(const APath: string): Boolean;
var
  S: TStream;
begin
  try
    S := AuOpenFile(APath, fmOpenRead or fmShareDenyNone);
    S.Free;
    Result := True;
  except
    Result := False;
  end;
end;
procedure TLibraryScannerThread.ScanDirectory(const Dir: string);
var
  SR               : TSearchRec;
  FullPath         : string;
  CleanDir         : string;
  FileTime         : int64;
  FileSize         : int64;
  Idx, ThumbIdx    : integer;
  ThumbForce       : Boolean;
  ExistingTrack    : PTrackInfo;
  ClonedTrack      : PTrackInfo;
  AddedTrack       : PTrackInfo;
  ThumbHash        : string;
  TrackHasCover    : Boolean;
  CanCloneExisting : Boolean;
  FindRes          : integer;
  DirFailed        : Boolean;
  CountedAsAdded   : Boolean;
  CueDir           : TCueFolder;
  CueSheet         : TCueSheet;
  CueFileIdx       : Integer;
  CueTime          : Int64;
  PutBackHere      : array of string;
  RealName         : string;
  K                : Integer;
  Again            : Boolean;

  // Records the FindNext result so a listing that stops on an I/O error
  // (rather than ERROR_NO_MORE_FILES) can be detected after the loop
  function NextEntry: integer;
  begin
    FindRes := FindNext(SR);
    Result  := FindRes;
  end;

  procedure GenerateThumbIsolated(const AAudioFilePath, AThumbHash: string; NeedEmbeddedRead: Boolean;
    AForce: Boolean = False);
  var
    CoverBytes: TBytes;
  begin
    // The managed array starts as nil (silences a compiler hint)
    CoverBytes := nil;
    try
      FTempMeta := Default(TAudioMetadata);

      if NeedEmbeddedRead then
      begin
        FTempMeta := ReadTrackMetadata(AAudioFilePath, True);

        CoverBytes          := FTempMeta.CoverData;
        FTempMeta.CoverData := nil;
        FTempMeta           := Default(TAudioMetadata);

        FTempMeta.HasCover  := Length(CoverBytes) > 0;
        FTempMeta.CoverData := CoverBytes;
        CoverBytes          := nil;
      end;

      try
        GenerateAndCacheThumbnail(FTempMeta, AAudioFilePath, AThumbHash, AForce);
      except
        SetLength(FTempMeta.CoverData, 0);
      end;
    finally
      SetLength(CoverBytes, 0);
      FTempMeta := Default(TAudioMetadata);
    end;
  end;

  // The tracks of the cue sheet that splits AFile, in place of the file
  // itself. ATime: the later of the file's and the sheet's time, so a changed
  // sheet is read again.
  procedure ScanCueTracks(const AFile: string; const ASheet: TCueSheet; ASheetFile: Integer;
    ATime, ASize: Int64);
  var
    T, DictIdx, TIdx: Integer;
    VPath, Hash: string;
    Existing, Clone, Added: PTrackInfo;
    Force, IsNew, HadCover, Kept: Boolean;
  begin
    for T := 0 to High(ASheet.Files[ASheetFile].Tracks) do
    begin
      if Terminated then
        Exit;
      VPath := CueTrackPath(AFile, ASheet.Files[ASheetFile].Tracks[T].Number);
      Clone := nil;
      IsNew := True;
      Kept  := False;
      HadCover := True;
      try
        if FIsRefresh then
        begin
          DictIdx := FExistingDict.IndexOf(VPath);
          if DictIdx >= 0 then
          begin
            IsNew := False;
            Existing := PTrackInfo(FExistingDict.Objects[DictIdx]);
            FLock.Enter;
            try
              if (not FileNewerThanRecord(ATime, ASize, Existing^.LastModified, Existing^.FileSize)) and
                 not (FRecheckCuePages and (ASheet.CodePage > 0)) then
              begin
                New(Clone);
                Clone^ := Existing^;
              end;
            finally
              FLock.Leave;
            end;
            if Clone <> nil then
            begin
              FScannedTracks.Add(Clone);
              Clone := nil;
              if DictIdx <= High(FExistingTaken) then
                FExistingTaken[DictIdx] := True;
              Inc(FProgressCounter);
              Kept := True;
            end;
          end;
        end;

        if not Kept then
        begin
          FTempMeta := ReadTrackMetadata(VPath, False);
          HadCover  := FTempMeta.HasCover;
          // The file vanished: its record is kept only when the whole root
          // is gone (a drive that was unplugged)
          if not FileExists(LongPath(VPath)) then
          begin
            FTempMeta := Default(TAudioMetadata);
            if ScanRootGone(CleanDir) then
              CarryOverSingle(VPath);
            Continue;
          end;
          // The file is there but could not be read this time (in use by
          // another program): a track the library knows stays as it is
          if not FTempMeta.ReadOk then
          begin
            FTempMeta := Default(TAudioMetadata);
            CarryOverSingle(VPath);
            Continue;
          end;
          if IsNew then
            Inc(FTracksAdded)
          else
            Inc(FTracksModified);
          FHasChanges := True;
          AddTrackLocal(VPath, CleanDir, FTempMeta, ATime, ASize);
          MarkExistingTaken(VPath);
        end;

        // the album's thumbnail, once, from the first of its tracks
        if (T = 0) and (not Terminated) and (FScannedTracks.Count > 0) then
        begin
          Added := PTrackInfo(FScannedTracks[FScannedTracks.Count - 1]);
          Hash := GenerateAlbumHash(Added^.AlbumArtist, Added^.Album, Added^.FolderDir);
          if (Hash <> '') and (not FCheckedThumbs.Find(Hash, TIdx)) then
          begin
            FCheckedThumbs.Add(Hash);
            if (not Kept) and (not IsNew) then
              GenerateThumbIsolated(VPath, Hash, HadCover, True)
            else if ThumbNeeded(Hash, Force) then
              GenerateThumbIsolated(VPath, Hash, HadCover, Force);
          end;
        end;
      except
        if Assigned(Clone) then
          Dispose(Clone);
        FTempMeta := Default(TAudioMetadata);
        try
          CarryOverSingle(VPath);
        except
          // Never let recovery abort the scan
        end;
      end;
    end;
  end;

begin
  if Terminated then
    Exit;

  CueDir := nil;
  PutBackHere := nil;
  Inc(FScannedFolderCount);
  CleanDir := ExcludeTrailingPathDelimiter(Dir);

  FLock.Enter;
  try
    FCurrentDir := CleanDir;
  finally
    FLock.Leave;
  end;

  RateLimitThreadUI(Self, FLastUITick, @SyncProgress);

  DirFailed           := False;
  try
  try
    FindRes := FindFirst(LongPath(IncludeTrailingPathDelimiter(CleanDir) + '*.*'), faAnyFile, SR);
    // Keep the records when the folder exists but cannot be
    // listed, OR when its library root has disappeared (drive unplugged during
    // the scan). Only a folder that is really gone while its root is still
    // there is dropped (it was deleted or renamed).
    if (FindRes <> 0) and (DirectoryExists(LongPath(CleanDir)) or ScanRootGone(CleanDir)) then
    begin
      if not Terminated then
        CarryOverExistingUnder(CleanDir, True);
    end
    else if FindRes = 0 then
    begin
      // the cue sheets of this folder, read once
      if CueFilesEnabled then
      try
        CueDir := TCueFolder.Create(CleanDir);
      except
        // without its sheets the folder is read as plain files
        CueDir := nil;
      end;
      try
        repeat
          if Terminated then
            Break;
          if (SR.Name = '.') or (SR.Name = '..') then
            Continue;
          {$PUSH}{$WARN 5044 OFF} // faHidden / faSysFile / faSymLink: Windows-only (so is AulumicNS)
          if (SR.Attr and faHidden) = faHidden then
            Continue;
          if (SR.Attr and faSysFile) = faSysFile then
            Continue;
          if StartsText('$', SR.Name) or StartsText('.', SR.Name) then
            Continue;
          // a file that got its name back below may be listed once more
          Again := False;
          for K := 0 to High(PutBackHere) do
            if SameText(PutBackHere[K], SR.Name) then
              Again := True;
          if Again then
            Continue;
          // the files of a tag save are no tracks - except the old file of a
          // save that did not end, which is read under the name it gets back
          if Pos('.~.', SR.Name) > 0 then
          begin
            if ((SR.Attr and faDirectory) = faDirectory) or (not IsValidMusicFile(SR.Name)) or
               (not PutBackAside(CleanDir, SR.Name, RealName)) then
              Continue;
            SetLength(PutBackHere, Length(PutBackHere) + 1);
            PutBackHere[High(PutBackHere)] := RealName;
            SR.Name := RealName;
          end;

          FullPath := IncludeTrailingPathDelimiter(CleanDir) + SR.Name;

          if (SR.Attr and faDirectory) = faDirectory then
          begin
            if (SR.Attr and faSymLink) = 0 then
              ScanDirectory(FullPath);
            {$POP}
          end
          else
          begin
            // Each file has its own try..except, so a single malformed
            // file never aborts scanning the rest of the directory
            ClonedTrack := nil;
            CountedAsAdded := False;
            try
              // Virtual folder: its targets are stored in the library
              if IsAulLinkFile(SR.Name) then
                AddLinkLocal(FullPath)
              else if IsValidMusicFile(SR.Name) then
              begin
                FileTime := SR.Time;
                FileSize := SR.Size;

                // a file that a cue sheet splits appears as the sheet's
                // tracks, never as itself
                if Assigned(CueDir) and CueDir.SheetFor(FullPath, CueSheet, CueFileIdx, CueTime) then
                begin
                  if CueTime > FileTime then
                    FileTime := CueTime;
                  // the tracks are read with the sheet as it is now
                  ForgetCueSheets;
                  ScanCueTracks(FullPath, CueSheet, CueFileIdx, FileTime, FileSize);
                  RateLimitThreadUI(Self, FLastUITick, @SyncProgress);
                  Continue;
                end;

                if FIsRefresh then
                begin
                  Idx := FExistingDict.IndexOf(FullPath);
                  if Idx >= 0 then
                  begin
                    ExistingTrack    := PTrackInfo(FExistingDict.Objects[Idx]);
                    CanCloneExisting := False;
                    ClonedTrack      := nil;

                    // ExistingTrack^ is copied under the manager's lock, so
                    // UpdateRecord calls on the custodian thread cannot race
                    FLock.Enter;
                    try
                      if not FileNewerThanRecord(FileTime, FileSize,
                        ExistingTrack^.LastModified, ExistingTrack^.FileSize) then
                      begin
                        New(ClonedTrack);
                        ClonedTrack^     := ExistingTrack^;
                        CanCloneExisting := True;
                      end;
                    finally
                      FLock.Leave;
                    end;

                    // Once (FRecheckCue): a long FLAC or Monkey's Audio file
                    // the library knows as one track may carry a cue sheet
                    // in its tags
                    if CanCloneExisting and FRecheckCue and CueSheetInTags(SR.Name) and
                       (StrToIntDef(Copy(ClonedTrack^.DurationStr, 1, Pos(':', ClonedTrack^.DurationStr) - 1), 0) >= CueRecheckMinutes) then
                    begin
                      FTempMeta := ReadTrackTextTags(FullPath);
                      if (FTempMeta.CueSheet <> '') and EmbeddedCueSheet(FTempMeta.CueSheet, CueSheet, CueFileIdx) then
                      begin
                        FTempMeta := Default(TAudioMetadata);
                        Dispose(ClonedTrack);
                        ClonedTrack := nil;
                        ForgetCueSheets;
                        ScanCueTracks(FullPath, CueSheet, CueFileIdx, FileTime, FileSize);
                        RateLimitThreadUI(Self, FLastUITick, @SyncProgress);
                        Continue;
                      end;
                      FTempMeta := Default(TAudioMetadata);
                    end;

                    if CanCloneExisting then
                    begin
                      if ClonedTrack^.FileSize = 0 then
                      begin
                        ClonedTrack^.FileSize := FileSize;
                        FHasChanges           := True;
                        Inc(FTracksModified);
                      end;

                      FScannedTracks.Add(ClonedTrack);
                      // Now owned by FScannedTracks: keep using it via AddedTrack,
                      // and nil ClonedTrack so the except block never disposes it
                      AddedTrack  := ClonedTrack;
                      ClonedTrack := nil;
                      if Idx <= High(FExistingTaken) then
                        FExistingTaken[Idx] := True;
                      Inc(FProgressCounter);

                      ThumbHash := GenerateAlbumHash(AddedTrack^.AlbumArtist, AddedTrack^.Album, AddedTrack^.FolderDir);
                      if (ThumbHash <> '') and (not FCheckedThumbs.Find(ThumbHash, ThumbIdx)) then
                      begin
                        FCheckedThumbs.Add(ThumbHash);
                        if ThumbNeeded(ThumbHash, ThumbForce) then
                          GenerateThumbIsolated(FullPath, ThumbHash, True, ThumbForce);
                      end;
                      ThumbHash := '';

                      RateLimitThreadUI(Self, FLastUITick, @SyncProgress);
                      Continue;
                    end
                    else
                    begin
                      Inc(FTracksModified);
                    end;
                  end
                  else
                  begin
                    Inc(FTracksAdded);
                    CountedAsAdded := True;
                  end;
                end
                else
                begin
                  Inc(FTracksAdded);
                  CountedAsAdded := True;
                end;

                FTempMeta     := ReadTrackMetadata(FullPath, False);
                TrackHasCover := FTempMeta.HasCover;

                // The file vanished while it was being read.
                // Root gone (drive unplugged): keep its existing record.
                // Root still there: the file was deleted, so drop it.
                // Either way it is neither added nor modified.
                if not FileExists(LongPath(FullPath)) then
                begin
                  FTempMeta := Default(TAudioMetadata);
                  if CountedAsAdded then
                    Dec(FTracksAdded)
                  else
                    Dec(FTracksModified);
                  if ScanRootGone(CleanDir) then
                    CarryOverSingle(FullPath);
                  Continue;
                end;

                // The file is there but cannot be opened this time (still
                // being copied, held by another program): a track the library
                // knows stays as it is, a new one waits for the next scan -
                // stored now it would be a track without tags. A file that
                // opens but whose content the tag reader does not understand
                // is stored as ever, by its file name: it may play
                if (not FTempMeta.ReadOk) and not FileOpens(FullPath) then
                begin
                  FTempMeta := Default(TAudioMetadata);
                  if CountedAsAdded then
                    Dec(FTracksAdded)
                  else
                    Dec(FTracksModified);
                  // (a rebuild counts every file as added: whether the
                  // library knows this one is decided by its path)
                  CarryOverSingle(FullPath);
                  Continue;
                end;

                // A music file that carries a cue sheet in its tags, and that
                // no cue file beside it splits: its tracks, not the file
                if CueFilesEnabled and (FTempMeta.CueSheet <> '') and
                   EmbeddedCueSheet(FTempMeta.CueSheet, CueSheet, CueFileIdx) then
                begin
                  FTempMeta := Default(TAudioMetadata);
                  if CountedAsAdded then
                    Dec(FTracksAdded)
                  else
                    Dec(FTracksModified);
                  ForgetCueSheets;
                  ScanCueTracks(FullPath, CueSheet, CueFileIdx, FileTime, FileSize);
                  RateLimitThreadUI(Self, FLastUITick, @SyncProgress);
                  Continue;
                end;

                // A change only now that the file is there and gets its
                // record. Set before the file is read, a file that cannot be
                // opened (neither added nor modified) would make every scan
                // "have changes": the library replaced and saved each time.
                FHasChanges := True;
                AddTrackLocal(FullPath, CleanDir, FTempMeta, FileTime, FileSize);

                if (not Terminated) and Assigned(FScannedTracks) and (FScannedTracks.Count > 0) then
                begin
                  AddedTrack := PTrackInfo(FScannedTracks[FScannedTracks.Count - 1]);
                  if Assigned(AddedTrack) and SameFileName(AddedTrack^.FilePath, FullPath) then
                  begin
                    MarkExistingTaken(FullPath);
                    ThumbHash := GenerateAlbumHash(AddedTrack^.AlbumArtist, AddedTrack^.Album, AddedTrack^.FolderDir);
                    if (ThumbHash <> '') and (not FCheckedThumbs.Find(ThumbHash, ThumbIdx)) then
                    begin
                      FCheckedThumbs.Add(ThumbHash);
                      // A file changed outside AulumicNS may have a new
                      // cover: its album thumbnail is made again (once per album per
                      // scan). AulumicNS's own writes store the new file date, so they
                      // do not count as changed.
                      if not CountedAsAdded then
                        GenerateThumbIsolated(FullPath, ThumbHash, TrackHasCover, True)
                      else if ThumbNeeded(ThumbHash, ThumbForce) then
                        GenerateThumbIsolated(FullPath, ThumbHash, TrackHasCover, ThumbForce);
                    end;
                    ThumbHash := '';
                  end;
                end;

                RateLimitThreadUI(Self, FLastUITick, @SyncProgress);
              end;
            except
              // Swallow per-file exception and continue with the next file in Dir
              if Assigned(ClonedTrack) then
              begin
                Dispose(ClonedTrack); // allocated but never handed to FScannedTracks
                ClonedTrack := nil;
              end;
              FTempMeta := Default(TAudioMetadata);
              // Keep the existing record of a file that could
              // not be read this time
              try
                CarryOverSingle(FullPath);
              except
                // Never let recovery abort the scan
              end;
            end;
          end;
        until NextEntry <> 0;

        // 18 = ERROR_NO_MORE_FILES (normal end). Any other code means the
        // listing was cut short (network / device error).
        if (FindRes <> 0) and (FindRes <> 18) and (not Terminated) then
          DirFailed := True;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
  except
    // Listing failed part-way: keep this folder's records that were not seen yet
    DirFailed := True;
  end;

  // The listing broke off: keep everything not seen yet in this
  // folder AND below it (subfolders that were never reached)
  if DirFailed and (not Terminated) then
  begin
    try
      CarryOverExistingUnder(CleanDir, True);
    except
      // Never let recovery abort the scan
    end;
  end;
  finally
    CueDir.Free;
  end;
end;

// Reads one .aullink file found by the scan. All targets are kept, also the
// ones that cannot be reached right now.
procedure TLibraryScannerThread.AddLinkLocal(const ALinkPath: string);
var
  Targets: TStringList;
begin
  if FScannedLinks.IndexOf(ALinkPath) >= 0 then
    Exit;

  Targets := TStringList.Create;
  try
    Targets.CaseSensitive := False;
    if ParseAulLinkFile(ALinkPath, Targets, False) then
    begin
      FScannedLinks.AddObject(ALinkPath, Targets);
      Targets := nil; // owned by FScannedLinks now
    end
    else
      FLinkKeepFiles.Add(ALinkPath); // could not be read: keep the old entry
  finally
    Targets.Free;
  end;
end;

// True when an existing link was not read by this scan (its folder could not
// be listed, its drive was gone, or the file could not be read)
function TLibraryScannerThread.KeepsExistingLink(const ALinkPath: string): Boolean;
var
  I: Integer;
  LinkDir: string;
begin
  if FLinkKeepFiles.IndexOf(ALinkPath) >= 0 then
    Exit(True);

  LinkDir := IncludeTrailingPathDelimiter(ExtractFileDir(ALinkPath));
  for I := 0 to FLinkKeepDirs.Count - 1 do
  begin
    if PtrInt(FLinkKeepDirs.Objects[I]) <> 0 then
    begin
      if StartsText(FLinkKeepDirs[I], LinkDir) then
        Exit(True);
    end
    else if SameText(FLinkKeepDirs[I], LinkDir) then
      Exit(True);
  end;
  Result := False;
end;

procedure TLibraryScannerThread.Execute;
var
  I, J: integer;
  Track: PTrackInfo;
  TargetFolder: string;
  OfflineRoots: TStringList;
  ClonedTrack : PTrackInfo;
  IsOffline: Boolean;
begin
  FLastUITick         := GetTickCount64;
  FScanStarted        := Now;
  FScannedFolderCount := 0;
  // (a repair empties the cache anyway)
  FThumbUpgrade       := FIsRefresh and not ThumbCacheIsCurrent;
  FRecheckCue         := FIsRefresh and CueFilesEnabled and CueRecheckEmbedded;
  FRecheckCuePages    := FIsRefresh and CueFilesEnabled and CueRecheckCodePages;

  OfflineRoots := TStringList.Create;
  try
    try
      if not FIsRefresh then
      begin
        FLock.Enter;
        try
          FScanMsg         := STATUS_CLEANING_CACHE;
          FCurrentDir      := '';
          FProgressCounter := -1;
        finally
          FLock.Leave;
        end;
        TThread.Queue(Self, @SyncProgress);

        ClearThumbnailCache;

        FLock.Enter;
        try
          FScanMsg         := STATUS_REPAIRING_FULL;
          FProgressCounter := 0;
        finally
          FLock.Leave;
        end;
        TThread.Queue(Self, @SyncProgress);
      end
      else
      begin
        FLock.Enter;
        try
          FScanMsg         := STATUS_SCANNING_FULL;
          FProgressCounter := 0;
        finally
          FLock.Leave;
        end;
      end;

      for I := FFoldersToScan.Count - 1 downto 0 do
      begin
        if Terminated then
          Break;
        TargetFolder := IncludeTrailingPathDelimiter(FFoldersToScan[I]);

        if not DirectoryExists(LongPath(TargetFolder)) then
        begin
          OfflineRoots.Add(TargetFolder);
          FRootsOffline.Add(ExcludeTrailingPathDelimiter(TargetFolder));
          FLinkKeepDirs.AddObject(TargetFolder, TObject(PtrInt(1)));
          FFoldersToScan.Delete(I);
        end;
      end;

      if Assigned(FExistingDBRef) then
      begin
        FLock.Enter;
        try
          FExistingDict.Sorted := False;
          FExistingDict.BeginUpdate;
          try
            FExistingDict.Capacity := FExistingDBRef.Count;

            for I := 0 to FExistingDBRef.Count - 1 do
            begin
              if Terminated then
                Break;

              Track := PTrackInfo(FExistingDBRef[I]);
              if not Assigned(Track) then
                Continue;

              IsOffline := False;
              for J := 0 to OfflineRoots.Count - 1 do
              begin
                if StartsText(OfflineRoots[J], IncludeTrailingPathDelimiter(Track^.FolderDir)) then
                begin
                  IsOffline := True;
                  Break;
                end;
              end;

              if IsOffline then
              begin
                New(ClonedTrack);
                ClonedTrack^ := Track^;
                FScannedTracks.Add(ClonedTrack);
                FOfflineRecs.Add(Track);
              end
              else
              begin
                if Track^.FilePath <> '' then
                  FExistingDict.AddObject(Track^.FilePath, TObject(Track));
              end;
            end;
          finally
            FExistingDict.Sorted := True;
            FExistingDict.EndUpdate;
          end;
        finally
          FLock.Leave;
        end;
      end;

      // One "taken" flag per existing record (the sorted indices are final now)
      SetLength(FExistingTaken, FExistingDict.Count);
      for I := 0 to High(FExistingTaken) do
        FExistingTaken[I] := False;

      FLock.Enter;
      try
        FScanMsg         := STATUS_PREP_SCAN;
        FProgressCounter := 0;
      finally
        FLock.Leave;
      end;

      TThread.Queue(Self, @SyncProgress);

      FIsCounting       := True;
      FTotalFilesToScan := 0;
      // A refresh of a library that has tracks takes their
      // number as the total for the progress bar (SyncProgress raises it
      // when more files turn up). Counting the files first would walk every
      // folder a second time: half of the time of a scan without changes,
      // more on a network drive or one that has to wake up.
      if FIsRefresh and (FExistingDict.Count > 0) then
        FTotalFilesToScan := FExistingDict.Count
      else
        for I := 0 to FFoldersToScan.Count - 1 do
        begin
          if Terminated then
            Break;
          PreScanCount(FFoldersToScan[I]);
        end;
      FIsCounting := False;

      // Boundary between the pre-count and the actual scan. PreScanCount
      // swallows every error, so a drive unplugged while counting only shows
      // up as a low file count. Check the roots again here: a root that has
      // gone is skipped completely and keeps all of its records.
      if not Terminated then
        HandleLostRoots;

      if (not Terminated) and (FTotalFilesToScan > 0) then
        FScannedTracks.Capacity := FScannedTracks.Count + FTotalFilesToScan;

      FLock.Enter;
      try
        if not FIsRefresh then
          FScanMsg := STATUS_REPAIRING_FULL
        else
          FScanMsg := STATUS_SCANNING_FULL;
      finally
        FLock.Leave;
      end;

      TThread.Queue(Self, @SyncProgress);

      for I := 0 to FFoldersToScan.Count - 1 do
      begin
        if Terminated then
          Break;
        ScanDirectory(FFoldersToScan[I]);
      end;

      // A scan folder whose drive disappeared during the actual
      // scan keeps all of its existing records that were not re-read
      if not Terminated then
        HandleLostRoots;

      if not Terminated then
        KeepDatesOfMovedFiles;

      // every folder was there and read: the cache is complete at this size
      if (not Terminated) and (FRootsOffline.Count = 0) and (FRootsLost.Count = 0) then
      begin
        MarkThumbCacheCurrent;
        // ... and every file was looked at for a cue sheet of its own (a
        // rebuild reads all tags anyway)
        if FRecheckCue or not FIsRefresh then
          CueRecheckEmbedded := False;
        if FRecheckCuePages or not FIsRefresh then
          CueRecheckCodePages := False;
      end;

      if not Terminated then
      try
        TidyThumbnails((FRootsOffline.Count = 0) and (FRootsLost.Count = 0));
      except
        // the cache is tidied by a later scan; the library is not affected
      end;

    except
      // Swallowed (never kill the thread), but the scan is flagged as
      // failed, so HandleScannerFinished keeps the current library and
      // never commits an incomplete track list.
      FScanFailed := True;
    end;

  finally
    try
      if Assigned(OfflineRoots) then
        OfflineRoots.Free;
    except
      // Silent
    end;
  end;

  try
    if not Terminated then
      TThread.Queue(Self, @SyncProgress);
  except
    // Silent
  end;
end;

end.
