unit TestPlaylistStore;

{$mode ObjFPC}{$H+}
{$codepage UTF8}

{ ==============================================================================
  AulumicNS tests - TestPlaylistStore
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The playlist store (uPlaylistStore: playlists.adb + playlists.jnl): every
  field survives save + reload; adding, renaming, changing and deleting
  survive without a save (the journal, as after a crash); the Default
  playlist always exists and cannot be renamed or deleted; names are unique
  (case-insensitive) and listed Default, playlists, auto-playlists.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uPlaylistFile, uPlaylistStore;

type
  TTestPlaylistStore = class(TTestCase)
  private
    FDir, FFile: string;
    function NewStore: TPlaylistStore;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure SaveAndReloadKeepsEveryField;
    procedure ChangesSurviveWithoutASave;
    procedure DefaultAlwaysExists;
    procedure NamesAreUniqueAndListedInOrder;
    procedure ARenameCutShortLosesNoPlaylist;
    procedure AJournalInUseAtTheStartIsKeptAside;
    procedure ASnapshotHeldAtTheStartKeepsItsJournal;
    procedure ASnapshotHeldByAWriterIsNotReplaced;
    procedure AfterTryAgainTheStoreWorksAsEver;
    procedure AJournalKeptAsideIsReadAtTheNextStart;
    procedure ADamagedRecordInTheMiddleLosesOnlyItself;
    procedure AJournalWithADamagedHeaderIsKeptAside;
    procedure AFailedSnapshotIsNotTriedAgainAtEveryChange;
    procedure AChangeThatCannotBeWrittenIsRemembered;
  end;

implementation

uses
  uDbStore, TestHelpers;

const
  DEF = 'Default PlayList';

function Entry(const APath, ATitle: string; ANo: Integer): TPlaylistEntry;
begin
  Result := Default(TPlaylistEntry);
  Result.FilePath := APath;
  Result.Title := ATitle;
  Result.Artist := 'Antonín Dvořák';
  Result.AlbumArtist := 'Wiener Philharmoniker';
  Result.Album := 'Symphonie Nr. 9';
  Result.Genre := 'Klassik';
  Result.DurationStr := '12:01';
  Result.TrackNum := ANo;
  Result.DiscNum := 1;
  Result.Year := 1985;
  Result.DateStr := '1985-03-01';
  Result.SampleRate := 96000;
  Result.BitDepth := 24;
end;

procedure TTestPlaylistStore.SetUp;
begin
  FDir := CreateTestDir;
  FFile := FDir + 'playlists.adb';
end;

procedure TTestPlaylistStore.TearDown;
begin
  RemoveTestTree(FDir);
end;

function TTestPlaylistStore.NewStore: TPlaylistStore;
begin
  Result := TPlaylistStore.Create(FFile, DEF);
  Result.Load;
end;

procedure TTestPlaylistStore.SaveAndReloadKeepsEveryField;
var
  S: TPlaylistStore;
  P: PStoredPlaylist;
  E: TPlaylistEntries;
begin
  S := NewStore;
  try
    P := S.Add('Jazz Classics', pkNormal);
    AssertNotNull('Added', P);
    P^.GroupMode := 1;
    P^.HeaderFmt := '%album% (%year%)';
    P^.TrackFmt := '%title%';
    P^.LastFile := 'E:\Klassik\b.flac';
    P^.SortMode := 3;
    P^.TopFile := 'E:\Klassik\a.flac';
    SetLength(P^.Collapsed, 1);
    P^.Collapsed[0] := 'Symphonie Nr. 9';
    E := nil;
    SetLength(E, 2);
    E[0] := Entry('E:\Klassik\a.flac', 'Largo', 2);
    E[1] := Entry('E:\Klassik\b.flac', 'Scherzo', 3);
    S.SetEntries(P, E);
    P := S.Add('Recently Added', pkAuto);
    P^.Query := '%added% IN LAST 30d';
    S.Changed(P);
    S.Save;
    AssertFalse('Clean after the save', S.Dirty);
  finally
    S.Free;
  end;
  S := NewStore;
  try
    AssertFalse('Nothing to merge', S.Dirty);
    AssertEquals('Three playlists (with Default)', 3, S.Count);
    P := S.Find('jazz classics');
    AssertNotNull('Found (any case)', P);
    AssertEquals('Grouping', 1, P^.GroupMode);
    AssertEquals('Header format', '%album% (%year%)', P^.HeaderFmt);
    AssertEquals('Track format', '%title%', P^.TrackFmt);
    AssertEquals('Last file', 'E:\Klassik\b.flac', P^.LastFile);
    AssertEquals('Sort mode', 3, P^.SortMode);
    AssertEquals('Top file', 'E:\Klassik\a.flac', P^.TopFile);
    AssertEquals('The view values are no collapsed names', 1, Length(P^.Collapsed));
    AssertEquals('Collapsed group', 'Symphonie Nr. 9', P^.Collapsed[0]);
    AssertEquals('Entries', 2, Length(P^.Entries));
    AssertEquals('Path', 'E:\Klassik\b.flac', P^.Entries[1].FilePath);
    AssertEquals('Title', 'Scherzo', P^.Entries[1].Title);
    AssertEquals('Artist', 'Antonín Dvořák', P^.Entries[1].Artist);
    AssertEquals('Album artist', 'Wiener Philharmoniker', P^.Entries[1].AlbumArtist);
    AssertEquals('Album', 'Symphonie Nr. 9', P^.Entries[1].Album);
    AssertEquals('Genre', 'Klassik', P^.Entries[1].Genre);
    AssertEquals('Length', '12:01', P^.Entries[1].DurationStr);
    AssertEquals('Track', 3, P^.Entries[1].TrackNum);
    AssertEquals('Disc', 1, P^.Entries[1].DiscNum);
    AssertEquals('Year', 1985, P^.Entries[1].Year);
    AssertEquals('Date', '1985-03-01', P^.Entries[1].DateStr);
    AssertEquals('Rate', 96000, P^.Entries[1].SampleRate);
    AssertEquals('Bits', 24, P^.Entries[1].BitDepth);
    P := S.Find('Recently Added');
    AssertNotNull('Auto-playlist', P);
    AssertTrue('Kind', P^.Kind = pkAuto);
    AssertEquals('No sort mode set', 0, P^.SortMode);
    AssertEquals('No top file set', '', P^.TopFile);
    AssertEquals('Query', '%added% IN LAST 30d', P^.Query);
  finally
    S.Free;
  end;
end;

procedure TTestPlaylistStore.ChangesSurviveWithoutASave;
var
  S: TPlaylistStore;
  P: PStoredPlaylist;
  E: TPlaylistEntries;
  Snap, Jnl: TBytes;
begin
  S := NewStore;
  try
    S.Add('First', pkNormal);
    S.Add('Gone', pkNormal);
    S.Save;
    { after the snapshot: only in the journal }
    P := S.Find('First');
    E := nil;
    SetLength(E, 1);
    E[0] := Entry('D:\x.flac', 'X', 1);
    S.SetEntries(P, E);
    AssertTrue('Renamed', S.Rename('First', 'Renamed'));
    AssertTrue('Deleted', S.Delete('Gone'));
    S.Add('New', pkAuto);
    S.Save;   // the state above is in the snapshot now ...
  finally
    S.Free;
  end;
  { ... and once more without a snapshot: only journal records }
  S := NewStore;
  try
    P := S.Find('Renamed');
    P^.LastFile := 'D:\x.flac';
    S.Changed(P);
    S.Add('Journal only', pkNormal);
    S.Delete('New');
    { a crash: the files as they are now (the destructor saves a snapshot) }
    Snap := ReadFileBytes(FFile);
    Jnl := ReadFileBytes(ChangeFileExt(FFile, '.jnl'));
  finally
    S.Free;
  end;
  WriteFileBytes(FFile, Snap);
  WriteFileBytes(ChangeFileExt(FFile, '.jnl'), Jnl);
  S := NewStore;
  try
    AssertTrue('Replayed: changes to merge', S.Dirty);
    AssertNull('The old name is gone', S.Find('First'));
    P := S.Find('Renamed');
    AssertNotNull('Renamed playlist', P);
    AssertEquals('Its entries', 1, Length(P^.Entries));
    AssertEquals('Change from the journal', 'D:\x.flac', P^.LastFile);
    AssertNull('Deleted before the snapshot', S.Find('Gone'));
    AssertNotNull('Added in the journal', S.Find('Journal only'));
    AssertNull('Deleted in the journal', S.Find('New'));
  finally
    S.Free;
  end;
end;

{ A rename is two records in the journal. Cut off behind the first one (a
  crash, a full disk), the playlist must still be there - under both names
  rather than under none. A rename that only changes capitals is one record }
procedure TTestPlaylistStore.ARenameCutShortLosesNoPlaylist;
var
  S: TPlaylistStore;
  Snap, Jnl: TBytes;
  P, Last, Len: Integer;
begin
  S := NewStore;
  try
    S.Add('First', pkNormal);
    S.Add('Other', pkNormal);
    S.Save;
    AssertTrue('Renamed', S.Rename('First', 'Renamed'));
    AssertTrue('Capitals only', S.Rename('Other', 'OTHER'));
    Snap := ReadFileBytes(FFile);
    Jnl := ReadFileBytes(ChangeFileExt(FFile, '.jnl'));
  finally
    S.Free;
  end;
  { the whole journal: both renames }
  WriteFileBytes(FFile, Snap);
  WriteFileBytes(ChangeFileExt(FFile, '.jnl'), Jnl);
  S := NewStore;
  try
    AssertNotNull('Renamed', S.Find('Renamed'));
    AssertNull('The old name is gone', S.Find('First'));
    AssertNotNull('The playlist renamed in capitals is there', S.Find('OTHER'));
    AssertEquals('under its new spelling', 'OTHER', S.Find('other')^.Name);
  finally
    S.Free;
  end;
  { the journal cut off behind the first record of the first rename: the
    header is 24 bytes, each record its length, a checksum and its bytes }
  P := 24;
  Last := P;
  Len := Jnl[P] or (Jnl[P + 1] shl 8) or (Jnl[P + 2] shl 16) or (Jnl[P + 3] shl 24);
  Last := P + 8 + Len;
  WriteFileBytes(FFile, Snap);
  WriteFileBytes(ChangeFileExt(FFile, '.jnl'), Copy(Jnl, 0, Last));
  S := NewStore;
  try
    AssertTrue('The playlist is still there, under one of its names',
      (S.Find('Renamed') <> nil) or (S.Find('First') <> nil));
  finally
    S.Free;
  end;
end;

{ The journal cannot be opened at the start (another program holds it for a
  moment): what it holds was not read, so it must not be emptied by the next
  change - it is kept aside }
procedure TTestPlaylistStore.AJournalInUseAtTheStartIsKeptAside;
var
  J: TDbJournal;
  F: string;
  Lock: TFileStream;
  L: TList;
  SR: TSearchRec;
  OldSize: Int64;
  Aside: Integer;
  B: TBytes;
begin
  F := FDir + 'test.jnl';
  B := TBytes.Create(1, 2, 3, 4, 5, 6, 7, 8);
  J := TDbJournal.Create(F, 'AUNSTEST');
  try
    AssertTrue(J.Reset(7));
    AssertTrue(J.Append(B));
    AssertTrue(J.Append(B));
  finally
    J.Free;
  end;
  OldSize := Length(ReadFileBytes(F));
  L := TList.Create;
  J := TDbJournal.Create(F, 'AUNSTEST');
  try
    Lock := TFileStream.Create(F, fmOpenRead or fmShareExclusive);
    try
      AssertEquals('Nothing could be read', 0, J.Replay(7, L));
    finally
      Lock.Free;
    end;
    AssertTrue('The next change is written', J.Append(B));
  finally
    J.Free;
    L.Free;
  end;
  Aside := 0;
  if FindFirst(F + '.unread*', faAnyFile, SR) = 0 then
  begin
    repeat
      if SR.Size = OldSize then Inc(Aside);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  AssertEquals('The journal that was not read is kept aside, whole', 1, Aside);
end;

{ playlists.adb is held by another program at the start: neither it nor its
  journal is touched by what is done meanwhile }
procedure TTestPlaylistStore.ASnapshotHeldAtTheStartKeepsItsJournal;
var
  S: TPlaylistStore;
  Hold: TFileStream;
  Snap, Jnl: TBytes;
begin
  S := NewStore;
  try
    S.Add('In the snapshot', pkNormal);
    S.Save;
    S.Add('In the journal', pkNormal);
    { a crash: the files as they are now (the destructor saves a snapshot) }
    Snap := ReadFileBytes(FFile);
    Jnl := ReadFileBytes(ChangeFileExt(FFile, '.jnl'));
  finally
    S.Free;
  end;
  WriteFileBytes(FFile, Snap);
  WriteFileBytes(ChangeFileExt(FFile, '.jnl'), Jnl);
  S := TPlaylistStore.Create(FFile, DEF);
  try
    Hold := TFileStream.Create(FFile, fmOpenRead or fmShareExclusive);
    try
      S.Load;
    finally
      Hold.Free;
    end;
    S.Add('Made meanwhile', pkNormal);
  finally
    S.Free;
  end;
  S := NewStore;
  try
    AssertNotNull('The playlist of the snapshot', S.Find('In the snapshot'));
    AssertNotNull('The playlist of the journal', S.Find('In the journal'));
  finally
    S.Free;
  end;
end;

{ The same with a program that has the file open for writing and lets others
  read: the good file is not replaced by the playlists of this session }
procedure TTestPlaylistStore.ASnapshotHeldByAWriterIsNotReplaced;
var
  S: TPlaylistStore;
  Hold: TFileStream;
  SR: TSearchRec;
begin
  S := NewStore;
  try
    S.Add('In the snapshot', pkNormal);
    S.Save;
  finally
    S.Free;
  end;
  S := TPlaylistStore.Create(FFile, DEF);
  try
    Hold := TFileStream.Create(FFile, fmOpenReadWrite or fmShareDenyWrite);
    try
      S.Load;
    finally
      Hold.Free;
    end;
    S.Add('Made meanwhile', pkNormal);
  finally
    S.Free;                          // saves what it has, as at the exit
  end;
  if FindFirst(FFile + '.*.bak', faAnyFile, SR) = 0 then
  begin
    FindClose(SR);
    Fail('A copy was made of a file that is not damaged');
  end;
  S := NewStore;
  try
    AssertNotNull('The playlist of the snapshot', S.Find('In the snapshot'));
  finally
    S.Free;
  end;
end;

{ What the message at the start does: the store says which file is held, and
  a second Load after the other program let go reads everything }
procedure TTestPlaylistStore.AfterTryAgainTheStoreWorksAsEver;
var
  S: TPlaylistStore;
  Hold: TFileStream;
begin
  S := NewStore;
  try
    S.Add('In the snapshot', pkNormal);
    S.Save;
    AssertEquals('Nothing held', '', S.FileInUse);
  finally
    S.Free;
  end;
  S := TPlaylistStore.Create(FFile, DEF);
  try
    Hold := TFileStream.Create(FFile, fmOpenRead or fmShareExclusive);
    try
      S.Load;
    finally
      Hold.Free;
    end;
    AssertEquals('The snapshot is named', FFile, S.FileInUse);
    AssertEquals('Only the Default playlist meanwhile', 1, S.Count);
    S.Load;
    AssertEquals('Read at the second try', '', S.FileInUse);
    AssertNotNull('The playlist of the snapshot', S.Find('In the snapshot'));
    AssertNotNull('A new one', S.Add('Made afterwards', pkNormal));
  finally
    S.Free;
  end;
  S := TPlaylistStore.Create(FFile, DEF);
  try
    Hold := TFileStream.Create(ChangeFileExt(FFile, '.jnl'), fmOpenRead or fmShareExclusive);
    try
      S.Load;
    finally
      Hold.Free;
    end;
    AssertEquals('The journal is named', ChangeFileExt(FFile, '.jnl'), S.FileInUse);
    S.Load;
    AssertEquals('Read at the second try', '', S.FileInUse);
    AssertNotNull('Both are there', S.Find('In the snapshot'));
    AssertNotNull('Both are there', S.Find('Made afterwards'));
  finally
    S.Free;
  end;
end;

function TestRecord(AValue: Byte): TBytes;
begin
  Result := TBytes.Create(AValue, AValue, AValue, AValue, AValue, AValue, AValue, AValue);
end;

function FilesLike(const AMask: string): Integer;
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

{ A journal that was put aside unread belongs to its snapshot: the next start
  reads it in front of the journal begun after it. Once a newer snapshot is
  loaded it is deleted. }
procedure TTestPlaylistStore.AJournalKeptAsideIsReadAtTheNextStart;
var
  J: TDbJournal;
  F: string;
  Lock: TFileStream;
  L: TList;
begin
  F := FDir + 'test.jnl';
  J := TDbJournal.Create(F, 'AUNSTEST');
  try
    AssertTrue(J.Reset(7));
    AssertTrue(J.Append(TestRecord(1)));
    AssertTrue(J.Append(TestRecord(2)));
  finally
    J.Free;
  end;
  L := TList.Create;
  try
    J := TDbJournal.Create(F, 'AUNSTEST');
    try
      Lock := TFileStream.Create(F, fmOpenRead or fmShareExclusive);
      try
        AssertEquals('Nothing could be read', 0, J.Replay(7, L));
        AssertTrue('Marked as unread', J.Unread);
      finally
        Lock.Free;
      end;
      AssertTrue('The next change is written', J.Append(TestRecord(3)));
      AssertFalse('Aside now', J.Unread);
    finally
      J.Free;
    end;
    AssertEquals('One file aside', 1, FilesLike(F + '.unread*'));
    J := TDbJournal.Create(F, 'AUNSTEST');
    try
      AssertEquals('The records kept aside', 2, J.ReplayAside(7, L));
      AssertEquals('The record of the new journal', 1, J.Replay(7, L));
      AssertEquals('In the order written', 1, PDbPayload(L[0])^.Data[0]);
      AssertEquals('In the order written', 2, PDbPayload(L[1])^.Data[0]);
      AssertEquals('In the order written', 3, PDbPayload(L[2])^.Data[0]);
      AssertEquals('Kept while its snapshot is the one loaded', 1, FilesLike(F + '.unread*'));
      FreePayloads(L);
      AssertEquals('Nothing of a newer snapshot', 0, J.ReplayAside(8, L));
      AssertEquals('Deleted once a newer snapshot is loaded', 0, FilesLike(F + '.unread*'));
    finally
      J.Free;
    end;
  finally
    FreePayloads(L);
    L.Free;
  end;
end;

{ One record in the middle is damaged: the good ones behind it are read, and
  the next append leaves them where they are }
procedure TTestPlaylistStore.ADamagedRecordInTheMiddleLosesOnlyItself;
var
  J: TDbJournal;
  F: string;
  L: TList;
  B: TBytes;
begin
  F := FDir + 'test.jnl';
  J := TDbJournal.Create(F, 'AUNSTEST');
  try
    AssertTrue(J.Reset(7));
    AssertTrue(J.Append(TestRecord(1)));
    AssertTrue(J.Append(TestRecord(2)));
    AssertTrue(J.Append(TestRecord(3)));
  finally
    J.Free;
  end;
  { header 24 bytes, a record: length, checksum, 8 bytes. The second record's
    bytes begin at 24 + 16 + 8 }
  B := ReadFileBytes(F);
  B[24 + 16 + 8 + 3] := B[24 + 16 + 8 + 3] xor $FF;
  WriteFileBytes(F, B);
  L := TList.Create;
  try
    J := TDbJournal.Create(F, 'AUNSTEST');
    try
      AssertEquals('The two good records', 2, J.Replay(7, L));
      AssertEquals('The first', 1, PDbPayload(L[0])^.Data[0]);
      AssertEquals('The one behind the damage', 3, PDbPayload(L[1])^.Data[0]);
      AssertTrue(J.Append(TestRecord(4)));
    finally
      J.Free;
    end;
    FreePayloads(L);
    J := TDbJournal.Create(F, 'AUNSTEST');
    try
      AssertEquals('Nothing was cut off by the append', 3, J.Replay(7, L));
      AssertEquals('The one behind the damage', 3, PDbPayload(L[1])^.Data[0]);
      AssertEquals('The new one', 4, PDbPayload(L[2])^.Data[0]);
    finally
      J.Free;
    end;
  finally
    FreePayloads(L);
    L.Free;
  end;
end;

{ A journal whose header is damaged cannot be read, but it is not emptied by
  the next change either: the file is kept as <name>.damaged }
procedure TTestPlaylistStore.AJournalWithADamagedHeaderIsKeptAside;
var
  J: TDbJournal;
  F: string;
  L: TList;
  B: TBytes;
begin
  F := FDir + 'test.jnl';
  J := TDbJournal.Create(F, 'AUNSTEST');
  try
    AssertTrue(J.Reset(7));
    AssertTrue(J.Append(TestRecord(1)));
  finally
    J.Free;
  end;
  B := ReadFileBytes(F);
  B[14] := B[14] xor $FF;
  WriteFileBytes(F, B);
  L := TList.Create;
  J := TDbJournal.Create(F, 'AUNSTEST');
  try
    AssertEquals('Nothing is read', 0, J.Replay(7, L));
    AssertTrue('The next change is written', J.Append(TestRecord(2)));
  finally
    J.Free;
    FreePayloads(L);
    L.Free;
  end;
  AssertTrue('The damaged journal is kept', FileExists(F + '.damaged'));
  AssertEquals('whole', Length(B), Length(ReadFileBytes(F + '.damaged')));
end;

{ The snapshot cannot be replaced (the file is read-only) and the journal has
  passed the size at which a snapshot is due. The snapshot is tried once, not
  again at every change; the store says that its save failed and why; every
  change is still in the journal }
procedure TTestPlaylistStore.AFailedSnapshotIsNotTriedAgainAtEveryChange;
const
  CHANGES = 60;
var
  S: TPlaylistStore;
  P: PStoredPlaylist;
  E: TPlaylistEntries;
  I, Before: Integer;
begin
  E := nil;
  SetLength(E, 2000);
  for I := 0 to High(E) do
    E[I] := Entry('E:\Musik\Eine lange Sammlung von Aufnahmen\' + StringOfChar('x', 150) +
      IntToStr(I) + '.flac', 'Titel ' + IntToStr(I), I);
  S := NewStore;
  try
    P := S.Add('Large', pkNormal);
    S.Save;
    AssertTrue(FileSetAttr(FFile, faReadOnly) = 0);
    Before := S.SnapshotTries;
    for I := 1 to CHANGES do
    begin
      E[0].Title := 'Change ' + IntToStr(I);
      S.SetEntries(P, E);
    end;
    AssertTrue('The journal is past the size at which a snapshot is due',
      Length(ReadFileBytes(ChangeFileExt(FFile, '.jnl'))) > 8 * 1024 * 1024);
    AssertEquals('The snapshot was tried once', 1, S.SnapshotTries - Before);
    AssertTrue('The store says that its save failed', S.SaveFailed);
    AssertTrue('With a reason', S.SaveError <> '');
    S.Save;
    AssertEquals('A save that is asked for is tried', 2, S.SnapshotTries - Before);
    AssertTrue('And fails as before', S.SaveFailed);
  finally
    S.Free;
  end;
  S := NewStore;
  try
    P := S.Find('Large');
    AssertNotNull('The playlist', P);
    AssertEquals('Its last change is in the journal', 'Change ' + IntToStr(CHANGES), P^.Entries[0].Title);
    FileSetAttr(FFile, 0);
    S.Save;
    AssertFalse('The file can be written again: saved', S.SaveFailed);
    AssertEquals('No reason left', '', S.SaveError);
  finally
    S.Free;
  end;
end;

{ The journal cannot be written (its name is taken by a folder). A change is
  then in memory only and the store says so, until a snapshot holds it. With
  the snapshot unwritable too, the store still says so after a save }
procedure TTestPlaylistStore.AChangeThatCannotBeWrittenIsRemembered;
var
  S: TPlaylistStore;
begin
  AssertTrue(ForceDirectories(ChangeFileExt(FFile, '.jnl')));
  S := NewStore;
  try
    AssertFalse('Nothing has failed yet', S.SaveFailed);
    S.Add('Not journaled', pkNormal);
    AssertTrue('The change is not on the disk, and the store says so', S.SaveFailed);
    AssertTrue('With a reason', S.SaveError <> '');
    S.Save;
    AssertFalse('The snapshot holds it', S.SaveFailed);
    AssertEquals('No reason left', '', S.SaveError);
    AssertTrue(FileSetAttr(FFile, faReadOnly) = 0);
    S.Add('Neither journaled nor saved', pkNormal);
    S.Save;
    AssertTrue('Nothing holds the second playlist', S.SaveFailed);
    AssertTrue('With a reason', S.SaveError <> '');
  finally
    S.Free;
  end;
  FileSetAttr(FFile, 0);
  S := NewStore;
  try
    AssertNotNull('The first playlist is in the file', S.Find('Not journaled'));
  finally
    S.Free;
  end;
end;

procedure TTestPlaylistStore.DefaultAlwaysExists;
var
  S: TPlaylistStore;
begin
  S := NewStore;
  try
    AssertEquals('A new store has the Default playlist', 1, S.Count);
    AssertNotNull('Default', S.Find(DEF));
    AssertFalse('Not deleted', S.Delete(DEF));
    AssertFalse('Not renamed', S.Rename(DEF, 'Other'));
    AssertNull('No second Default', S.Add('default playlist', pkNormal));
    S.Add('Mine', pkNormal);
    AssertFalse('Nothing renamed to Default', S.Rename('Mine', DEF));
  finally
    S.Free;
  end;
end;

procedure TTestPlaylistStore.NamesAreUniqueAndListedInOrder;
var
  S: TPlaylistStore;
  L: TStringList;
begin
  S := NewStore;
  L := TStringList.Create;
  try
    AssertNotNull('Zebra', S.Add('Zebra', pkNormal));
    AssertNotNull('Auto', S.Add('A smart one', pkAuto));
    AssertNotNull('Alpha', S.Add('  Alpha  ', pkNormal));
    AssertNull('Taken (other case)', S.Add('alpha', pkNormal));
    AssertNull('Empty', S.Add('   ', pkNormal));
    AssertEquals('Unique name', 'Alpha (2)', S.UniqueName('Alpha'));
    AssertEquals('Free name', 'Beta', S.UniqueName('Beta'));
    S.GetNames(L);
    AssertEquals('Order', DEF + ',Alpha,Zebra,A smart one', L.CommaText.Replace('"', ''));
    AssertEquals('Kind of the last', Ord(pkAuto), PtrInt(L.Objects[3]));
  finally
    L.Free;
    S.Free;
  end;
end;

initialization
  RegisterTest(TTestPlaylistStore);

end.
