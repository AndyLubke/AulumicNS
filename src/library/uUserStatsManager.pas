unit uUserStatsManager;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - uUserStatsManager
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Stores / Loads the UserStats database (date added, number of times played,
  ratings etc.).

  Stored in the format of uDbStore: a snapshot
  (stats.adb) and a journal (stats.jnl). Every change (LogPlay, SetRating,
  SetFavorite, MigrateStats) appends the new state of its entry to the
  journal at once, so a play or a rating survives a crash; SaveToFile writes
  a new snapshot and starts a new journal (also when the journal has grown
  past STATS_JOURNAL_COMPACT_BYTES).
  =============================================================================}

interface

uses
  Classes, SysUtils, SyncObjs, DateUtils, uDbStore;

const
  { the kind of the snapshot file, as its first bytes say (also for a backup's check) }
  STATS_SNAPSHOT_MAGIC = 'AUNSSTAT';

type
  PUserTrackStats = ^TUserTrackStats;
  TUserTrackStats = record
    IsFavorite  : Boolean;
    Rating      : Integer;  // 0..5 (or 0..10)
    PlayCount   : Integer;
    LastPlayed  : Int64;
  end;

  { TUserStatsManager }
  TUserStatsManager = class
  private
    FStatsLedger     : TStringList;
    FFilePath        : string;
    FCriticalSection : TCriticalSection;
    FIsDirty         : Boolean;
    // Prevents overwriting a valid stats file if LoadFromFile failed
    FLoadFailed      : Boolean;
    // The file is there and could not be opened (another program holds it):
    // nothing is written, neither the file nor its journal
    FFileInUse       : Boolean;
    // The journal of the changes since the snapshot
    FJournal         : TDbJournal;
    FGeneration      : QWord;
    // The last snapshot could not be written, why, and the tick before which
    // the size of the journal starts no new one
    FSnapshotFailed  : Boolean;
    FSnapshotError   : string;
    FSnapshotRetryAt : QWord;

    procedure ClearLedger;
    // Appends the state of one entry (under the lock)
    procedure JournalEntry(const Fingerprint: string; Stats: PUserTrackStats);
    procedure ApplyJournalRecord(const AData: TBytes);
    function  ApplyJournal(AAtStart: Boolean): Integer;
    procedure ReadUnreadJournal;
    function  EntryOf(const Key: string): PUserTrackStats;
    function  TrackEntry(const APrimary, AFallback: string;
      out AFallbackStats: PUserTrackStats): PUserTrackStats;
    procedure StoreTrack(const APrimary, AFallback: string;
      AStats, AFallbackStats: PUserTrackStats);
  public
    // AFilePath: the snapshot (stats.adb); the journal is next to it (.jnl)
    constructor Create(const AFilePath: string);
    destructor Destroy; override;

    procedure LoadFromFile;
    procedure SaveToFile;

    // The key of a track's statistics, from its tags. The keys are stored in
    // the statistics file, so their form never changes: small ASCII letters,
    // Latin accents off, every other letter as the tag has it.
    function GenerateFingerprint(const Artist, Album, Title: string): string;
    // The same keys for a track whose search forms (uMetaUtils.SearchForm) are
    // at hand, which saves making the key form again for a tag in plain
    // ASCII: APrimary with the album artist, AFallback with the artist when
    // that gives another key (else '').
    procedure TrackFingerprints(const AArtist, AAlbumArtist, AAlbum, ATitle,
      ACleanArtist, ACleanAlbumArtist, ACleanAlbum, ACleanTitle: string;
      out APrimary, AFallback: string);

    // Migrates Rating, Favorite, PlayCount, and LastPlayed when tags are edited
    procedure MigrateStats(const OldPrimary, OldFallback, NewPrimary: string);

    // Core Interaction
    function GetStats(const Fingerprint: string): PUserTrackStats;
    function PeekStats(const Fingerprint: string): PUserTrackStats;
    procedure LogPlay(const Fingerprint: string);

    // Quick Actions
    procedure SetRating(const Fingerprint: string; ARating: Integer);
    procedure SetFavorite(const Fingerprint: string; AIsFavorite: Boolean);

    // The statistics of a track that has two keys (a library track: APrimary
    // with the album artist, AFallback with the artist, '' when they are the
    // same). Read: the primary entry, else the fallback entry. A write for a
    // library track always names both keys (see "writing").
    function PeekStatsOf(const APrimary, AFallback: string): PUserTrackStats;
    procedure LogPlayOf(const APrimary, AFallback: string);
    procedure SetRatingOf(const APrimary, AFallback: string; ARating: Integer);
    procedure SetFavoriteOf(const APrimary, AFallback: string; AIsFavorite: Boolean);

    // Writable like TLibraryManager.IsDirty (tests: False =
    // the destructor writes no snapshot, as after a crash)
    property IsDirty: Boolean read FIsDirty write FIsDirty;
    // The file could not be opened by LoadFromFile because another program
    // holds it. Nothing is saved until LoadFromFile has read it.
    property FileInUse: Boolean read FFileInUse;
    property FilePath: string read FFilePath;
    // Something is not on the disk as it should be: the last snapshot could
    // not be written, or a change since the last snapshot could not be
    // journaled (it is in memory only). Over with the next snapshot that is
    // written. Statistics that write nothing because their file was in use at
    // the start (FileInUse) have not failed.
    function SaveFailed: Boolean;
    // Why, as the system said it ('' when nothing has failed)
    function SaveError: string;
  end;

var
  // Global Singleton instance
  UserStatsManager: TUserStatsManager = nil;

implementation

uses uMetaUtils, uOSUtils, AuLog, uAppStrings;

const
  STATS_MAGIC                  = STATS_SNAPSHOT_MAGIC;
  STATS_JOURNAL_MAGIC          = 'AUNSSJNL';
  STATS_JOURNAL_COMPACT_BYTES  = 1024 * 1024;  // a new snapshot when the journal is larger
  JR_STATS_ENTRY               = 1;            // journal record: the state of one entry

// Strips control characters (#0..#31, especially Tab #9, CR, LF), so a
// fingerprint never contains a tab or a line break.
function SanitizeFingerprintToken(const S: string): string;
var
  I, WriteIdx, Len: Integer;
  C: Char;
  HasControl: Boolean;
begin
  Len := Length(S);
  if Len = 0 then
    Exit('');

  HasControl := False;
  for I := 1 to Len do
  begin
    if Ord(S[I]) < 32 then
    begin
      HasControl := True;
      Break;
    end;
  end;

  if not HasControl then
    Exit(Trim(S));

  SetLength(Result, Len);
  WriteIdx := 0;
  for I := 1 to Len do
  begin
    C := S[I];
    if C in [#9, #10, #13] then
    begin
      if (WriteIdx > 0) and (Result[WriteIdx] <> ' ') then
      begin
        Inc(WriteIdx);
        Result[WriteIdx] := ' ';
      end;
    end
    else if Ord(C) >= 32 then
    begin
      Inc(WriteIdx);
      Result[WriteIdx] := C;
    end;
  end;
  SetLength(Result, WriteIdx);
  Result := Trim(Result);
end;

{ TUserStatsManager }

constructor TUserStatsManager.Create(const AFilePath: string);
begin
  inherited Create;
  FFilePath                  := AFilePath;
  FCriticalSection           := TCriticalSection.Create;
  FStatsLedger               := TStringList.Create;
  FStatsLedger.Sorted        := True;
  FStatsLedger.Duplicates    := dupIgnore;
  FStatsLedger.CaseSensitive := False;
  // Plain (non-locale) comparison. The keys are fingerprints that are
  // already lower case and accent-free; the locale comparison (UTF-16
  // conversion + Windows call per comparison) makes every PeekStats slow, e.g.
  // for 'last played' auto-playlists over the whole library.
  FStatsLedger.UseLocale     := False;

  FIsDirty    := False;
  FLoadFailed := False;
  FJournal    := TDbJournal.Create(ChangeFileExt(AFilePath, '.jnl'), STATS_JOURNAL_MAGIC);
end;

destructor TUserStatsManager.Destroy;
begin
  SaveToFile; // Emergency auto-save on teardown
  ClearLedger;
  FStatsLedger.Free;
  FJournal.Free;
  FCriticalSection.Free;
  inherited Destroy;
end;

// Something a person did is in the entry
function HasActivity(AStats: PUserTrackStats): Boolean; inline;
begin
  Result := Assigned(AStats) and (AStats^.IsFavorite or (AStats^.Rating > 0) or
    (AStats^.PlayCount > 0) or (AStats^.LastPlayed > 0));
end;

function TUserStatsManager.EntryOf(const Key: string): PUserTrackStats;
var
  Idx: Integer;
begin
  Idx := FStatsLedger.IndexOf(Key);
  if Idx >= 0 then
    Result := PUserTrackStats(FStatsLedger.Objects[Idx])
  else
  begin
    New(Result);
    Result^ := Default(TUserTrackStats);
    FStatsLedger.AddObject(Key, TObject(Result));
  end;
end;

procedure TUserStatsManager.JournalEntry(const Fingerprint: string; Stats: PUserTrackStats);
var
  W: TDbWriter;
  WasFailed: Boolean;
begin
  if (Fingerprint = '') or (Stats = nil) then
    Exit;
  W := TDbWriter.Create;
  try
    W.U8(JR_STATS_ENTRY);
    W.Str(Fingerprint);
    W.Bool(Stats^.IsFavorite);
    W.I32(Stats^.Rating);
    W.I32(Stats^.PlayCount);
    W.I64(Stats^.LastPlayed);
    // A record that cannot be written leaves its change in memory only
    // (SaveFailed): logged the first time since the last snapshot. A held
    // journal takes nothing on purpose and is no failure.
    WasFailed := FJournal.Failed;
    FJournal.Append(W.Bytes);
    if FJournal.Failed and not WasFailed then
      AddLog(SafeFormat(FMT_LOG_STATS_JOURNAL_FAILED, [FJournal.LastError]), False, True);
  finally
    W.Free;
  end;
  // A snapshot that could not be written is not tried again at every change
  if (FJournal.Size > STATS_JOURNAL_COMPACT_BYTES) and
     ((not FSnapshotFailed) or (GetTickCount64 >= FSnapshotRetryAt)) then
    SaveToFile;
end;

procedure TUserStatsManager.ApplyJournalRecord(const AData: TBytes);
var
  R: TDbReader;
  Key: string;
  Stats: PUserTrackStats;
begin
  R := TDbReader.Create(AData);
  try
    if R.U8 <> JR_STATS_ENTRY then
      Exit;                          // a record of a newer version: skipped
    Key   := R.Str;
    if Key = '' then
      Exit;
    Stats := EntryOf(Key);
    Stats^.IsFavorite := R.Bool;
    Stats^.Rating     := R.I32;
    Stats^.PlayCount  := R.I32;
    Stats^.LastPlayed := R.I64;
  finally
    R.Free;
  end;
end;

// The journal of the snapshot over the entries, under the lock. AAtStart: the
// journals kept aside first, and the journal's file given half a second to
// become free; else one try of the journal alone. Returns the records read.
function TUserStatsManager.ApplyJournal(AAtStart: Boolean): Integer;
var
  Payloads: TList;
  I: Integer;
begin
  Payloads := TList.Create;
  try
    if AAtStart then
    begin
      FJournal.ReplayAside(FGeneration, Payloads);
      FJournal.Replay(FGeneration, Payloads);
    end
    else
      FJournal.Replay(FGeneration, Payloads, 1);
    Result := Payloads.Count;
    for I := 0 to Payloads.Count - 1 do
      try
        ApplyJournalRecord(PDbPayload(Payloads[I])^.Data);
      except
        // a damaged record (CRC was right): skipped
      end;
  finally
    FreePayloads(Payloads);
    Payloads.Free;
  end;
end;

// The journal could not be opened when the statistics were loaded: read now,
// under the lock, before an entry is changed - a change is written at once,
// and the write would put the journal aside unread
procedure TUserStatsManager.ReadUnreadJournal;
begin
  if FJournal.Unread and (ApplyJournal(False) > 0) then
    FIsDirty := True;
end;

procedure TUserStatsManager.ClearLedger;
var
  I: Integer;
begin
  if not Assigned(FStatsLedger) then
    Exit;

  for I := 0 to FStatsLedger.Count - 1 do
    if Assigned(FStatsLedger.Objects[I]) then
      Dispose(PUserTrackStats(FStatsLedger.Objects[I]));

  FStatsLedger.Clear;
end;

{ ---- the form of a key ----

  The keys are stored in the statistics file, so everything that shapes them
  belongs to the file's format and is kept here, apart from the routines the
  search and the screen use: the table of the accents a key drops, and the
  texts that stand for a missing artist or album tag. Nothing in this part
  may change - not a letter added to the table, not a reworded text: the
  ratings and play counts of every track with that letter, or without those
  tags, would no longer be found. }

const
  // What the library puts in place of a missing artist / album tag, as the
  // keys hold it
  KEY_UNKNOWN_ARTIST = 'Unknown Artist';
  KEY_UNKNOWN_ALBUM  = 'Unknown Album';

var
  // The texts shown for a missing tag are no longer those of the keys
  LabelsDiffer: Boolean = False;

// The accents a key drops: the Latin letters of U+00C0 .. U+017E that this
// table names lose theirs, every other character stays as it is
function KeyStripAccents(const S: string): string;
var
  I, OutLen: Integer;
  HasAccents: Boolean;
  WS, OutWS: UnicodeString;
  C: Word;

  procedure AppendAscii(Ch: WideChar); inline;
  begin
    Inc(OutLen);
    OutWS[OutLen] := Ch;
  end;

  procedure AppendTwoAscii(Ch1, Ch2: WideChar); inline;
  begin
    Inc(OutLen);
    OutWS[OutLen] := Ch1;
    Inc(OutLen);
    OutWS[OutLen] := Ch2;
  end;

begin
  OutWS := '';
  if S = '' then
    Exit('');

  HasAccents := False;
  for I := 1 to Length(S) do
  begin
    if Ord(S[I]) > 127 then
    begin
      HasAccents := True;
      Break;
    end;
  end;

  if not HasAccents then
    Exit(S);

  WS := UnicodeString(S);
  SetLength(OutWS, Length(WS) * 2);
  OutLen := 0;

  for I := 1 to Length(WS) do
  begin
    C := Ord(WS[I]);
    case C of
      $00C0..$00C5, $0100, $0102, $0104: AppendAscii('A');
      $00C6:                             AppendTwoAscii('A', 'E');
      $00C7, $0106, $0108, $010A, $010C: AppendAscii('C');
      $010E, $0110, $00D0:               AppendAscii('D');
      $00C8..$00CB, $0112, $0114,
      $0116, $0118, $011A:               AppendAscii('E');
      $011C, $011E, $0120, $0122:        AppendAscii('G');
      $00CC..$00CF, $0128, $012A,
      $012C, $012E, $0130:               AppendAscii('I');
      $0139, $013B, $013D, $0141:        AppendAscii('L');
      $00D1, $0143, $0145, $0147:        AppendAscii('N');
      $00D2..$00D6, $00D8, $014C,
      $014E, $0150:                      AppendAscii('O');
      $0152:                             AppendTwoAscii('O', 'E');
      $0154, $0156, $0158:               AppendAscii('R');
      $015A, $015C, $015E, $0160:        AppendAscii('S');
      $0162, $0164, $0166:               AppendAscii('T');
      $00D9..$00DC, $0168, $016A,
      $016C, $016E, $0170, $0172:        AppendAscii('U');
      $00DD, $0176, $0178:               AppendAscii('Y');
      $0179, $017B, $017D:               AppendAscii('Z');

      $00DF:                             AppendTwoAscii('s', 's');
      $00E0..$00E5, $0101, $0103, $0105: AppendAscii('a');
      $00E6:                             AppendTwoAscii('a', 'e');
      $00E7, $0107, $0109, $010B, $010D: AppendAscii('c');
      $010F, $0111, $00F0:               AppendAscii('d');
      $00E8..$00EB, $0113, $0115,
      $0117, $0119, $011B:               AppendAscii('e');
      $011D, $011F, $0121, $0123:        AppendAscii('g');
      $00EC..$00EF, $0129, $012B,
      $012D, $012F, $0131:               AppendAscii('i');
      $013A, $013C, $013E, $0142:        AppendAscii('l');
      $00F1, $0144, $0146, $0148:        AppendAscii('n');
      $00F2..$00F6, $00F8, $014D,
      $014F, $0151:                      AppendAscii('o');
      $0153:                             AppendTwoAscii('o', 'e');
      $0155, $0157, $0159:               AppendAscii('r');
      $015B, $015D, $015F, $0161:        AppendAscii('s');
      $0163, $0165, $0167:               AppendAscii('t');
      $00F9..$00FC, $0169, $016B,
      $016D, $016F, $0171, $0173:        AppendAscii('u');
      $00FD, $00FF, $0177:               AppendAscii('y');
      $017A, $017C, $017E:               AppendAscii('z');
    else
      AppendAscii(WS[I]);
    end;
  end;

  SetLength(OutWS, OutLen);
  Result := String(OutWS);
end;

// The text of an artist / album field as the keys know it
function KeyArtistText(const AArtist: string): string; inline;
begin
  if LabelsDiffer and (AArtist = LBL_UNKNOWN_ARTIST) then
    Result := KEY_UNKNOWN_ARTIST
  else
    Result := AArtist;
end;

function KeyAlbumText(const AAlbum: string): string; inline;
begin
  if LabelsDiffer and (AAlbum = LBL_UNKNOWN_ALBUM) then
    Result := KEY_UNKNOWN_ALBUM
  else
    Result := AAlbum;
end;

function TUserStatsManager.GenerateFingerprint(const Artist, Album, Title: string): string;
begin
  // Lowercase, stripped of accents and control characters, separated by a unique token
  Result := SanitizeFingerprintToken(LowerCase(KeyStripAccents(KeyArtistText(Artist)))) + '::' +
            SanitizeFingerprintToken(LowerCase(KeyStripAccents(KeyAlbumText(Album)))) + '::' +
            SanitizeFingerprintToken(LowerCase(KeyStripAccents(Title)));
end;

// The key form of the tag ARaw, whose search form is AClean. The search form
// of a text in plain ASCII is its key form (its small letters). With any
// other letter in it the two may differ (the search lowers capitals in every
// alphabet, a key keeps them), so the key form is made from the tag.
function KeyFormOf(const ARaw, AClean: string): string;
var
  I: Integer;
begin
  for I := 1 to Length(ARaw) do
    if Ord(ARaw[I]) > 127 then
      Exit(LowerCase(KeyStripAccents(ARaw)));
  Result := AClean;
end;

procedure TUserStatsManager.TrackFingerprints(const AArtist, AAlbumArtist, AAlbum, ATitle,
  ACleanArtist, ACleanAlbumArtist, ACleanAlbum, ACleanTitle: string;
  out APrimary, AFallback: string);
var
  KeyArtist, KeyAlbumArtist, Tail: string;
begin
  if LabelsDiffer and ((AArtist = LBL_UNKNOWN_ARTIST) or (AAlbumArtist = LBL_UNKNOWN_ARTIST) or
     (AAlbum = LBL_UNKNOWN_ALBUM)) then
  begin
    // the search forms are those of the texts shown: made from the key's
    APrimary := GenerateFingerprint(AAlbumArtist, AAlbum, ATitle);
    AFallback := GenerateFingerprint(AArtist, AAlbum, ATitle);
    if AFallback = APrimary then
      AFallback := '';
    Exit;
  end;
  KeyAlbumArtist := KeyFormOf(AAlbumArtist, ACleanAlbumArtist);
  KeyArtist      := KeyFormOf(AArtist, ACleanArtist);
  Tail := '::' + SanitizeFingerprintToken(KeyFormOf(AAlbum, ACleanAlbum)) +
          '::' + SanitizeFingerprintToken(KeyFormOf(ATitle, ACleanTitle));
  APrimary := SanitizeFingerprintToken(KeyAlbumArtist) + Tail;
  if KeyArtist <> KeyAlbumArtist then
    AFallback := SanitizeFingerprintToken(KeyArtist) + Tail
  else
    AFallback := '';
end;

procedure TUserStatsManager.MigrateStats(const OldPrimary, OldFallback, NewPrimary: string);
var
  SrcIdx, DstIdx: Integer;
  SrcStats, DstStats: PUserTrackStats;
begin
  if (NewPrimary = '') or SameText(OldPrimary, NewPrimary) then
    Exit;

  FCriticalSection.Enter;
  try
    ReadUnreadJournal;
    SrcStats := nil;

    if OldPrimary <> '' then
    begin
      SrcIdx := FStatsLedger.IndexOf(OldPrimary);
      if SrcIdx >= 0 then
        SrcStats := PUserTrackStats(FStatsLedger.Objects[SrcIdx]);
    end;

    // An entry without activity under the primary key hides nothing: the
    // fallback key is asked as if there were none
    if (not HasActivity(SrcStats)) and (OldFallback <> '') and
       (not SameText(OldFallback, NewPrimary)) then
    begin
      SrcIdx := FStatsLedger.IndexOf(OldFallback);
      if SrcIdx >= 0 then
        SrcStats := PUserTrackStats(FStatsLedger.Objects[SrcIdx]);
    end;

    // Only an entry that holds user activity is moved
    if not HasActivity(SrcStats) then
      Exit;

    DstIdx := FStatsLedger.IndexOf(NewPrimary);
    if DstIdx >= 0 then
    begin
      DstStats := PUserTrackStats(FStatsLedger.Objects[DstIdx]);
      if Assigned(DstStats) and (DstStats <> SrcStats) then
      begin
        if SrcStats^.IsFavorite then
          DstStats^.IsFavorite := True;
        if SrcStats^.Rating > DstStats^.Rating then
          DstStats^.Rating := SrcStats^.Rating;
        if SrcStats^.PlayCount > DstStats^.PlayCount then
          DstStats^.PlayCount := SrcStats^.PlayCount;
        if SrcStats^.LastPlayed > DstStats^.LastPlayed then
          DstStats^.LastPlayed := SrcStats^.LastPlayed;
        FIsDirty := True;
        JournalEntry(NewPrimary, DstStats);
      end;
    end
    else
    begin
      New(DstStats);
      DstStats^ := SrcStats^;
      FStatsLedger.AddObject(NewPrimary, TObject(DstStats));
      FIsDirty := True;
      JournalEntry(NewPrimary, DstStats);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TUserStatsManager.GetStats(const Fingerprint: string): PUserTrackStats;
var
  Idx: Integer;
begin
  Result := nil;
  if Fingerprint = '' then
    Exit;

  FCriticalSection.Enter;
  try
    Idx := FStatsLedger.IndexOf(Fingerprint);

    if Idx >= 0 then
      Result := PUserTrackStats(FStatsLedger.Objects[Idx])
    else
    begin
      New(Result);
      Result^.IsFavorite := False;
      Result^.Rating     := 0;
      Result^.PlayCount  := 0;
      Result^.LastPlayed := 0;

      FStatsLedger.AddObject(Fingerprint, TObject(Result));
      FIsDirty := True;
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TUserStatsManager.PeekStats(const Fingerprint: string): PUserTrackStats;
var
  Idx: Integer;
begin
  Result := nil;
  if Fingerprint = '' then
    Exit;

  FCriticalSection.Enter;
  try
    Idx := FStatsLedger.IndexOf(Fingerprint);
    if Idx >= 0 then
      Result := PUserTrackStats(FStatsLedger.Objects[Idx]);
  finally
    FCriticalSection.Leave;
  end;
end;

{ ---- writing ----

  A library track has up to two keys, and an entry may be under either: the
  readers take the primary entry and, without one, the fallback entry. So a
  write for a track goes through TrackEntry / StoreTrack: the primary entry
  begins with what the fallback entry holds, and the fallback entry - where
  there is one - is kept the same, or it would show again what was changed
  as soon as the primary entry is empty (an entry without activity is not
  stored). A fallback entry is never made here. }

// The entry to change for a track with these keys, under the lock.
// AFallbackStats: the entry under the fallback key, nil without one.
function TUserStatsManager.TrackEntry(const APrimary, AFallback: string;
  out AFallbackStats: PUserTrackStats): PUserTrackStats;
var
  Idx: Integer;
begin
  ReadUnreadJournal;
  AFallbackStats := nil;
  if (AFallback <> '') and not SameText(AFallback, APrimary) then
  begin
    Idx := FStatsLedger.IndexOf(AFallback);
    if Idx >= 0 then
      AFallbackStats := PUserTrackStats(FStatsLedger.Objects[Idx]);
  end;
  Result := EntryOf(APrimary);
  if (not HasActivity(Result)) and HasActivity(AFallbackStats) then
    Result^ := AFallbackStats^;
end;

// The changed entry of TrackEntry into the journal, and into the fallback
// entry
procedure TUserStatsManager.StoreTrack(const APrimary, AFallback: string;
  AStats, AFallbackStats: PUserTrackStats);
begin
  FIsDirty := True;
  JournalEntry(APrimary, AStats);
  if Assigned(AFallbackStats) then
  begin
    AFallbackStats^ := AStats^;
    JournalEntry(AFallback, AFallbackStats);
  end;
end;

procedure TUserStatsManager.LogPlayOf(const APrimary, AFallback: string);
var
  Stats, Second: PUserTrackStats;
begin
  if APrimary = '' then
    Exit;

  FCriticalSection.Enter;
  try
    Stats := TrackEntry(APrimary, AFallback, Second);
    Inc(Stats^.PlayCount);
    Stats^.LastPlayed := DateTimeToUnix(Now, False);
    StoreTrack(APrimary, AFallback, Stats, Second);
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TUserStatsManager.SetRatingOf(const APrimary, AFallback: string; ARating: Integer);
var
  Stats, Second: PUserTrackStats;
begin
  if APrimary = '' then
    Exit;

  FCriticalSection.Enter;
  try
    Stats := TrackEntry(APrimary, AFallback, Second);
    if Stats^.Rating <> ARating then
    begin
      Stats^.Rating     := ARating;
      Stats^.IsFavorite := (ARating >= 5);
      StoreTrack(APrimary, AFallback, Stats, Second);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TUserStatsManager.SetFavoriteOf(const APrimary, AFallback: string; AIsFavorite: Boolean);
var
  Stats, Second: PUserTrackStats;
begin
  if APrimary = '' then
    Exit;

  FCriticalSection.Enter;
  try
    Stats := TrackEntry(APrimary, AFallback, Second);
    if Stats^.IsFavorite <> AIsFavorite then
    begin
      Stats^.IsFavorite := AIsFavorite;
      if AIsFavorite then
        Stats^.Rating := 5
      else
        Stats^.Rating := 0;
      StoreTrack(APrimary, AFallback, Stats, Second);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TUserStatsManager.PeekStatsOf(const APrimary, AFallback: string): PUserTrackStats;
begin
  Result := PeekStats(APrimary);
  if (Result = nil) and (AFallback <> '') then
    Result := PeekStats(AFallback);
end;

// A track known by one key alone (a file that is not in the library)
procedure TUserStatsManager.LogPlay(const Fingerprint: string);
begin
  LogPlayOf(Fingerprint, '');
end;

procedure TUserStatsManager.SetRating(const Fingerprint: string; ARating: Integer);
begin
  SetRatingOf(Fingerprint, '', ARating);
end;

procedure TUserStatsManager.SetFavorite(const Fingerprint: string; AIsFavorite: Boolean);
begin
  SetFavoriteOf(Fingerprint, '', AIsFavorite);
end;

// Reads the snapshot (stats.adb), then the journal of its
// generation. Snapshot body: count, then per entry fingerprint, favorite,
// rating, play count, last played (Unix time).
procedure TUserStatsManager.LoadFromFile;
var
  Body: TBytes;
  Err, Key, BackupPath: string;
  Gen: QWord;
  R: TDbReader;
  N, I: Integer;
  Stats: PUserTrackStats;
  Fav: Boolean;
  Rating, Plays: Integer;
  Last: Int64;
  Found: TDbLoad;
begin
  FCriticalSection.Enter;
  try
    ClearLedger;
    FIsDirty    := False;
    FLoadFailed := False;
    FGeneration := 0;
    FJournal.Held := False;
    Found := LoadSnapshotEx(FFilePath, STATS_MAGIC, Gen, Body, Err);
    FFileInUse := Found = dlInUse;
    if Found = dlLoaded then
    begin
      R := TDbReader.Create(Body);
      try
        try
          N := R.Count(4 + 1 + 4 + 4 + 8);
          FStatsLedger.Capacity := N;
          for I := 0 to N - 1 do
          begin
            Key    := R.Str;
            Fav    := R.Bool;
            Rating := R.I32;
            Plays  := R.I32;
            Last   := R.I64;
            if Key = '' then
              Continue;
            Stats := EntryOf(Key);
            Stats^.IsFavorite := Fav;
            Stats^.Rating     := Rating;
            Stats^.PlayCount  := Plays;
            Stats^.LastPlayed := Last;
          end;
          FGeneration := Gen;
        except
          on E: Exception do
          begin
            ClearLedger;
            Err := E.Message;
          end;
        end;
      finally
        R.Free;
      end;
    end;
    if FFileInUse then
    begin
      // Held by another program, not damaged: no copy, and nothing is
      // written until the file has been read
      FLoadFailed := True;
      AddLog(SafeFormat(FMT_LOG_STATS_IN_USE, [Err]), False, True);
    end
    else if Err <> '' then
    begin
      // An unreadable file is never overwritten by an empty
      // ledger: kept as a backup first
      FLoadFailed := True;
      AddLog(SafeFormat(FMT_LOG_STATS_LOAD_FAILED, [Err]), False, True);
      if BackupFileOnce(FFilePath, BackupPath) then
      begin
        AddLog(SafeFormat(FMT_LOG_STATS_BACKUP, [BackupPath]), False, True);
        // its journal too: the next play or rating would empty it
        BackupFileOnce(FJournal.FileName, BackupPath);
        FLoadFailed := False;
      end;
    end;
    // a journal next to a file that was not read belongs to that file: it is
    // neither read nor written
    FJournal.Held := FLoadFailed;

    // The changes since that snapshot (merged into the next one)
    if (not FLoadFailed) and (ApplyJournal(True) > 0) then
      FIsDirty := True;
  finally
    FCriticalSection.Leave;
  end;
end;

procedure TUserStatsManager.SaveToFile;
var
  W: TDbWriter;
  I, N: Integer;
  Stats: PUserTrackStats;
  Err: string;
  Body: TBytes;
begin
  FCriticalSection.Enter;
  try
    // Never overwrite an existing stats file after a failed
    // load unless it was backed up first (FIsDirty stays True)
    if FLoadFailed and (FFileInUse or FileExists(FFilePath)) then
      Exit;
    ReadUnreadJournal;
    if not FIsDirty then
      Exit;

    { only entries with user activity are kept }
    N := 0;
    for I := 0 to FStatsLedger.Count - 1 do
    begin
      Stats := PUserTrackStats(FStatsLedger.Objects[I]);
      if Assigned(Stats) and
         ((Stats^.Rating > 0) or Stats^.IsFavorite or (Stats^.PlayCount > 0)) then
        Inc(N);
    end;
    W := TDbWriter.Create;
    try
      W.U32(N);
      for I := 0 to FStatsLedger.Count - 1 do
      begin
        Stats := PUserTrackStats(FStatsLedger.Objects[I]);
        if Assigned(Stats) and
           ((Stats^.Rating > 0) or Stats^.IsFavorite or (Stats^.PlayCount > 0)) then
        begin
          W.Str(SanitizeFingerprintToken(FStatsLedger[I]));
          W.Bool(Stats^.IsFavorite);
          W.I32(Stats^.Rating);
          W.I32(Stats^.PlayCount);
          W.I64(Stats^.LastPlayed);
        end;
      end;
      Body := W.Bytes;
    finally
      W.Free;
    end;

    if SaveSnapshot(FFilePath, STATS_MAGIC, FGeneration + 1, Body, Err) then
    begin
      Inc(FGeneration);
      FIsDirty    := False;
      FLoadFailed := False;
      FSnapshotFailed := False;
      FSnapshotError  := '';
      // the journal now starts after the new snapshot
      FJournal.StartAfterSnapshot(FGeneration);
    end
    else
    begin
      FSnapshotFailed  := True;
      FSnapshotError   := Err;
      FSnapshotRetryAt := GetTickCount64 + SNAPSHOT_RETRY_MS;
      AddLog(SafeFormat(FMT_LOG_STATS_SAVE_FAILED, [Err]), False, True);
    end;
  finally
    FCriticalSection.Leave;
  end;
end;

function TUserStatsManager.SaveFailed: Boolean;
begin
  Result := FSnapshotFailed or FJournal.Failed;
end;

function TUserStatsManager.SaveError: string;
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

function SameConstText(const A, B: string): Boolean;
begin
  Result := A = B;
end;

initialization
  LabelsDiffer := not (SameConstText(LBL_UNKNOWN_ARTIST, KEY_UNKNOWN_ARTIST) and
                       SameConstText(LBL_UNKNOWN_ALBUM, KEY_UNKNOWN_ALBUM));

end.
