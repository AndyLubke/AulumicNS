unit uPlaylistStore;

{ ==============================================================================
  AulumicNS - uPlaylistStore
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  All playlists and auto-playlists of AulumicNS in the format of uDbStore
  (as the library): Data\Playlists\playlists.adb (snapshot) and
  playlists.jnl (journal).

  One record per playlist (TStoredPlaylist): the name, the kind (normal /
  auto), the per-playlist view (grouping, header and track format, the
  collapsed groups), the auto-playlist's query, the entries (path and the
  cached tags of uPlaylistFile.TPlaylistEntry, so a track outside the
  library is shown without reading its file) and the last selected file.

  Every change journals the whole record at once (PUT) or its removal (DEL),
  so a crash loses no playlist edit; Save writes a new snapshot (at exit and
  when the journal has grown past PL_JOURNAL_COMPACT_BYTES). The Default
  playlist always exists and cannot be removed or renamed. Names are unique
  (case-insensitive). UI thread only (no lock).
  Covered by Tests\TestPlaylistStore.pas.
  =============================================================================}

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uDbStore, uPlaylistFile;

const
  { the kind of the snapshot file, as its first bytes say (also for a backup's check) }
  PLAYLISTS_SNAPSHOT_MAGIC = 'AUNSPLST';

type
  TPlaylistKind = (pkNormal, pkAuto);

  PStoredPlaylist = ^TStoredPlaylist;
  TStoredPlaylist = record
    Name      : string;
    Kind      : TPlaylistKind;
    GroupMode : Integer;          // Ord(TGroupingMode); -1 = the default
    HeaderFmt : string;           // '' = the default
    TrackFmt  : string;           // '' = the default
    Query     : string;           // auto-playlists
    Entries   : TPlaylistEntries; // normal playlists
    Collapsed : array of string;  // header texts / albums of collapsed groups
    LastFile  : string;           // the selected track when the playlist was left
    SortMode  : Integer;          // the order of the groups shown (0 = as added)
    TopFile   : string;           // the track at the top of the list when the playlist was left
    FlatCols  : string;           // the columns of its flat list ('' = the default; the pane's text)
    FlatSort  : string;           // the columns its flat list is sorted by ('' = playlist order)
    Modified  : TDateTime;
  end;

  { TPlaylistStore }

  TPlaylistStore = class
  private
    FFile: string;
    FJournal: TDbJournal;
    FGeneration: QWord;
    FItems: TFPList;              // PStoredPlaylist
    FDirty: Boolean;
    FRevision: Integer;
    FLoadFailed: Boolean;
    FFileInUse: Boolean;
    FSnapshotTries: Integer;
    FSnapshotFailed: Boolean;     // the last snapshot could not be written
    FSnapshotError: string;
    FSnapshotRetryAt: QWord;      // no snapshot for the journal's size before this tick
    FDefaultName: string;
    procedure ClearItems;
    procedure EnsureDefault;
    procedure JournalAppend(const ARecord: TBytes);
    procedure JournalPut(P: PStoredPlaylist);
    procedure JournalDelete(const AName: string);
    procedure ApplyJournalRecord(const AData: TBytes; const AKeepName: string = '');
    function ApplyJournal(AAtStart: Boolean; const AKeepName: string = ''): Integer;
    procedure ReadUnreadJournal(const AKeepName: string = '');
    procedure PutItem(const AItem: TStoredPlaylist);
    procedure MarkChanged;
  public
    { AFile: the snapshot (playlists.adb); ADefaultName: the Default playlist }
    constructor Create(const AFile, ADefaultName: string);
    destructor Destroy; override;
    procedure Load;
    procedure Save;
    function Count: Integer;
    function Item(I: Integer): PStoredPlaylist;
    function IndexOf(const AName: string): Integer;
    function Find(const AName: string): PStoredPlaylist;
    function IsDefault(const AName: string): Boolean;
    { a new playlist (nil when the name is taken or empty) }
    function Add(const AName: string; AKind: TPlaylistKind): PStoredPlaylist;
    function Rename(const AOldName, ANewName: string): Boolean;
    function Delete(const AName: string): Boolean;
    { after the caller changed P's fields: journaled at once }
    procedure Changed(P: PStoredPlaylist);
    procedure SetEntries(P: PStoredPlaylist; const AEntries: TPlaylistEntries);
    { AName, or AName (2), AName (3) ... when it is taken }
    function UniqueName(const AName: string): string;
    { the Default playlist, then the normal playlists, then the
      auto-playlists (each sorted); AList.Objects = Ord(TPlaylistKind) }
    procedure GetNames(AList: TStrings);
    property Dirty: Boolean read FDirty;
    { counts every change of a playlist, its name or the list of them (also
      one a load brought) }
    property Revision: Integer read FRevision;
    property DefaultName: string read FDefaultName;
    property FileName: string read FFile;
    { the file of the store that Load could not open because another program
      holds it: the snapshot (nothing is saved or journaled until Load has
      read it) or the journal (read again before the next change is written;
      a list shown meanwhile lacks its changes). '' when both were read. }
    function FileInUse: string;
    { something is not on the disk as it should be: the last snapshot could
      not be written, or a change since the last snapshot could not be
      journaled (that change is in memory only). Over with the next snapshot
      that is written. A store that writes nothing because its file was in
      use at the start (FileInUse) has not failed. }
    function SaveFailed: Boolean;
    { why, as the system said it ('' when nothing has failed) }
    function SaveError: string;
    { how often a snapshot was written or tried }
    property SnapshotTries: Integer read FSnapshotTries;
  end;

{ a name a playlist may have: trimmed, no control characters }
function CleanPlaylistName(const AName: string): string;

implementation

uses
  uOSUtils, AuLog, uAppStrings;

const
  PL_MAGIC                 = PLAYLISTS_SNAPSHOT_MAGIC;
  PL_JOURNAL_MAGIC         = 'AUNSPJNL';
  PL_JOURNAL_COMPACT_BYTES = 8 * 1024 * 1024;
  JR_PL_PUT                = 1;
  JR_PL_DELETE             = 2;

function CleanPlaylistName(const AName: string): string;
var
  I: Integer;
begin
  Result := AName;
  for I := 1 to Length(Result) do
    if Ord(Result[I]) < 32 then Result[I] := ' ';
  Result := Trim(Result);
end;

procedure WriteEntry(W: TDbWriter; const E: TPlaylistEntry);
begin
  W.Str(E.FilePath);
  W.Str(E.Title);
  W.Str(E.Artist);
  W.Str(E.AlbumArtist);
  W.Str(E.Album);
  W.Str(E.Genre);
  W.Str(E.DurationStr);
  W.I32(E.TrackNum);
  W.I32(E.DiscNum);
  W.I32(E.Year);
  W.Str(E.DateStr);
  W.I32(E.SampleRate);
  W.I32(E.BitDepth);
end;

function ReadEntry(R: TDbReader): TPlaylistEntry;
begin
  Result := Default(TPlaylistEntry);
  Result.FilePath    := R.Str;
  Result.Title       := R.Str;
  Result.Artist      := R.Str;
  Result.AlbumArtist := R.Str;
  Result.Album       := R.Str;
  Result.Genre       := R.Str;
  Result.DurationStr := R.Str;
  Result.TrackNum    := R.I32;
  Result.DiscNum     := R.I32;
  Result.Year        := R.I32;
  Result.DateStr     := R.Str;
  Result.SampleRate  := R.I32;
  Result.BitDepth    := R.I32;
  Result.HasGenre        := True;
  Result.HasExtendedInfo := True;
end;

const
  ENTRY_MIN_BYTES = 9 * 4 + 5 * 4;

const
  VIEW_MARK = #1;
  VIEW_SORT = 'sort=';
  VIEW_TOP  = 'top=';
  VIEW_COLS = 'cols=';
  VIEW_FLAT_SORT = 'fsort=';

procedure WritePlaylist(W: TDbWriter; const P: TStoredPlaylist);
var
  I, N: Integer;
begin
  W.Str(P.Name);
  W.U8(Ord(P.Kind));
  W.I32(P.GroupMode);
  W.Str(P.HeaderFmt);
  W.Str(P.TrackFmt);
  W.Str(P.Query);
  W.Str(P.LastFile);
  W.Dbl(P.Modified);
  { The file has no version number, and every build must be able to read
    it: the view values travel in the list of collapsed names, as entries
    that start with VIEW_MARK (no header text does). A build that does not
    know them takes them for names of groups that are not there. }
  N := Length(P.Collapsed);
  if P.SortMode <> 0 then Inc(N);
  if P.TopFile <> '' then Inc(N);
  if P.FlatCols <> '' then Inc(N);
  if P.FlatSort <> '' then Inc(N);
  W.U32(N);
  for I := 0 to High(P.Collapsed) do W.Str(P.Collapsed[I]);
  if P.SortMode <> 0 then W.Str(VIEW_MARK + VIEW_SORT + IntToStr(P.SortMode));
  if P.TopFile <> '' then W.Str(VIEW_MARK + VIEW_TOP + P.TopFile);
  if P.FlatCols <> '' then W.Str(VIEW_MARK + VIEW_COLS + P.FlatCols);
  if P.FlatSort <> '' then W.Str(VIEW_MARK + VIEW_FLAT_SORT + P.FlatSort);
  W.U32(Length(P.Entries));
  for I := 0 to High(P.Entries) do WriteEntry(W, P.Entries[I]);
end;

function ReadPlaylist(R: TDbReader): TStoredPlaylist;
var
  I, N, M: Integer;
  K: Byte;
  S: string;
begin
  Result := Default(TStoredPlaylist);
  Result.Name      := R.Str;
  K                := R.U8;
  if K > Ord(High(TPlaylistKind)) then K := 0;
  Result.Kind      := TPlaylistKind(K);
  Result.GroupMode := R.I32;
  Result.HeaderFmt := R.Str;
  Result.TrackFmt  := R.Str;
  Result.Query     := R.Str;
  Result.LastFile  := R.Str;
  Result.Modified  := R.Dbl;
  N := R.Count(4);
  SetLength(Result.Collapsed, N);
  M := 0;
  for I := 0 to N - 1 do
  begin
    S := R.Str;
    if (S <> '') and (S[1] = VIEW_MARK) then
    begin
      Delete(S, 1, 1);
      if Copy(S, 1, Length(VIEW_SORT)) = VIEW_SORT then
        Result.SortMode := StrToIntDef(Copy(S, Length(VIEW_SORT) + 1, MaxInt), 0)
      else if Copy(S, 1, Length(VIEW_TOP)) = VIEW_TOP then
        Result.TopFile := Copy(S, Length(VIEW_TOP) + 1, MaxInt)
      else if Copy(S, 1, Length(VIEW_COLS)) = VIEW_COLS then
        Result.FlatCols := Copy(S, Length(VIEW_COLS) + 1, MaxInt)
      else if Copy(S, 1, Length(VIEW_FLAT_SORT)) = VIEW_FLAT_SORT then
        Result.FlatSort := Copy(S, Length(VIEW_FLAT_SORT) + 1, MaxInt);
      Continue;
    end;
    Result.Collapsed[M] := S;
    Inc(M);
  end;
  SetLength(Result.Collapsed, M);
  N := R.Count(ENTRY_MIN_BYTES);
  SetLength(Result.Entries, N);
  for I := 0 to N - 1 do Result.Entries[I] := ReadEntry(R);
end;

{ TPlaylistStore }

constructor TPlaylistStore.Create(const AFile, ADefaultName: string);
begin
  inherited Create;
  FFile := AFile;
  FDefaultName := ADefaultName;
  FItems := TFPList.Create;
  FJournal := TDbJournal.Create(ChangeFileExt(AFile, '.jnl'), PL_JOURNAL_MAGIC);
  EnsureDefault;
end;

destructor TPlaylistStore.Destroy;
begin
  if FDirty then Save;
  ClearItems;
  FItems.Free;
  FJournal.Free;
  inherited Destroy;
end;

procedure TPlaylistStore.ClearItems;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do Dispose(PStoredPlaylist(FItems[I]));
  FItems.Clear;
end;

procedure TPlaylistStore.EnsureDefault;
var
  P: PStoredPlaylist;
begin
  if IndexOf(FDefaultName) >= 0 then Exit;
  New(P);
  P^ := Default(TStoredPlaylist);
  P^.Name := FDefaultName;
  P^.GroupMode := -1;
  FItems.Insert(0, P);
end;

function TPlaylistStore.Count: Integer;
begin
  Result := FItems.Count;
end;

function TPlaylistStore.Item(I: Integer): PStoredPlaylist;
begin
  Result := PStoredPlaylist(FItems[I]);
end;

function TPlaylistStore.IndexOf(const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    if SameText(PStoredPlaylist(FItems[I])^.Name, AName) then Exit(I);
  Result := -1;
end;

function TPlaylistStore.Find(const AName: string): PStoredPlaylist;
var
  I: Integer;
begin
  I := IndexOf(AName);
  if I >= 0 then Result := Item(I) else Result := nil;
end;

function TPlaylistStore.IsDefault(const AName: string): Boolean;
begin
  Result := SameText(AName, FDefaultName);
end;

procedure TPlaylistStore.MarkChanged;
begin
  FDirty := True;
  if FRevision = High(Integer) then FRevision := 0 else Inc(FRevision);
end;

procedure TPlaylistStore.PutItem(const AItem: TStoredPlaylist);
var
  I: Integer;
  P: PStoredPlaylist;
begin
  if AItem.Name = '' then Exit;
  I := IndexOf(AItem.Name);
  if I >= 0 then
    Item(I)^ := AItem
  else
  begin
    New(P);
    P^ := AItem;
    FItems.Add(P);
  end;
end;

{ ---- journal ---- }

{ One record into the journal. A record that cannot be written leaves its
  change in memory only (SaveFailed); logged the first time since the last
  snapshot. A held journal takes nothing on purpose and is no failure. }
procedure TPlaylistStore.JournalAppend(const ARecord: TBytes);
var
  WasFailed: Boolean;
begin
  WasFailed := FJournal.Failed;
  FJournal.Append(ARecord);
  if FJournal.Failed and not WasFailed then
    AddLog(SafeFormat(FMT_LOG_PLAYLISTS_JOURNAL_FAILED, [FJournal.LastError]), False, True);
end;

procedure TPlaylistStore.JournalPut(P: PStoredPlaylist);
var
  W: TDbWriter;
begin
  W := TDbWriter.Create;
  try
    W.U8(JR_PL_PUT);
    WritePlaylist(W, P^);
    JournalAppend(W.Bytes);
  finally
    W.Free;
  end;
  { a snapshot that could not be written is not tried again at every change:
    each try writes all playlists into a temporary file for nothing }
  if (FJournal.Size > PL_JOURNAL_COMPACT_BYTES) and
     ((not FSnapshotFailed) or (GetTickCount64 >= FSnapshotRetryAt)) then Save;
end;

procedure TPlaylistStore.JournalDelete(const AName: string);
var
  W: TDbWriter;
begin
  W := TDbWriter.Create;
  try
    W.U8(JR_PL_DELETE);
    W.Str(AName);
    JournalAppend(W.Bytes);
  finally
    W.Free;
  end;
end;

{ AKeepName: the playlist of this name is left as it is }
procedure TPlaylistStore.ApplyJournalRecord(const AData: TBytes; const AKeepName: string);
var
  R: TDbReader;
  T: Byte;
  I: Integer;
  Put: TStoredPlaylist;
  Name: string;
begin
  R := TDbReader.Create(AData);
  try
    T := R.U8;
    if T = JR_PL_PUT then
    begin
      Put := ReadPlaylist(R);
      if (AKeepName = '') or not SameText(Put.Name, AKeepName) then PutItem(Put);
    end
    else if T = JR_PL_DELETE then
    begin
      Name := R.Str;
      if (AKeepName <> '') and SameText(Name, AKeepName) then Exit;
      I := IndexOf(Name);
      if I >= 0 then
      begin
        Dispose(Item(I));
        FItems.Delete(I);
      end;
    end;
  finally
    R.Free;
  end;
end;

{ The journal of the snapshot over the playlists. AAtStart: the journals kept
  aside first, and the journal's file given half a second to become free;
  else one try of the journal alone. Returns the records read. }
function TPlaylistStore.ApplyJournal(AAtStart: Boolean; const AKeepName: string): Integer;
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
        ApplyJournalRecord(PDbPayload(Payloads[I])^.Data, AKeepName);
      except
        // a damaged record (its CRC was right): skipped
      end;
  finally
    FreePayloads(Payloads);
    Payloads.Free;
  end;
end;

{ The journal could not be opened by Load: read now, before a change is
  written (which would put the file aside unread). AKeepName: the playlist
  the caller is changing - its pointer stays valid and its content is the
  caller's. }
procedure TPlaylistStore.ReadUnreadJournal(const AKeepName: string);
begin
  if not FJournal.Unread then Exit;
  if ApplyJournal(False, AKeepName) > 0 then
  begin
    MarkChanged;
    EnsureDefault;
  end;
end;

function TPlaylistStore.SaveFailed: Boolean;
begin
  Result := FSnapshotFailed or FJournal.Failed;
end;

function TPlaylistStore.SaveError: string;
begin
  if FSnapshotFailed then Result := FSnapshotError
  else if FJournal.Failed then Result := FJournal.LastError
  else Result := '';
end;

function TPlaylistStore.FileInUse: string;
begin
  if FFileInUse then Result := FFile
  else if FJournal.Unread then Result := FJournal.FileName
  else Result := '';
end;

{ ---- load / save ---- }

procedure TPlaylistStore.Load;
var
  Body: TBytes;
  Err, BackupPath: string;
  Gen: QWord;
  R: TDbReader;
  N, I: Integer;
  Found: TDbLoad;
begin
  ClearItems;
  FDirty := False;
  FLoadFailed := False;
  FSnapshotFailed := False;
  FSnapshotError := '';
  FGeneration := 0;
  FJournal.Held := False;
  Found := LoadSnapshotEx(FFile, PL_MAGIC, Gen, Body, Err);
  FFileInUse := Found = dlInUse;
  if Found = dlLoaded then
  begin
    R := TDbReader.Create(Body);
    try
      try
        N := R.Count(8);
        for I := 0 to N - 1 do PutItem(ReadPlaylist(R));
        FGeneration := Gen;
      except
        on E: Exception do
        begin
          ClearItems;
          Err := E.Message;
        end;
      end;
    finally
      R.Free;
    end;
  end;
  if FFileInUse then
  begin
    { held by another program, not damaged: no copy, and nothing is written
      until the file has been read }
    FLoadFailed := True;
    AddLog(SafeFormat(FMT_LOG_PLAYLISTS_IN_USE, [Err]), False, True);
  end
  else if Err <> '' then
  begin
    FLoadFailed := True;
    AddLog(SafeFormat(FMT_LOG_PLAYLISTS_LOAD_FAILED, [Err]), False, True);
    if BackupFileOnce(FFile, BackupPath) then
    begin
      AddLog(SafeFormat(FMT_LOG_PLAYLISTS_BACKUP, [BackupPath]), False, True);
      BackupFileOnce(FJournal.FileName, BackupPath);
      FLoadFailed := False;
    end;
  end;
  { a journal next to a snapshot that was not read belongs to that snapshot:
    it is neither read nor written }
  FJournal.Held := FLoadFailed;
  if (not FLoadFailed) and (ApplyJournal(True) > 0) then MarkChanged;
  EnsureDefault;
end;

procedure TPlaylistStore.Save;
var
  W: TDbWriter;
  I: Integer;
  Err: string;
begin
  if FLoadFailed and (FFileInUse or FileExists(FFile)) then Exit;
  ReadUnreadJournal;
  W := TDbWriter.Create;
  try
    W.U32(FItems.Count);
    for I := 0 to FItems.Count - 1 do WritePlaylist(W, Item(I)^);
    Inc(FSnapshotTries);
    if SaveSnapshot(FFile, PL_MAGIC, FGeneration + 1, W.Bytes, Err) then
    begin
      Inc(FGeneration);
      FLoadFailed := False;
      FSnapshotFailed := False;
      FSnapshotError := '';
      FJournal.StartAfterSnapshot(FGeneration);
      FDirty := False;
    end
    else
    begin
      FSnapshotFailed := True;
      FSnapshotError := Err;
      FSnapshotRetryAt := GetTickCount64 + SNAPSHOT_RETRY_MS;
      AddLog(SafeFormat(FMT_LOG_PLAYLISTS_SAVE_FAILED, [Err]), False, True);
    end;
  finally
    W.Free;
  end;
end;

{ ---- changes ---- }

function TPlaylistStore.Add(const AName: string; AKind: TPlaylistKind): PStoredPlaylist;
var
  N: string;
begin
  Result := nil;
  ReadUnreadJournal;
  N := CleanPlaylistName(AName);
  if (N = '') or (IndexOf(N) >= 0) then Exit;
  New(Result);
  Result^ := Default(TStoredPlaylist);
  Result^.Name := N;
  Result^.Kind := AKind;
  Result^.GroupMode := -1;
  Result^.Modified := Now;
  FItems.Add(Result);
  MarkChanged;
  JournalPut(Result);
end;

function TPlaylistStore.Rename(const AOldName, ANewName: string): Boolean;
var
  P: PStoredPlaylist;
  N, Old: string;
  J: Integer;
begin
  Result := False;
  ReadUnreadJournal;
  N := CleanPlaylistName(ANewName);
  P := Find(AOldName);
  if (P = nil) or (N = '') or IsDefault(AOldName) or IsDefault(N) then Exit;
  J := IndexOf(N);
  if (J >= 0) and (Item(J) <> P) then Exit;
  Old := P^.Name;
  P^.Name := N;
  P^.Modified := Now;
  MarkChanged;
  { the new name first: cut off between the two records (a crash, a full
    disk), the playlist is there under both names, never under none. A name
    that only changed its capitals is one record - the record of the new
    name takes the old one's place, and a delete of the old name would take
    the playlist away again }
  JournalPut(P);
  if not SameText(Old, N) then JournalDelete(Old);
  Result := True;
end;

function TPlaylistStore.Delete(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  ReadUnreadJournal;
  if IsDefault(AName) then Exit;
  I := IndexOf(AName);
  if I < 0 then Exit;
  Dispose(Item(I));
  FItems.Delete(I);
  MarkChanged;
  JournalDelete(AName);
  Result := True;
end;

procedure TPlaylistStore.Changed(P: PStoredPlaylist);
begin
  if P = nil then Exit;
  ReadUnreadJournal(P^.Name);
  P^.Modified := Now;
  MarkChanged;
  JournalPut(P);
end;

procedure TPlaylistStore.SetEntries(P: PStoredPlaylist; const AEntries: TPlaylistEntries);
begin
  if P = nil then Exit;
  ReadUnreadJournal(P^.Name);
  P^.Entries := Copy(AEntries);
  Changed(P);
end;

function TPlaylistStore.UniqueName(const AName: string): string;
var
  Base: string;
  K: Integer;
begin
  Base := CleanPlaylistName(AName);
  if Base = '' then Base := 'Playlist';
  Result := Base;
  K := 2;
  while IndexOf(Result) >= 0 do
  begin
    Result := Format('%s (%d)', [Base, K]);
    Inc(K);
  end;
end;

procedure TPlaylistStore.GetNames(AList: TStrings);
var
  Normal, Auto: TStringList;
  I: Integer;
  P: PStoredPlaylist;
begin
  AList.Clear;
  AList.AddObject(FDefaultName, TObject(PtrInt(Ord(pkNormal))));
  Normal := TStringList.Create;
  Auto := TStringList.Create;
  try
    Normal.CaseSensitive := False;
    Auto.CaseSensitive := False;
    for I := 0 to FItems.Count - 1 do
    begin
      P := Item(I);
      if IsDefault(P^.Name) then Continue;
      if P^.Kind = pkAuto then Auto.Add(P^.Name) else Normal.Add(P^.Name);
    end;
    Normal.Sort;
    Auto.Sort;
    for I := 0 to Normal.Count - 1 do AList.AddObject(Normal[I], TObject(PtrInt(Ord(pkNormal))));
    for I := 0 to Auto.Count - 1 do AList.AddObject(Auto[I], TObject(PtrInt(Ord(pkAuto))));
  finally
    Normal.Free;
    Auto.Free;
  end;
end;

end.
